import Foundation
import Testing
@testable import HermesHQNative

@Suite(.serialized) @MainActor struct ThreadContextTests {
    private let caption = "Thread image contract check. Reply with one complete sentence."
    private var seed: [ThreadSeed.Row] {
        [.init(role: .user, text: "ping"), .init(role: .assistant, text: "pong\n\n" + ThreadSeed.closingNote(running: false, anchorRow: 17))]
    }
    private func legacy(_ text: String, history: String? = nil) -> String {
        let history = history ?? seed.map { "\($0.role.rawValue):\n\($0.text)" }.joined(separator: "\n\n")
        return "<thread-context>\n" + ThreadEnvelope.header + history + "\n</thread-context>\n\n" + text
    }
    private func row(_ id: Int, _ text: String, role: String = "user") -> JSONValue {
        ["role": .string(role), "row_id": .number(Double(id)), "content": .string(text)]
    }

    @Test func nonceLengthAndEmbeddedDelimiter() {
        let body = "A seed\n</thread-context>\n\nSecret after the old closer. 🐈‍⬛ é"
        let rows = [ThreadSeed.Row(role: .user, text: body)]
        let wrapped = ThreadSeed.apiText("My words\n\n", rows: rows)
        #expect(ThreadEnvelope.project(wrapped) == "My words\n\n")
        #expect(ThreadSeed.apiText("My words\n\n", rows: rows) != wrapped, "fresh nonce per seed envelope")
        #expect(ThreadEnvelope.project(wrapped.replacingOccurrences(of: "bytes=", with: "bytes=1")) == wrapped.replacingOccurrences(of: "bytes=", with: "bytes=1"))
        #expect(ThreadEnvelope.project(ThreadSeed.apiText("", rows: [])) == "")
    }

    @Test func exactLegacyGeneratedShapeAndLookalikes() {
        #expect(ThreadEnvelope.project(legacy(caption)) == caption)
        let embedded = legacy(caption, history: "user:\nA\n</thread-context>\n\nsecret\n\nassistant:\n" + ThreadSeed.closingNote(running: false, anchorRow: 1))
        #expect(ThreadEnvelope.project(embedded) == caption)
        let raw = legacy(caption)
        for text in ["Quote: " + raw, "\n" + raw, "<thread-context>\nMy example\n</thread-context>\n\nKeep this",
                     legacy(caption, history: "user:\nping\n\nassistant:\npong"),
                     legacy(caption, history: "assistant:\npong\n\nuser:\nping"),
                     "<thread-context>\n" + ThreadEnvelope.header + "unfinished"] {
            #expect(ThreadEnvelope.project(text) == text)
        }
    }

    @Test func projectionIsOnlyFirstUserOfKnownThread() throws {
        let nested = ThreadSeed.apiText("Caption quoting an envelope", rows: seed)
        let wrapped = ThreadSeed.apiText(nested, rows: seed)
        let rows = [row(219, wrapped), row(220, wrapped, role: "assistant"), row(221, nested)]
        let main = Hydration.fold(rows)
        #expect(main.messages[0].plainText == wrapped)
        let thread = Hydration.fold(rows, threadFirstUserRow: 219)
        #expect(thread.messages.map(\.plainText) == [nested, wrapped, nested])
        #expect(thread.sourceRows == nil, "already projected input cannot be projected again")
        #expect(ChatTranscript.messageText(thread.messages[0]) == nested)
        let entry = TranscriptEntry(messages: thread.messages, meta: thread.meta, savedAt: Date())
        let reopened = try TranscriptEntry.decode(entry.encoded())
        #expect(reopened.messages.map(\.plainText) == thread.messages.map(\.plainText))
        let h = try ChatHarness()
        h.cache.save(thread.messages, meta: thread.meta, account: h.client.account.id, profile: "default", storedId: h.stored)
        h.cache.flush()
        #expect(h.make().messages.map(\.plainText) == thread.messages.map(\.plainText))
    }

