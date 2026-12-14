// [watch] #1149: a message the watch relays carries an id; the iPhone sends one id once, however often it arrives, and
// answers every arrival with the one outcome. Made-up data.

import Foundation
import Testing
@testable import HermesHQNative

@Suite("A relayed message is sent once per id") struct WatchRelayLedgerTests {
    private let t0 = Date(timeIntervalSince1970: 50_000)

    @Test func theLedgerSendsAnIdOnceAndRemembersItsOutcome() {
        var ledger = WatchRelayLedger()
        #expect(ledger.begin(id: "a", now: t0) == .send)
        #expect(ledger.begin(id: "a", now: t0.addingTimeInterval(1)) == .wait)
        ledger.finish(id: "a", error: nil, now: t0.addingTimeInterval(2))
        #expect(ledger.begin(id: "a", now: t0.addingTimeInterval(3)) == .answered(error: nil))
        #expect(ledger.begin(id: "b", now: t0.addingTimeInterval(3)) == .send)
    }

    @Test func aFailureIsForgottenSoTheNextTryIsSent() {
        var ledger = WatchRelayLedger()
        #expect(ledger.begin(id: "a", now: t0) == .send)
        ledger.finish(id: "a", error: "Not sent.", now: t0)
        #expect(ledger.begin(id: "a", now: t0.addingTimeInterval(1)) == .send)
    }

    @Test func aMessageWithoutAnIdIsAlwaysSent() {
        var ledger = WatchRelayLedger()
        #expect(ledger.begin(id: nil, now: t0) == .send)
        ledger.finish(id: nil, error: nil, now: t0)
        #expect(ledger.begin(id: nil, now: t0) == .send)
    }

    @Test func anOutcomeIsKeptForFiveMinutesAndFewerThanTheLimit() {
        var ledger = WatchRelayLedger()
        _ = ledger.begin(id: "a", now: t0)
        ledger.finish(id: "a", error: nil, now: t0)
        #expect(ledger.begin(id: "a", now: t0.addingTimeInterval(WatchRelayLedger.keep - 1)) == .answered(error: nil))
        #expect(ledger.begin(id: "a", now: t0.addingTimeInterval(WatchRelayLedger.keep + 1)) == .send)
        for index in 0..<(WatchRelayLedger.maxEntries * 2) { _ = ledger.begin(id: "m\(index)", now: t0.addingTimeInterval(1000)) }
        #expect(ledger.begin(id: "z", now: t0.addingTimeInterval(1000)) == .send)
    }

    @Test func theIdTravelsWithTheMessage() {
        let message = WatchRelayMessage(profile: "otto", name: "Otto", text: "Hi", id: "id-1")
        #expect(WatchRelayMessage(message.dictionary)?.id == "id-1")
        #expect(WatchRelayMessage(WatchRelayMessage(profile: "otto", name: "Otto", text: "Hi").dictionary)?.id == nil)
        #expect(WatchRelayMessage(["watchRelay": "send", "profile": "otto", "text": "Hi", "id": ""])?.id == nil)
    }
}

@Suite("The iPhone sends what the watch relays once") @MainActor struct WatchSyncRelayTests {
    private final class Answers: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [[String: Any]] = []
        func add(_ value: [String: Any]) { lock.withLock { items.append(value) } }
        var errors: [String?] { lock.withLock { items.map { $0["error"] as? String } } }
    }

    private func reply(_ answers: Answers) -> UncheckedReply { UncheckedReply { answers.add($0) } }

    private func sync(sent: @escaping @MainActor (WatchRelayMessage) async throws -> Void) -> WatchSync {
        let sync = WatchSync()
        sync.sendRelayed = sent
        return sync
    }

    @Test func aMessageIsSentAndAnswered() async {
        var sends: [String] = []
        let sync = sync { sends.append($0.text) }
        let answers = Answers()
        await sync.relay(WatchRelayMessage(profile: "otto", name: "Otto", text: "Hi", id: "a"), reply: reply(answers))
        #expect(sends == ["Hi"] && answers.errors.count == 1 && answers.errors[0] == nil)
    }

    @Test func theSameIdArrivingAgainIsAnsweredWithoutASecondSend() async {
        var sends = 0
        let sync = sync { _ in sends += 1 }
        let answers = Answers()
        let message = WatchRelayMessage(profile: "otto", name: "Otto", text: "Hi", id: "a")
        await sync.relay(message, reply: reply(answers))
        await sync.relay(message, reply: reply(answers))
        #expect(sends == 1 && answers.errors.count == 2 && answers.errors.allSatisfy { $0 == nil })
    }

    @Test func aSecondArrivalWhileTheFirstIsBeingSentWaitsForTheSameOutcome() async {
        var sends = 0
        var release: CheckedContinuation<Void, Never>?
        let sync = sync { _ in sends += 1; await withCheckedContinuation { release = $0 } }
        let answers = Answers()
        let message = WatchRelayMessage(profile: "otto", name: "Otto", text: "Hi", id: "a")
        let first = Task { await sync.relay(message, reply: reply(answers)) }
        while release == nil { await Task.yield() }
        await sync.relay(message, reply: reply(answers))      // returns at once: it waits in the ledger
        #expect(answers.errors.isEmpty)
        release?.resume()
        await first.value
        #expect(sends == 1 && answers.errors.count == 2 && answers.errors.allSatisfy { $0 == nil })
    }

    @Test func aFailedSendIsAnsweredWithTheWordsAndMayBeTriedAgain() async {
        struct Boom: Error {}
        var fail = true, sends = 0
        let sync = sync { _ in sends += 1; if fail { throw Boom() } }
        let answers = Answers()
        let message = WatchRelayMessage(profile: "otto", name: "Otto", text: "Hi", id: "a")
        await sync.relay(message, reply: reply(answers))
        #expect(answers.errors.first??.hasPrefix("Not sent") == true)
        fail = false
        await sync.relay(message, reply: reply(answers))
        #expect(sends == 2 && answers.errors.last! == nil)
    }

    @Test func aMessageWithoutAnIdIsSentEveryTime() async {
        var sends = 0
        let sync = sync { _ in sends += 1 }
        let message = WatchRelayMessage(profile: "otto", name: "Otto", text: "Hi")
        await sync.relay(message, reply: reply(Answers()))
        await sync.relay(message, reply: reply(Answers()))
        #expect(sends == 2)
    }
}
