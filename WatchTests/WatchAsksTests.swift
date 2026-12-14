import Foundation
import Testing
@testable import HermesWatch

// The bot's questions and approvals on the live watch (the Hermes HQ plugin's `/watch/asks`, docs/watch-live.md).
// Made-up gateways, sessions and answers only (example.com).

private let session = "20260101_090000_aa0001"
private let asksPath = "/api/plugins/hermes-hq-push/watch/asks"

private func account() -> WatchAccount {
    WatchAccount(id: "acct-1", label: "Studio", url: "https://hermes.example.com",
                 cookies: [.init(name: "hermes_session_at", value: "cookie-1", domain: "hermes.example.com", path: "/")],
                 bots: [.init(profile: "otto", name: "Otto", session: session)])
}

private func json(_ text: String) -> Data { Data(text.utf8) }

private let questionJSON = """
{"ok": true, "session_id": "\(session)", "working": true, "asks": [
  {"id": "c-trail", "kind": "question", "question": "Which trail should I plan for?",
   "choices": ["The shorter loop", "The ridge path", "  "], "multi_select": false, "allows_text": true, "timeout_s": 600}]}
"""

private let approvalJSON = """
{"ok": true, "session_id": "\(session)", "working": true, "asks": [
  {"id": "req-1", "kind": "approval", "command": "cd /tmp/demo\\nrm -rf ./build", "whole_command": true,
   "description": "recursive delete", "summary": "cd /tmp/demo", "choices": ["once", "session", "deny"], "edit": false}]}
"""

private let emptyJSON = #"{"ok": true, "session_id": "s", "working": false, "asks": []}"#
private let resolvedJSON = #"{"ok": true, "status": "resolved", "id": "x", "kind": "question"}"#