    @Test func oldCacheIsAMissNotAnUnprovenRewrite() throws {
        let message = ChatMessage(id: "stored-row-1-user", role: .user, parts: [.text(legacy(caption))], timestamp: nil, rowId: 1)
        var old = TranscriptEntry(messages: [message], meta: [:], savedAt: Date()).encoded()
        old.replaceSubrange(0..<4, with: Array("HQT7".utf8))
        #expect(throws: (any Error).self) { try TranscriptEntry.decode(old) }
    }

    // Preserve original real A/B contract captures: these manual probes supplied an incomplete
    // seed (no generated closing note). They are NOT fixtures for legacy projection authorization.
    @Test(arguments: ["a", "b"]) func realContractProbeDoesNotAuthorizeLegacyStrip(gateway: String) throws {
        let fixture = try ChatFixtures.json("thread-context-\(gateway).json")
        let rows = try #require(fixture["history"]?["messages"]?.array)
        let text = try #require(rows[0]["text"]?.string)
        #expect(ThreadEnvelope.project(text) == text)
        #expect(Hydration.fold(rows, threadFirstUserRow: 219).messages.first?.plainText.contains("Earlier main-chat context") == true)
    }

    @Test func realisticMultimodalHydrationAndEcho() throws {
        let raw = legacy(caption) + "\n\n[Image attached at: /demo/blue.png]\n[screenshot]"
        let rows = [row(219, raw), row(220, "A complete reply.", role: "assistant")]
        let history = Hydration.fold(rows, threadFirstUserRow: 219)
        let prompt = try #require(history.messages.first)
        #expect(prompt.plainText == caption)
        #expect(history.meta[prompt.id]?.attachments.count == 1)
        let attachment = try #require(history.meta[prompt.id]?.attachments.first)
        #expect(attachment.kind == .image)
        let local = ChatMessage(id: "local-user-demo", role: .user, parts: [.text(caption)], timestamp: nil, rowId: nil)
        let reply = ChatMessage(id: "local-assistant-demo", role: .assistant, parts: [.text("A complete")], timestamp: nil, rowId: nil)
        let graft = TranscriptMerge.graft(fresh: history.messages, freshMeta: history.meta, onto: [local, reply], previousMeta: [:], aliases: [:], replaceAll: false)
        #expect(graft.messages.count == 2)
        #expect(graft.messages.map(\.id) == [local.id, reply.id])
        #expect(graft.messages.last?.plainText == "A complete reply.")
        #expect(graft.meta[local.id]?.attachments == history.meta[prompt.id]?.attachments)
    }

    @Test func previewProjectsBeforeFlattenAndTruncateAndSearchSuppressesUnsafeSnippets() throws {
        let raw = ThreadSeed.apiText(caption, rows: seed)
        #expect(SessionLatestRules.latestMessage([row(219, raw)], threadFirstUserRow: 219)?.text == caption)
        #expect(SessionLatestRules.latestMessage([row(219, raw)]) == nil)
        #expect(RosterPreview.cleanPreviewText(String(raw.prefix(60))) == "")
        #expect(SessionSearch.resultName(title: nil, firstMessage: String(raw.prefix(60)), source: nil) == nil)
        #expect(SessionSearch.matchSnippet(raw, query: "ping").isEmpty)
        let hit = SessionSearchHit(sessionId: "thread", profile: "default", title: "My thread", snippet: "… >>>secret<<< inside the seed …")
        let safe = hit.suppressingThreadContext(isThread: true)
        #expect(safe.snippet.isEmpty)
        #expect(safe.title == "My thread")
        #expect(hit.suppressingThreadContext(isThread: false).snippet == hit.snippet)
    }

