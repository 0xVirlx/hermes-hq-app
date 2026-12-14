import Foundation
import Testing
@testable import HermesWatch

// The live source over the Watch API v1, with a stub gateway and a scripted event transport. Made-up data only.

private let sessionID = "20260101_090000_aa0001"
private let v1 = "/api/plugins/hermes-hq-push/watch/v1"
private let capsJSON = #"{"ok":true,"api":1,"plugin":"0.9.105","authority":true,"features":{"send":true,"steer":true,"events_poll":true,"events_sse":true,"approvals":true,"questions":true},"limits":{"wait_max":25.0}}"#
private let capsNoSend = #"{"ok":true,"api":1,"authority":true,"features":{"send":false,"events_poll":true,"events_sse":true,"approvals":true,"questions":true}}"#
private let capsNoAuthority = #"{"ok":true,"api":1,"authority":false,"features":{"send":false,"events_poll":false,"events_sse":false}}"#

private func account() -> WatchAccount {
    WatchAccount(id: "acct-1", label: "Studio", url: "https://hermes.example.com",
                 cookies: [.init(name: "hermes_session_at", value: "cookie-1", domain: "hermes.example.com", path: "/")],
                 bearer: nil, bearerExpiresAt: nil, access: nil, overSSH: false,
                 bots: [.init(profile: "otto", name: "Otto", session: sessionID)])
}

private func row(_ id: Int, _ role: String, _ content: String) -> [String: Any] { ["id": id, "role": role, "content": content] }

private func pageData(_ rows: [[String: Any]]) -> Data {
    try! JSONSerialization.data(withJSONObject: ["session_id": "20260101_090000_aa0002", "messages": rows,
                                                 "pagination": ["limit": 30, "offset": 0, "order": "latest", "returned": rows.count]])
}

nonisolated private struct Seen: Sendable { var method: String; var path: String; var query: String; var body: Data? }

/// A gateway whose answers are closures, so a page can change when the turn ends. Unknown routes are 404.
nonisolated private final class V1Stub: @unchecked Sendable {
    typealias Answer = @Sendable (Seen) -> (Data, Int)
    private let lock = NSLock()
    private var routes: [String: Answer] = [:]
    private(set) var seen: [Seen] = []
    func set(_ path: String, _ answer: @escaping Answer) { lock.withLock { routes[path] = answer } }
    func set(_ path: String, _ text: String, _ status: Int = 200) { set(path) { _ in (Data(text.utf8), status) } }
    func set(_ path: String, _ data: Data, _ status: Int = 200) { set(path) { _ in (data, status) } }
    var fetch: LiveWatchConversationSource.Fetch {
        { request in
            let item = Seen(method: request.httpMethod ?? "GET", path: request.url?.path ?? "", query: request.url?.query ?? "", body: request.httpBody)
            let answer = self.lock.withLock { () -> Answer? in self.seen.append(item); return self.routes[item.path] }
            if let answer { return answer(item) }
            return (Data(#"{"detail":"Not Found"}"#.utf8), 404)
        }
    }
    func requests(_ path: String) -> [Seen] { lock.withLock { seen.filter { $0.path == path } } }
    func count(prefix: String) -> Int { lock.withLock { seen.filter { $0.path.hasPrefix(prefix) }.count } }
    var all: [String] { lock.withLock { seen.map { $0.method + " " + $0.path } } }
}

@MainActor private final class RelayStub: WatchRelay {
    var sent: [WatchRelayMessage] = []
    func send(_ message: WatchRelayMessage) async throws { sent.append(message) }
}

@MainActor private func eventually(_ seconds: Double = 3, _ condition: () -> Bool) async {
    let end = ContinuousClock.now + .seconds(seconds)
    while !condition(), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(5)) }
}

@MainActor private final class Rig {
    let gateway = V1Stub()
    let relay = RelayStub()
    let source: LiveWatchConversationSource
    var snapshots: [[WatchMessage]] = []
    var yielded: [String] = []