/// A gateway that answers each route from a queue (the last answer repeats), and keeps every request it got.
nonisolated private final class AsksGateway: @unchecked Sendable {
    struct Call: Equatable { var method: String; var path: String; var query: String; var body: String }
    /// Status -1: no answer at all (the request throws).
    private let lock = NSLock()
    private var routes: [String: [(Data, Int)]] = [:]
    private var log: [Call] = []

    func set(_ method: String, _ path: String, _ answers: (String, Int)...) {
        lock.withLock { routes[method + " " + path] = answers.map { (Data($0.0.utf8), $0.1) } }
    }
    var calls: [Call] { lock.withLock { log } }
    func count(_ method: String, _ path: String) -> Int { calls.filter { $0.method == method && $0.path == path }.count }

    var fetch: LiveWatchConversationSource.Fetch {
        { request in
            let method = request.httpMethod ?? "GET"
            let path = request.url?.path ?? ""
            let answer: (Data, Int)? = self.lock.withLock {
                self.log.append(Call(method: method, path: path, query: request.url?.query ?? "",
                                     body: request.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""))
                guard var queue = self.routes[method + " " + path], let first = queue.first else { return nil }
                if queue.count > 1 { queue.removeFirst(); self.routes[method + " " + path] = queue }
                return first
            }
            guard let answer else { return (Data(#"{"detail":"Not Found"}"#.utf8), 404) }
            if answer.1 == -1 { throw URLError(.timedOut) }
            return answer
        }
    }
}

@MainActor private final class Taps { var all: [WatchAskHaptic] = [] }

@MainActor private func eventually(_ condition: () -> Bool) async {
    for _ in 0..<300 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
}

@MainActor private func liveSource(_ gateway: AsksGateway, taps: Taps? = nil) -> LiveWatchConversationSource {
    gateway.set("GET", "/api/auth/me", (#"{"user":"me"}"#, 200))
    gateway.set("GET", "/api/sessions/\(session)/messages",
                (#"{"session_id":"\#(session)","messages":[{"id":1,"role":"user","content":"Plan a walk."}],"pagination":{"limit":30,"offset":0,"order":"latest","returned":1}}"#, 200))
    let source = LiveWatchConversationSource(account: account(), relay: StubAsksRelay(), fetch: gateway.fetch)
    source.askInterval = .milliseconds(20)
    source.idleRefresh = .seconds(30)
    source.asksIdle = .seconds(30)
    source.isActive = { true }
    source.answerSettle = .milliseconds(10)
    source.answerRetry = .milliseconds(10)
    if let taps { source.haptic = { taps.all.append($0) } } else { source.haptic = { _ in } }
    return source
}

@MainActor private final class StubAsksRelay: WatchRelay {
    func send(_ message: WatchRelayMessage) async throws {}
}

// MARK: The plugin's answers

@Suite("Watch asks wire") struct WatchAsksWireTests {
    @Test func aQuestionDecodesIntoTheQuestionCard() throws {
        guard case .asks(let asks, let working) = WatchAsksWire.listing(status: 200, body: json(questionJSON)) else {
            Issue.record("not a list"); return
        }
        #expect(working)
        let ask = try #require(asks.first)
        #expect(ask == WatchAsk(id: "c-trail", text: "Which trail should I plan for?",
                                kind: .question(options: ["The shorter loop", "The ridge path"], allowsCustom: true)))
        let message = ask.message()
        #expect(message.id == "ask-c-trail" && message.askID == "c-trail" && message.text == "Which trail should I plan for?")
        #expect(message.question == WatchQuestion(options: ["The shorter loop", "The ridge path"], allowsCustom: true))
        #expect(message.asksQuestion && !message.approval)
        #expect(ask.message(attempt: 2, answer: "The ridge path").id == "ask-c-trail-2")
        #expect(ask.message(answer: "The ridge path").question?.answer == "The ridge path")
    }

    @Test func anApprovalDecodesIntoTheApprovalCardWithHermessChoices() throws {
        guard case .asks(let asks, _) = WatchAsksWire.listing(status: 200, body: json(approvalJSON)) else {
            Issue.record("not a list"); return
        }
        let message = try #require(asks.first).message()
        #expect(message.approval && message.askID == "req-1")
        #expect(message.command == "cd /tmp/demo\nrm -rf ./build" && message.commandSummary == "cd /tmp/demo")
        #expect(message.text == "recursive delete")
        #expect(message.approvalChoices == [.runOnce, .allowForChat, .reject])
        #expect(message.offers(.runOnce) && message.offers(.allowForChat) && !message.offers(.alwaysAllow))
        #expect(message.offersMore)
        // The demo's approvals carry no choices: all of them.
        #expect(WatchMessage(id: "d", isUser: false, text: "Run?", approval: true).offers(.alwaysAllow))
    }

    @Test func aCommandTooLongForTheWatchMayOnlyBeRejected() throws {
        let body = json(#"{"ok":true,"working":true,"asks":[{"id":"r","kind":"approval","command":"echo x","whole_command":false,"description":"","choices":["deny"]}]}"#)
        guard case .asks(let asks, _) = WatchAsksWire.listing(status: 200, body: body) else { Issue.record("not a list"); return }
        let message = try #require(asks.first).message()
        #expect(message.approvalChoices == [.reject] && !message.offers(.runOnce) && !message.offersMore)
        #expect(message.text == "Run this command?")
    }

    @Test func nothingWaitingAnOlderPluginAndAnUnknownChat() {
        #expect(WatchAsksWire.listing(status: 200, body: json(emptyJSON)) == .asks([], working: false))
        // FastAPI's own 404: a plugin without the route (older than 0.9.105). No cards, as before.
        #expect(WatchAsksWire.listing(status: 404, body: json(#"{"detail":"Not Found"}"#)) == .unsupported)
        #expect(WatchAsksWire.listing(status: 404, body: Data()) == .unsupported)
        #expect(WatchAsksWire.listing(status: 501, body: json(#"{"ok":false,"error":"feature_unavailable"}"#)) == .unsupported)
        // The plugin's own 404: a chat it doesn't know has nothing waiting.
        #expect(WatchAsksWire.listing(status: 404, body: json(#"{"ok":false,"error":"not_found"}"#)) == .asks([], working: false))
        #expect(WatchAsksWire.listing(status: 503, body: json(#"{"ok":false,"error":"authority_unavailable"}"#)) == .unavailable)
        #expect(WatchAsksWire.listing(status: 200, body: json("[]")) == .unavailable)
    }

    @Test func rowsThisBuildDoesntKnowAreLeftOut() {
        let body = json(#"{"ok":true,"working":true,"asks":[{"id":"a","kind":"secret"},{"kind":"question","question":"No id?"},{"id":"b","kind":"approval","command":"x","choices":["sometimes"]},{"id":"c","kind":"question","question":"Open?","choices":[]}]}"#)
        guard case .asks(let asks, _) = WatchAsksWire.listing(status: 200, body: body) else { Issue.record("not a list"); return }
        #expect(asks == [WatchAsk(id: "c", text: "Open?", kind: .question(options: [], allowsCustom: true))])
    }

    @Test func theAnswerBodiesAndOutcomes() throws {
        #expect(String(decoding: WatchAsksWire.body(answer: "The ridge path"), as: UTF8.self) == #"{"answer":"The ridge path"}"#)
        #expect(String(decoding: WatchAsksWire.body(choice: .runOnce), as: UTF8.self) == #"{"choice":"once"}"#)
        #expect(WatchApprovalChoice.allCases.map(WatchAsksWire.wire) == ["once", "session", "always", "deny"])
        #expect(["once", "session", "always", "deny", "maybe"].map(WatchAsksWire.choice) == [.runOnce, .allowForChat, .alwaysAllow, .reject, nil])
        #expect(WatchApprovalChoice(receiptName: "Run Once") == .runOnce)
        #expect(WatchApprovalChoice(receiptName: WatchApprovalChoice.alwaysAllow.receiptName) == .alwaysAllow)
        #expect(WatchApprovalChoice(receiptName: "Sometimes") == nil)
        #expect(WatchAsksWire.outcome(status: 200, body: json(resolvedJSON)) == .resolved)
        #expect(WatchAsksWire.outcome(status: 200, body: json(#"{"ok":true,"status":"resolved","replayed":true}"#)) == .resolved)
        #expect(WatchAsksWire.outcome(status: 410, body: json(#"{"ok":false,"error":"ask_gone"}"#)) == .gone)
        #expect(WatchAsksWire.outcome(status: 409, body: json(#"{"ok":false,"error":"already_answered"}"#)) == .gone)
        #expect(WatchAsksWire.outcome(status: 500, body: Data()) == .failed)
        #expect(WatchAsksWire.outcome(status: 200, body: json("{}")) == .failed)
        #expect(WatchAsksWire.worthRetrying(status: nil) && WatchAsksWire.worthRetrying(status: 503))
        #expect(!WatchAsksWire.worthRetrying(status: 400) && !WatchAsksWire.worthRetrying(status: 401))
        #expect(WatchAsksWire.answerPath("c-1:2") == asksPath + "/c-1:2")
        #expect(WatchAsksWire.answerPath("a/b") == asksPath + "/a%2Fb")
    }
}

// MARK: The live source

@Suite("Watch live asks") @MainActor struct LiveWatchAsksTests {
    @Test func openingAChatShowsItsQuestionAndAnAnswerIsPostedThenTheCardGoes() async throws {
        let gateway = AsksGateway()
        gateway.set("GET", asksPath, (questionJSON, 200))
        gateway.set("POST", asksPath + "/c-trail", (resolvedJSON, 200))
        let taps = Taps()
        let source = liveSource(gateway, taps: taps)
        #expect(gateway.count("GET", asksPath) == 0)
        source.open("otto")
        await eventually { source.messages(in: "otto").contains { $0.askID == "c-trail" } }
        let read = try #require(gateway.calls.first { $0.path == asksPath })
        #expect(read.query.contains("session=\(session)") && read.query.contains("bot=otto") && !read.query.contains("profile="))
        let card = try #require(source.messages(in: "otto").last)
        #expect(card.id == "ask-c-trail" && card.asksQuestion)
        #expect(taps.all.isEmpty)                                  // there when the chat opened: no tap on the wrist

        // An answer that isn't one of the choices is the person's own words: allowed here.
        #expect(source.answer("The ridge path", toQuestion: card.id, in: "otto"))
        #expect(!source.answer("The shorter loop", toQuestion: card.id, in: "otto"))      // one answer only
        #expect(source.messages(in: "otto").last?.question?.answer == "The ridge path")
        await eventually { gateway.count("POST", asksPath + "/c-trail") == 1 }
        let post = try #require(gateway.calls.first { $0.method == "POST" })
        #expect(post.body == #"{"answer":"The ridge path"}"#)
        #expect(post.query.contains("session=\(session)") && post.query.contains("bot=otto"))
        await eventually { !source.messages(in: "otto").contains { $0.askID != nil } }
        #expect(!source.messages(in: "otto").contains { $0.askID != nil })
        #expect(taps.all == [.sent])
        // The plugin still lists it for a moment: it doesn't come back.
        try await Task.sleep(for: .milliseconds(80))
        #expect(!source.messages(in: "otto").contains { $0.askID != nil })
        #expect(!source.messages(in: "otto").contains { $0.note })
    }

    @Test func anApprovalIsDecidedWithHermessOwnChoice() async throws {
        let gateway = AsksGateway()
        gateway.set("GET", asksPath, (approvalJSON, 200))
        gateway.set("POST", asksPath + "/req-1", (resolvedJSON, 200))
        let source = liveSource(gateway)
        source.open("otto")
        await eventually { source.messages(in: "otto").contains { $0.approval } }
        // Always Allow isn't on offer for this one: nothing is sent.
        source.approve(WatchApprovalChoice.alwaysAllow.receiptName, in: "otto")
        try await Task.sleep(for: .milliseconds(30))
        #expect(gateway.count("POST", asksPath + "/req-1") == 0)
        source.approve(WatchApprovalChoice.allowForChat.receiptName, in: "otto")
        // The card's buttons are gone at once: a short line stands in while it goes.
        #expect(!source.messages(in: "otto").contains { $0.approval })
        #expect(source.messages(in: "otto").last?.note == true)
        await eventually { gateway.count("POST", asksPath + "/req-1") == 1 }
        #expect(gateway.calls.first { $0.method == "POST" }?.body == #"{"choice":"session"}"#)
        await eventually { !source.messages(in: "otto").contains { $0.id.hasPrefix("ask-") } }
        #expect(!source.messages(in: "otto").contains { $0.id.hasPrefix("ask-") })
    }

    @Test func aFailedAnswerSaysSoAndTheCardWaitsForAnotherTap() async throws {
        let gateway = AsksGateway()
        gateway.set("GET", asksPath, (questionJSON, 200))
        gateway.set("POST", asksPath + "/c-trail", (#"{"detail":"boom"}"#, 500), (resolvedJSON, 200))
        let taps = Taps()
        let source = liveSource(gateway, taps: taps)
        source.open("otto")
        await eventually { source.messages(in: "otto").contains { $0.askID == "c-trail" } }
        #expect(source.answer("The shorter loop", toQuestion: "ask-c-trail", in: "otto"))
        await eventually { source.messages(in: "otto").contains { $0.note } }
        let note = try #require(source.messages(in: "otto").first { $0.note })
        #expect(note.text == "Your answer wasn't sent. Tap it again to retry.")
        let again = try #require(source.messages(in: "otto").last)
        #expect(again.id == "ask-c-trail-1" && again.asksQuestion)       // a new card, waiting
        #expect(taps.all == [.failed])
        #expect(gateway.count("POST", asksPath + "/c-trail") == 1)        // a 500 is not sent twice by itself
        // The retry: the same card takes the answer again and goes.
        #expect(source.answer("The shorter loop", toQuestion: again.id, in: "otto"))
        await eventually { !source.messages(in: "otto").contains { $0.askID != nil } }
        #expect(gateway.count("POST", asksPath + "/c-trail") == 2)
        #expect(taps.all == [.failed, .sent])
    }

    @Test func noAnswerAtAllIsSentOnceMore() async {
        let gateway = AsksGateway()
        gateway.set("GET", asksPath, (approvalJSON, 200))
        gateway.set("POST", asksPath + "/req-1", ("", -1), (resolvedJSON, 200))
        let source = liveSource(gateway)
        source.open("otto")
        await eventually { source.messages(in: "otto").contains { $0.approval } }
        source.approve(WatchApprovalChoice.reject.receiptName, in: "otto")
        await eventually { !source.messages(in: "otto").contains { $0.id.hasPrefix("ask-") } }
        #expect(gateway.count("POST", asksPath + "/req-1") == 2)
        #expect(gateway.calls.filter { $0.method == "POST" }.allSatisfy { $0.body == #"{"choice":"deny"}"# })
        #expect(!source.messages(in: "otto").contains { $0.note })
    }

    @Test func answeredOnTheIPhoneFirstTheCardGoesWithANote() async throws {
        let gateway = AsksGateway()
        gateway.set("GET", asksPath, (questionJSON, 200))
        gateway.set("POST", asksPath + "/c-trail", (#"{"ok":false,"error":"ask_gone"}"#, 410))
        let source = liveSource(gateway)
        source.open("otto")
        await eventually { source.messages(in: "otto").contains { $0.askID == "c-trail" } }
        #expect(source.answer("The shorter loop", toQuestion: "ask-c-trail", in: "otto"))
        await eventually { !source.messages(in: "otto").contains { $0.askID != nil } }
        #expect(source.messages(in: "otto").last?.note == true)
        #expect(source.messages(in: "otto").last?.text == "Already answered, or no longer waiting.")
        // Still listed by a slow read: it doesn't come back.
        try await Task.sleep(for: .milliseconds(80))
        #expect(!source.messages(in: "otto").contains { $0.askID != nil })
    }

    @Test func aQuestionAnsweredElsewhereGoesAndANewOneTapsTheWrist() async {
        let gateway = AsksGateway()
        gateway.set("GET", asksPath, (questionJSON, 200))
        let taps = Taps()
        let source = liveSource(gateway, taps: taps)
        source.open("otto")
        await eventually { source.messages(in: "otto").contains { $0.askID == "c-trail" } }
        gateway.set("GET", asksPath, (#"{"ok":true,"working":true,"asks":[]}"#, 200))
        await eventually { !source.messages(in: "otto").contains { $0.askID != nil } }
        #expect(!source.messages(in: "otto").contains { $0.askID != nil })
        gateway.set("GET", asksPath, (approvalJSON, 200))
        await eventually { source.messages(in: "otto").contains { $0.approval } }
        #expect(taps.all == [.arrived])
    }

    @Test func anOlderPluginShowsNoCardsAndIsNotAskedAgain() async throws {
        let gateway = AsksGateway()                                  // no asks route: FastAPI's own 404
        let source = liveSource(gateway)
        source.open("otto")
        await eventually { gateway.count("GET", asksPath) == 1 && source.history(in: "otto") != .loading }
        try await Task.sleep(for: .milliseconds(100))
        #expect(gateway.count("GET", asksPath) == 1)
        #expect(source.messages(in: "otto").map(\.text) == ["Plan a walk."])
        #expect(!source.answer("x", toQuestion: "ask-c-trail", in: "otto"))
        source.resumed()
        try await Task.sleep(for: .milliseconds(50))
        #expect(gateway.count("GET", asksPath) == 1)
    }

    @Test func readsOnlyWhileTheChatIsOpenAndOftenOnlyWhileATurnRuns() async throws {
        let gateway = AsksGateway()
        gateway.set("GET", asksPath, (questionJSON, 200))           // "working": true
        let source = liveSource(gateway)
        try await Task.sleep(for: .milliseconds(60))
        #expect(gateway.count("GET", asksPath) == 0)                // no chat open: never asked
        source.open("otto")
        await eventually { gateway.count("GET", asksPath) >= 4 }      // every askInterval while the turn runs
        #expect(gateway.count("GET", asksPath) >= 4)
        gateway.set("GET", asksPath, (emptyJSON, 200))              // the turn ended: every asksIdle (30 s here)
        await eventually { !source.messages(in: "otto").contains { $0.askID != nil } }
        try await Task.sleep(for: .milliseconds(60))
        let idle = gateway.count("GET", asksPath)
        try await Task.sleep(for: .milliseconds(120))
        #expect(gateway.count("GET", asksPath) == idle)
        // Back on the wrist: read at once.
        gateway.set("GET", asksPath, (approvalJSON, 200))
        source.resumed()
        await eventually { source.messages(in: "otto").contains { $0.approval } }
        #expect(gateway.count("GET", asksPath) == idle + 1)
        source.close("otto")
        #expect(source.messages(in: "otto").isEmpty)
        let closed = gateway.count("GET", asksPath)
        try await Task.sleep(for: .milliseconds(120))
        #expect(gateway.count("GET", asksPath) == closed)
    }

    @Test func theStoreWaitsOnTheLiveCards() async {
        let gateway = AsksGateway()
        gateway.set("GET", asksPath, (approvalJSON, 200))
        gateway.set("POST", asksPath + "/req-1", (resolvedJSON, 200))
        let source = liveSource(gateway)
        let store = WatchStore(source: source, defaults: UserDefaults(suiteName: "WatchAsksTests") ?? .standard)
        store.open("otto")
        await eventually { store.pendingApproval(in: "otto") != nil }
        #expect(store.state(in: "otto") == .awaitingApproval)
        #expect(store.pendingApproval(in: "otto")?.askID == "req-1")
        store.approve(.runOnce, in: "otto")
        await eventually { gateway.count("POST", asksPath + "/req-1") == 1 }
        #expect(gateway.calls.first { $0.method == "POST" }?.body == #"{"choice":"once"}"#)
        await eventually { store.state(in: "otto") == .idle }
        #expect(store.state(in: "otto") == .idle)
        store.close("otto")
    }
}