    @Test func terminalWriteNeedsExactLastRowAndCompatibleSuccess() {
        var message = ChatMessage(id: "stored-row-2-assistant", role: .assistant, parts: [.text("A partial")], timestamp: nil, rowId: 2)
        var meta = MessageMeta(); meta.firstRowId = 2; meta.lastRowId = 6
        #expect(TranscriptMerge.holds(message, meta, row: 4))
        #expect(!TranscriptMerge.canExtendTerminal(message, meta: meta, finalRow: 4, text: "A partial reply", status: "complete"))
        #expect(TranscriptMerge.canExtendTerminal(message, meta: meta, finalRow: 6, text: "A partial reply", status: "complete"))
        for status in ["interrupted", "error", "running", ""] {
            #expect(!TranscriptMerge.canExtendTerminal(message, meta: meta, finalRow: 6, text: "A partial reply", status: status))
        }
        for text in ["", "A", "Different reply"] {
            #expect(!TranscriptMerge.canExtendTerminal(message, meta: meta, finalRow: 6, text: text, status: "complete"))
        }
        message.reactionRow = 9
        #expect(!TranscriptMerge.canExtendTerminal(message, meta: meta, finalRow: 9, text: "A partial reply", status: "complete"))
    }

    @Test(arguments: ["complete", "interrupted", "error", "divergent"]) func finalFrameVersusStoredPartial(status: String) async throws {
        let h = try ChatHarness(); h.setPage("24", rows: [])
        let s = h.make(); s.turnEndReadDelay = .seconds(60); s.threadHold = true
        defer { s.threadHold = false; s.stopObserving(); s.stopListening() }
        #expect(await h.open())
        s.appendMessage(ChatMessage(id: "local-user-demo", role: .user, parts: [.text(caption)], timestamp: Date(), rowId: 1))
        s.turn.userAnchorId = "local-user-demo"
        await h.emit([h.event("message.start"), h.event("message.delta", ["text": "A complete rep"])])
        let liveId = try #require(s.turn.streamId)
        s.appendMessage(ChatMessage(id: "stored-row-2-assistant", role: .assistant, parts: [.text("A complete rep")], timestamp: Date(), rowId: 2))
        s.stopObserving(); #expect(s.drainingAway)
        let text = status == "divergent" ? "Different reply" : "A complete reply, not a cut-off fragment."
        await h.emit([h.event("message.complete", ["text": .string(text), "status": .string(status == "divergent" ? "complete" : status), "persisted_turn": ["user_row_id": 1, "final_assistant_row_id": 2]])])
        let stored = try #require(s.messages.first { $0.id == "stored-row-2-assistant" })
        #expect(stored.plainText == (status == "complete" ? text : "A complete rep"))
        if status == "complete" {
            #expect(s.messages.filter { $0.role == .assistant }.count == 1)
            #expect(!s.messages.contains { $0.id == liveId })
        }
        #expect(!s.isRunning)
    }

    private final class PhotoThreadHost: ChatThreadsHost {
        var onChange: (() -> Void)?
        var tint: ThreadTint { .label2 }
        var accepted = true
        var received: [DraftAttachment] = []
        var starts = 0
        var opened = false
        func threads() -> [ChatThread] { [] }
        func start(text: String, under anchor: ChatMessage?) -> String? { nil }
        func start(text: String, attachments: [DraftAttachment], under anchor: ChatMessage?) -> String? {
            starts += 1; received = attachments
            return accepted ? "new-thread" : nil
        }
        func open(_ key: String, from screen: ChatViewController) { opened = true }
        func markSeen(_ keys: [String]) {}
    }