    init(_ events: ScriptedTransport? = nil, caps: String? = capsJSON, answers: Bool = true) {
        source = LiveWatchConversationSource(account: account(), relay: relay, fetch: gateway.fetch)
        source.pollInterval = .milliseconds(20)
        source.isActive = { true }
        source.stream.capabilities = WatchCapabilityCache()
        source.stream.flushInterval = .milliseconds(20)
        source.stream.commitInterval = .milliseconds(60)
        source.stream.sendRetryDelay = .milliseconds(5)
        source.stream.storedRetryDelay = .milliseconds(5)
        source.stream.retryDelay = .milliseconds(5)
        source.stream.activityCheck = .milliseconds(20)
        source.stream.pollPace = .zero
        if let events { source.stream.transport = events.transport }
        if let caps { gateway.set(v1 + "/capabilities", caps) }
        gateway.set(v1 + "/sessions/\(sessionID)/messages", #"{"ok":true,"status":"queued","admission_id":"a1","cursor":"e1:0"}"#, 202)
        gateway.set(v1 + "/sessions/\(sessionID)/state", #"{"ok":true,"working":true,"cursor":"e1:0"}"#)
        gateway.set("/api/sessions/\(sessionID)/messages", pageData([row(1, "assistant", "Earlier.")]))
        source.start(changed: { [unowned self] in self.snapshots.append(self.source.messages(in: "otto")) }, failed: { _ in })
    }

    func open() async {
        source.open("otto")
        await eventually { self.source.history(in: "otto") != .loading }
        source.send("What next?", in: "otto")
    }

    /// The chat as the gateway stores it once the turn is over.
    func storeAnswer(_ answer: String) {
        gateway.set("/api/sessions/\(sessionID)/messages", pageData([row(1, "assistant", "Earlier."), row(2, "user", "What next?"), row(4, "assistant", answer)]))
    }

    func reply() async -> Error? {
        do {
            for try await text in source.reply(to: "What next?", in: "otto") { yielded.append(text) }
            return nil
        } catch {
            return error
        }
    }
}

@Suite("Watch live source over the Watch API") @MainActor struct WatchStreamReplyTests {
    @Test func aStreamedReplyAppearsWordByWordAndEndsAsTheStoredAnswerOnce() async throws {
        let events = ScriptedTransport([.stream([": cursor e1:0\n\n", sse("turn.started", 1, ["admission_id": "a1"]), sse("delta", 2, ["text": "Hello "]),
                                                 sse("delta", 3, ["text": "wor"]), sse("delta", 4, ["text": "ld.\n\nNext "]), sse("delta", 5, ["text": "bit"]),
                                                 sse("turn.done", 6, ["admission_id": "a1", "status": "complete", "text": ""])], then: .hold)])
        let rig = Rig(events)
        await rig.open()
        rig.storeAnswer("Hello world.\n\nNext bit")
        #expect(await rig.reply() == nil)
        // The send went over HTTP, with one client_id, and the iPhone was not asked.
        #expect(rig.relay.sent.isEmpty)
        let posts = rig.gateway.requests(v1 + "/sessions/\(sessionID)/messages")
        #expect(posts.count == 1 && posts[0].method == "POST")
        let raw = try #require(posts[0].body)
        let body = try #require(try JSONSerialization.jsonObject(with: raw) as? [String: Any])
        #expect(WatchEventsWire.validClientID(body["client_id"] as? String ?? ""))
        #expect(body["text"] as? String == "What next?")
        // Events were followed from the send's cursor, as a stream.
        #expect(events.requests.count == 1)
        #expect(events.requests[0].url?.query?.contains("after=e1:0") == true)
        // While it streamed, the bot's bubble grew (Markdown part and plain tail); at the end there is one bubble and one copy.
        let live = rig.snapshots.compactMap { $0.last { $0.id.hasPrefix("stream-") } }
        #expect(live.contains { $0.liveTail != nil })
        #expect(live.allSatisfy { $0.text + ($0.liveTail ?? "") == String("Hello world.\n\nNext bit".prefix($0.text.count + ($0.liveTail ?? "").count)) })
        let final = rig.source.messages(in: "otto")
        #expect(final.map(\.text) == ["Earlier.", "What next?", "Hello world.\n\nNext bit"])
        #expect(final.allSatisfy { !$0.id.hasPrefix("stream-") && $0.liveTail == nil })
        #expect(rig.yielded.last == "Hello world.\n\nNext bit")
        // One page read after the turn, no polling of the working routes or the asks while it ran.
        #expect(rig.gateway.requests("/api/plugins/hermes-hq-push/serve/working").isEmpty)
        #expect(rig.gateway.requests("/api/plugins/hermes-hq-push/watch/asks").count <= 1)
    }

    @Test func manyWordsInARushRedrawAtMostEveryInterval() async {
        let deltas = (2..<62).map { sse("delta", $0, ["text": "w\($0) "]) }
        let events = ScriptedTransport([.stream([sse("turn.started", 1, ["admission_id": "a1"])] + [deltas.joined()]
                                                + [sse("turn.done", 62, ["admission_id": "a1", "status": "complete", "text": ""])], then: .hold)])
        let rig = Rig(events)
        rig.source.stream.flushInterval = .milliseconds(100)
        await rig.open()
        rig.storeAnswer("w")
        rig.snapshots = []
        _ = await rig.reply()
        // 60 words arrived at once: one redraw for the first, one for the rest (plus the end), not 60.
        #expect(rig.snapshots.count <= 8)
    }

    @Test func noCapabilitiesRouteMeansTheOlderPath() async {
        let rig = Rig(nil, caps: nil)
        rig.gateway.set("/api/plugins/hermes-hq-push/serve/working", #"{"sessions":[]}"#)
        await rig.open()
        rig.storeAnswer("Lunch.")
        #expect(await rig.reply() == nil)
        #expect(rig.relay.sent.count == 1)
        #expect(rig.gateway.count(prefix: v1 + "/sessions") == 0)
        #expect(rig.yielded == ["Lunch."])
        #expect(rig.source.messages(in: "otto").map(\.text) == ["Earlier.", "What next?", "Lunch."])
        // Remembered: the second reply doesn't ask again.
        let asked = rig.gateway.requests(v1 + "/capabilities").count
        let bot = WatchRosterBot(profile: "otto", name: "Otto", session: sessionID)
        #expect(await rig.source.capabilities(of: bot) == nil)
        #expect(rig.gateway.requests(v1 + "/capabilities").count == asked)
    }

    @Test func aBotWithoutAuthorityKeepsTheOlderPathQuietly() async {
        let rig = Rig(nil, caps: capsNoAuthority)
        rig.gateway.set("/api/plugins/hermes-hq-push/serve/working", #"{"sessions":[]}"#)
        await rig.open()
        rig.storeAnswer("Done.")
        #expect(await rig.reply() == nil)
        #expect(rig.relay.sent.count == 1)
        #expect(rig.gateway.count(prefix: v1 + "/sessions") == 0)
        #expect(rig.source.messages(in: "otto").allSatisfy { !$0.note })
    }

    @Test func a503OnTheSendFallsBackToTheIPhoneAndIsRemembered() async {
        let rig = Rig(nil)
        rig.gateway.set(v1 + "/sessions/\(sessionID)/messages", #"{"ok":false,"error":"authority_unavailable"}"#, 503)
        rig.gateway.set("/api/plugins/hermes-hq-push/serve/working", #"{"sessions":[]}"#)
        await rig.open()
        rig.storeAnswer("Done.")
        #expect(await rig.reply() == nil)
        #expect(rig.relay.sent.count == 1)
        #expect(rig.gateway.requests(v1 + "/sessions/\(sessionID)/messages").count == 1)
        let bot = WatchRosterBot(profile: "otto", name: "Otto", session: sessionID)
        let again = await rig.source.startOverWatchAPI(text: "Again", bot: bot, session: sessionID)
        #expect(!again.sent && !again.failed)
        #expect(rig.gateway.requests(v1 + "/sessions/\(sessionID)/messages").count == 1)   // not tried again for 10 minutes
    }

    @Test func aRetriedSendKeepsItsClientID() async throws {
        let events = ScriptedTransport([.stream([sse("turn.started", 1, ["admission_id": "a1"]), sse("turn.done", 2, ["admission_id": "a1", "status": "complete", "text": "Hi."])], then: .hold)])
        let rig = Rig(events)
        nonisolated(unsafe) var calls = 0
        rig.gateway.set(v1 + "/sessions/\(sessionID)/messages") { _ in
            calls += 1
            return calls == 1 ? (Data(#"{"ok":false,"error":"send_timeout"}"#.utf8), 504) : (Data(#"{"ok":true,"status":"queued","admission_id":"a1","cursor":"e1:0"}"#.utf8), 202)
        }
        await rig.open()
        rig.storeAnswer("Hi.")
        #expect(await rig.reply() == nil)
        let posts = rig.gateway.requests(v1 + "/sessions/\(sessionID)/messages")
        #expect(posts.count == 2)
        func id(_ seen: Seen) -> String? { (try? JSONSerialization.jsonObject(with: seen.body ?? Data()) as? [String: Any])?["client_id"] as? String }
        #expect(id(posts[0]) != nil && id(posts[0]) == id(posts[1]))
        #expect(rig.relay.sent.isEmpty)
    }

    @Test func aSendThatNeverGetsThroughIsNotSentAnotherWay() async {
        let rig = Rig(nil)
        rig.gateway.set(v1 + "/sessions/\(sessionID)/messages", #"{"ok":false,"error":"internal_error"}"#, 500)
        await rig.open()
        let error = await rig.reply()
        #expect(error is WatchSendError)
        #expect(rig.relay.sent.isEmpty)
        #expect(rig.gateway.requests(v1 + "/sessions/\(sessionID)/messages").count == 3)
        #expect(rig.source.messages(in: "otto").last?.text == WatchSendError.words)
        #expect(rig.source.messages(in: "otto").last?.note == true)
    }

    @Test func aSendThroughTheIPhoneIsFollowedFromTheStatesCursor() async {
        let events = ScriptedTransport([.stream([sse("turn.started", 1, ["admission_id": "zz"]), sse("delta", 2, ["text": "On it."]),
                                                 sse("turn.done", 3, ["admission_id": "zz", "status": "complete", "text": ""])], then: .hold)])
        let rig = Rig(events, caps: capsNoSend)
        await rig.open()
        rig.storeAnswer("On it.")
        #expect(await rig.reply() == nil)
        #expect(rig.relay.sent.count == 1)
        #expect(rig.gateway.requests(v1 + "/sessions/\(sessionID)/messages").isEmpty)
        #expect(rig.gateway.requests(v1 + "/sessions/\(sessionID)/state").count == 1)
        #expect(events.requests[0].url?.query?.contains("after=e1:0") == true)
        #expect(rig.yielded.last == "On it.")
    }

    @Test func eventsThatCannotBeFollowedLeaveTheChatToBeReadAsBefore() async {
        // Every stream and poll fails: after the reconnects the source reads the chat itself.
        let events = ScriptedTransport(Array(repeating: .failure(.notConnectedToInternet), count: 12))
        let rig = Rig(events)
        rig.gateway.set("/api/plugins/hermes-hq-push/serve/working", #"{"sessions":[]}"#)
        await rig.open()
        rig.storeAnswer("Read the old way.")
        #expect(await rig.reply() == nil)
        #expect(rig.yielded == ["Read the old way."])
        #expect(rig.source.messages(in: "otto").map(\.text) == ["Earlier.", "What next?", "Read the old way."])
    }

    @Test func aGapReloadsTheChatAndEndsWhenTheTurnIsOver() async {
        let events = ScriptedTransport([.stream([sse("turn.started", 1, ["admission_id": "a1"]), sse("delta", 2, ["text": "Part "]),
                                                 sse("gap", 0, ["snapshot_required": true, "cursor": "e2:0"], epoch: "e2")], then: .hold)])
        let rig = Rig(events)
        rig.gateway.set(v1 + "/sessions/\(sessionID)/state", #"{"ok":true,"working":false,"cursor":"e2:5"}"#)
        await rig.open()
        rig.storeAnswer("Part and the rest.")
        #expect(await rig.reply() == nil)
        #expect(rig.gateway.requests(v1 + "/sessions/\(sessionID)/state").count >= 1)
        #expect(rig.source.messages(in: "otto").map(\.text) == ["Earlier.", "What next?", "Part and the rest."])
    }

    @Test func aGapInATurnStillRunningFollowsOnFromTheStatesCursor() async {
        let events = ScriptedTransport([
            .stream([sse("turn.started", 1, ["admission_id": "a1"]), sse("gap", 0, ["snapshot_required": true, "cursor": "e2:0"], epoch: "e2")], then: .hold),
            .stream([sse("delta", 6, ["text": "late words"], epoch: "e2"), sse("turn.done", 7, ["admission_id": "a1", "status": "complete", "text": ""], epoch: "e2")], then: .hold)])
        let rig = Rig(events)
        rig.gateway.set(v1 + "/sessions/\(sessionID)/state", #"{"ok":true,"working":true,"cursor":"e2:5"}"#)
        await rig.open()
        rig.storeAnswer("Stored whole answer.")
        #expect(await rig.reply() == nil)
        #expect(events.requests.count == 2)
        #expect(events.requests[1].url?.query?.contains("after=e2:5") == true)
        // The words after a gap are not drawn: the stored answer is what ends up on screen.
        #expect(rig.source.messages(in: "otto").map(\.text) == ["Earlier.", "What next?", "Stored whole answer."])
    }

    @Test func anAskEventReadsTheAsksAtOnceAndTheyAreNotPolledWhileFollowing() async {
        let events = ScriptedTransport([.stream([sse("turn.started", 1, ["admission_id": "a1"]), sse("approval.request", 2, ["execution_generation": 1]),
                                                 sse("approval.settled", 3), sse("turn.done", 4, ["admission_id": "a1", "status": "complete", "text": "Ok."])], then: .hold)])
        let rig = Rig(events)
        rig.gateway.set("/api/plugins/hermes-hq-push/watch/asks", #"{"ok":true,"working":true,"asks":[]}"#)
        rig.source.askInterval = .milliseconds(10)
        await rig.open()
        rig.storeAnswer("Ok.")
        let before = rig.gateway.requests("/api/plugins/hermes-hq-push/watch/asks").count
        #expect(await rig.reply() == nil)
        await eventually { rig.gateway.requests("/api/plugins/hermes-hq-push/watch/asks").count > before }
        #expect(rig.gateway.requests("/api/plugins/hermes-hq-push/watch/asks").count > before)
        // askInterval is 10 ms here: polling would make dozens of reads during the turn; the events made one or two.
        #expect(rig.gateway.requests("/api/plugins/hermes-hq-push/watch/asks").count <= before + 3)
    }

    @Test func leavingTheChatClosesTheStream() async {
        let events = ScriptedTransport([.stream([sse("turn.started", 1, ["admission_id": "a1"]), sse("delta", 2, ["text": "Going…"])], then: .hold)])
        let rig = Rig(events)
        await rig.open()
        let reading = Task { @MainActor in await rig.reply() }
        await eventually { rig.source.messages(in: "otto").contains { $0.id.hasPrefix("stream-") } }
        rig.source.close("otto")
        let error = await reading.value
        #expect(error is CancellationError)
        #expect(rig.source.stream.messages.isEmpty)
        #expect(events.requests.count == 1)
    }

    @Test func theAppLeavingTheScreenClosesTheStreamAndItOpensAgainFromTheCursor() async {
        let events = ScriptedTransport([
            .stream([sse("turn.started", 1, ["admission_id": "a1"]), sse("delta", 2, ["text": "First "])], then: .hold),
            .stream([sse("delta", 3, ["text": "second."]), sse("turn.done", 4, ["admission_id": "a1", "status": "complete", "text": ""])], then: .hold)])
        let rig = Rig(events)
        nonisolated(unsafe) var active = true
        rig.source.isActive = { active }
        await rig.open()
        rig.storeAnswer("First second.")
        let reading = Task { @MainActor in await rig.reply() }
        await eventually { rig.source.messages(in: "otto").contains { $0.id.hasPrefix("stream-") } }
        active = false
        await eventually { rig.source.stream.paused }
        #expect(rig.source.stream.paused)
        try? await Task.sleep(for: .milliseconds(150))
        #expect(events.requests.count == 1)          // nothing is opened while the app is away
        active = true
        rig.source.resumed()
        #expect(await reading.value == nil)
        #expect(events.requests.count == 2)
        #expect(events.requests[1].value(forHTTPHeaderField: "Last-Event-ID") == "e1:2")
        #expect(rig.source.messages(in: "otto").map(\.text) == ["Earlier.", "What next?", "First second."])
    }

    @Test func aBubbleStaysUntilTheStoredChatHasTheAnswer() async {
        let events = ScriptedTransport([.stream([sse("turn.started", 1, ["admission_id": "a1"]), sse("delta", 2, ["text": "Late row."]),
                                                 sse("turn.done", 3, ["admission_id": "a1", "status": "complete", "text": ""])], then: .hold)])
        let rig = Rig(events)
        await rig.open()
        #expect(await rig.reply() == nil)            // the stored chat still lacks the answer
        #expect(rig.source.messages(in: "otto").last?.text == "Late row.")
        rig.storeAnswer("Late row.")
        rig.source.resumed()
        await eventually { rig.source.messages(in: "otto").last?.id.hasPrefix("stream-") == false }
        #expect(rig.source.messages(in: "otto").map(\.text) == ["Earlier.", "What next?", "Late row."])
    }
}
