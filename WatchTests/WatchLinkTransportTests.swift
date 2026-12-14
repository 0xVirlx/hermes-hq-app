import Foundation
import Testing
import WatchConnectivity
@testable import HermesWatch

// #1149: WatchConnectivity calls a reply or error handler on its own queue (`NSOperationQueue`, QoS utility, voucher
// `wcd`). A closure written in a @MainActor context (this target's default) is @MainActor, and Swift 6 checks that when the
// closure runs: called from that queue it traps (SIGTRAP in dispatch_assert_queue). That killed the watch app on a real
// watch right after its first ask for a handoff. The simulator never shows it: an unpaired WCSession never answers.
// `FakeSession` answers like the real one: on a queue of its own, with the handlers the code under test gave it. Made-up
// data only.

/// What a test carries across queues: a value that is used on one queue at a time.
private nonisolated struct Carried<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

private nonisolated final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    func add(_ item: String) { lock.withLock { items.append(item) } }
    var all: [String] { lock.withLock { items } }
}

/// A `WCSession` that answers `sendMessage` from an OperationQueue at utility QoS, as WatchConnectivity does, and waits
/// until the handlers have returned, so a test sees what they did. `failure` and `reply` both set: both are called, the
/// failure first (a misbehaving session).
private nonisolated final class FakeSession: WCSession, @unchecked Sendable {
    /// The runtime allocates the object with zeroed memory and runs no initializer, so the only stored property is an
    /// optional reference (zero is nil); everything else lives in the `State` it points to.
    final class State: @unchecked Sendable {
        var reply: [String: Any]?
        var failure: Error?
        var sent: [[String: Any]] = []
    }
    nonisolated(unsafe) private var state: State?
    var sent: [[String: Any]] { state?.sent ?? [] }

    /// `WCSession.init` is unavailable (the system owns the one session), so the fake is allocated by the runtime.
    static func make(reply: [String: Any]? = nil, failure: Error? = nil) -> FakeSession {
        let session = unsafeDowncast(class_createInstance(FakeSession.self, 0) as AnyObject, to: FakeSession.self)
        let state = State()
        state.reply = reply
        state.failure = failure
        session.state = state
        return session
    }

    override func sendMessage(_ message: [String: Any], replyHandler: (([String: Any]) -> Void)?, errorHandler: ((any Error) -> Void)? = nil) {
        state?.sent.append(message)
        Self.answer(reply: Carried(state?.reply), failure: Carried(state?.failure), replyHandler: Carried(replyHandler), errorHandler: Carried(errorHandler))
    }

    private static func answer(reply: Carried<[String: Any]?>, failure: Carried<Error?>,
                               replyHandler: Carried<(([String: Any]) -> Void)?>, errorHandler: Carried<((Error) -> Void)?>) {
        let queue = OperationQueue()
        queue.name = "test.wcd.queue"
        queue.qualityOfService = .utility
        queue.addOperation {
            if let error = failure.value { errorHandler.value?(error) }
            if let answer = reply.value { replyHandler.value?(answer) }
        }
        queue.waitUntilAllOperationsAreFinished()
    }
}

@Suite("Handlers given to WatchConnectivity run off the main actor") struct WatchLinkTransportTests {
    private let handoffData = Data("handoff".utf8)
    private let away = WatchRelayError.phoneAway

    @Test func theHandoffAnswerIsTakenOnWatchConnectivitysQueue() {
        let seen = Seen()
        let session = FakeSession.make(reply: WatchHandoffRequest.reply(handoffData))
        WatchLinkTransport.askForHandoff(session: session) { data in seen.add(String(decoding: data, as: UTF8.self)) }
        #expect(seen.all == ["handoff"])
        #expect(session.sent.count == 1 && WatchHandoffRequest.isRequest(session.sent[0]))
    }

    @Test func anAnswerWithoutAHandoffTakesNothing() {
        let seen = Seen()
        for reply in [["ok": true], [:]] as [[String: Any]] {
            WatchLinkTransport.askForHandoff(session: FakeSession.make(reply: reply)) { _ in seen.add("taken") }
        }
        #expect(seen.all.isEmpty)
    }

    @Test func aFailedAskIsIgnored() {
        let seen = Seen()
        WatchLinkTransport.askForHandoff(session: FakeSession.make(failure: away)) { _ in seen.add("taken") }
        #expect(seen.all.isEmpty)
    }