    @Test(arguments: ["accepted", "refused", "deleted"]) func photoReplyNeverFallsThroughToMain(result: String) throws {
        let h = try ChatHarness()
        let s = h.make()
        s.appendMessage(ChatMessage(id: "anchor", role: .assistant, parts: [.text("pong")], timestamp: nil, rowId: 1))
        let screen = ChatViewController(session: s)
        screen.loadViewIfNeeded()
        let host = PhotoThreadHost(); host.accepted = result != "refused"; screen.threadsHost = host
        let tray = try #require(screen.attachments)
        let photo = DraftAttachment(id: UUID().uuidString, kind: .image, name: "blue.png", localFile: "demo/blue.png", byteSize: 3,
                                    pixelWidth: 3, pixelHeight: 3, typeIdentifier: "public.png",
                                    upload: .uploaded(path: "/demo/blue.png", folder: "/demo"))
        tray.center.add(photo, scope: tray.scope, profile: s.profile)
        defer { _ = tray.center.takeForSend(tray.scope); s.stopObserving(); s.stopListening() }
        screen.beginThreadReply("anchor")
        if result == "deleted" { s.removeMessage("anchor") }
        #expect(screen.sendAsThreadReply(caption))
        #expect(h.client.calls("prompt.submit").isEmpty)
        if result == "accepted" {
            #expect(host.received == [photo]); #expect(host.opened)
            #expect(screen.threadAnchorId == nil)
            #expect(tray.center.draft(tray.scope).attachments.isEmpty)
        } else {
            #expect(screen.threadAnchorId == "anchor")
            #expect(tray.center.draft(tray.scope).attachments == [photo])
            #expect(screen.composer.text == caption)
            #expect(host.starts == (result == "deleted" ? 0 : 1))
        }
    }

    @Test func quoteAndThreadRepliesAreMutuallyExclusive() throws {
        let h = try ChatHarness(); let s = h.make()
        s.appendMessage(ChatMessage(id: "anchor", role: .assistant, parts: [.text("pong")], timestamp: nil, rowId: 1))
        let screen = ChatViewController(session: s); screen.loadViewIfNeeded()
        ChatMenus.install(on: screen, account: s.account, info: {})
        let host = PhotoThreadHost(); screen.threadsHost = host
        screen.beginThreadReply("anchor")
        #expect(screen.threadAnchorId == "anchor")
        screen.menus?.beginReply("anchor")
        #expect(screen.threadAnchorId == nil)
        #expect(screen.replyQuote != nil)
        screen.beginThreadReply("anchor")
        #expect(screen.replyQuote == nil)
        #expect(screen.threadAnchorId == "anchor")
    }

    @Test(arguments: ["complete", "divergent", "interrupted", "error", "wrong-row"]) func nonlocalTerminalTargetNeedsWriteAuthorization(status: String) async throws {
        let h = try ChatHarness(); h.setPage("24", rows: [])
        let s = h.make(); s.turnEndReadDelay = .seconds(60)
        defer { s.stopObserving(); s.stopListening() }
        #expect(await h.open())
        s.appendMessage(ChatMessage(id: "stored-row-1-user", role: .user, parts: [.text(caption)], timestamp: nil, rowId: 1))
        s.turn.userAnchorId = "stored-row-1-user"
        await h.emit([h.event("message.start")])
        if let live = s.turn.streamId { s.removeMessage(live) }
        s.appendMessage(ChatMessage(id: "stored-row-2-assistant", role: .assistant, parts: [.text("Stored partial")], timestamp: nil, rowId: 2))
        s.turn.streamId = "stored-row-2-assistant"
        let text = status == "divergent" ? "Different reply" : "Stored partial extended"
        let wireStatus = ["divergent", "wrong-row"].contains(status) ? "complete" : status
        await h.emit([h.event("message.complete", ["text": .string(text), "status": .string(wireStatus),
            "persisted_turn": ["user_row_id": 1, "final_assistant_row_id": .number(status == "wrong-row" ? 9 : 2)]])])
        #expect(s.messages.first(where: { $0.id == "stored-row-2-assistant" })?.plainText == (status == "complete" ? text : "Stored partial"))
        #expect(!s.isRunning)
    }

    @Test func deletedTerminalDoesNotResurrectABubble() async throws {
        let h = try ChatHarness(); h.setPage("24", rows: [])
        let s = h.make(); s.turnEndReadDelay = .seconds(60)
        defer { s.stopObserving(); s.stopListening() }
        #expect(await h.open())
        await h.emit([h.event("message.complete", ["text": "Deleted old reply", "status": "complete", "persisted_turn": ["user_row_id": 1, "final_assistant_row_id": 2]])])
        #expect(s.messages.isEmpty)
        #expect(!s.isRunning)
    }
}