    @Test func aFaceRequestThatCannotBeSentLiveFallsBackToUserInfo() {
        let seen = Seen()
        let message = WatchFaceRequest.message([WatchFaceRequest(gateway: "tail1234", profile: "otto", faceKey: "k1")]) ?? [:]
        WatchLinkTransport.sendFaceRequest(session: FakeSession.make(failure: away), message: message) { sent in
            seen.add(WatchFaceRequest.items(in: sent)?.first?.profile ?? "none")
        }
        #expect(seen.all == ["otto"])
    }

    @Test func aFaceRequestIsSentWithAReplyHandlerSoTheIPhoneGetsIt() {
        // Without a reply handler the message reaches only a delegate that has the variant without one (#1149).
        let seen = Seen()
        let session = FakeSession.make(reply: ["ok": true])   // answers through the handler: it must exist
        WatchLinkTransport.sendFaceRequest(session: session, message: ["x": 1]) { _ in seen.add("fallback") }
        #expect(seen.all.isEmpty && session.sent.count == 1)
    }

    @Test func aRelayedMessageIsAnswered() async throws {
        try await WatchLinkTransport.send(session: FakeSession.make(reply: WatchRelayMessage.reply(error: nil)), payload: ["text": "hi"])
    }

    @Test func aRefusedMessageThrowsTheIPhonesWords() async {
        await #expect(throws: WatchRelayError.refused("Not sent. Test words.")) {
            try await WatchLinkTransport.send(session: FakeSession.make(reply: WatchRelayMessage.reply(error: "Not sent. Test words.")), payload: [:])
        }
    }

    @Test func aMessageThatFailsToReachTheIPhoneThrowsPhoneAway() async {
        await #expect(throws: WatchRelayError.phoneAway) {
            try await WatchLinkTransport.send(session: FakeSession.make(failure: away), payload: [:])
        }
    }

    @Test func aReplyAndAFailureForOneMessageAreNotAnsweredTwice() async {
        // A second resume of a CheckedContinuation is a crash; the first outcome counts.
        await #expect(throws: WatchRelayError.phoneAway) {
            try await WatchLinkTransport.send(session: FakeSession.make(reply: WatchRelayMessage.reply(error: nil), failure: away), payload: [:])
        }
        await #expect(throws: WatchSettingsFailure.phoneAway) {
            _ = try await WatchLinkTransport.settings(session: FakeSession.make(reply: ["ok": true], failure: away), payload: [:])
        }
    }

    @Test func aMessageNobodyAnswersEndsAtTheTimeLimit() async {
        await #expect(throws: WatchRelayError.phoneAway) {
            try await WatchLinkTransport.send(session: FakeSession.make(), payload: [:], limit: .milliseconds(50))
        }
        await #expect(throws: WatchSettingsFailure.phoneAway) {
            _ = try await WatchLinkTransport.settings(session: FakeSession.make(), payload: [:], limit: .milliseconds(50))
        }
    }

    @Test func aCancelledSendEndsAtOnce() async {
        let task = Task { try await WatchLinkTransport.send(session: FakeSession.make(), payload: [:], limit: .seconds(60)) }
        try? await Task.sleep(for: .milliseconds(50))
        task.cancel()
        let result = await task.result
        #expect({ if case .failure(let error) = result { return error is CancellationError } else { return false } }())
    }

    @Test func aSettingsAnswerIsRead() async throws {
        let reply = WatchRelaySettings.reply(model: "model-a", provider: "prov", reasoning: "high")
        let state = try await WatchLinkTransport.settings(session: FakeSession.make(reply: reply), payload: [:])
        #expect(state == WatchRelaySettingsState(model: "model-a", provider: "prov", reasoning: "high"))
    }

    @Test func anOldPhonesAnswerToASettingsRequestIsSaidSo() async {
        await #expect(throws: WatchSettingsFailure.oldPhone) {
            _ = try await WatchLinkTransport.settings(session: FakeSession.make(reply: ["ok": true]), payload: [:])
        }
    }

    @Test func aSettingsRequestThatFailsToReachTheIPhoneThrowsPhoneAway() async {
        await #expect(throws: WatchSettingsFailure.phoneAway) {
            _ = try await WatchLinkTransport.settings(session: FakeSession.make(failure: away), payload: [:])
        }
    }
}
