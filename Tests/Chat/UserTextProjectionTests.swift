import Foundation
import Testing
@testable import HermesHQNative

@Suite(.serialized) @MainActor struct UserTextProjectionTests {
    private var full: String { UserTextProjection.autoTag + "\n" + UserTextProjection.autoParagraph + "\n\n" }
    private var short: String { UserTextProjection.autoTag + "\n\n" }
    private func row(_ text: String, role: String = "user", id: Int = 1, original: String? = nil, submission: String? = nil, owner: String? = nil) -> JSONValue {
        var r: [String: JSONValue] = ["role": .string(role), "row_id": .number(Double(id)), "content": .string(text)]
        var metadata: [String: JSONValue] = [:]
        if let original { metadata["typed_ask"] = .string(original) }
        if let submission { metadata["submission_id"] = .string(submission) }
        if let owner { metadata["gateway_input_owner"] = .string(owner) }
        if !metadata.isEmpty { r["display_metadata"] = .object(metadata) }
        return .object(r)
    }

    @Test func guidanceResourceIsExactlyPinned() throws {
        let url = try #require(Bundle.main.url(forResource: "ConversationGuidance", withExtension: "txt"))
        let resource = try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(resource == UserTextProjection.autoTag + "\n" + UserTextProjection.autoParagraph)
    }

    @Test(arguments: [false, true], [false, true]) func mainAndWatchShapes(expanded: Bool, watch: Bool) throws {
        let caption = "Check the blue kite."
        let suffix = watch ? "\n\n[Sent from HQ on Apple Watch]" : ""
        let raw = (expanded ? full : short) + caption + suffix
        let page = Hydration.fold([row(raw, original: caption), row(raw, role: "assistant", id: 2)])
        #expect(page.messages.map(\.plainText) == [caption, raw])
        let watchLines = VisibleText.lines([.init(role: "user", kind: nil, text: raw, originalUserText: caption), .init(role: "assistant", kind: nil, text: raw)])
        #expect(watchLines.compactMap { $0?.text } == [caption, raw])
        #expect(SessionLatestRules.latestMessage([row(raw, original: caption)])?.text == caption)
        let reopened = try TranscriptEntry.decode(TranscriptEntry(messages: page.messages, meta: page.meta, savedAt: Date()).encoded())
        #expect(reopened.messages.map(\.plainText) == [caption, raw])
    }

    @Test func completeLiteralTagsAndParagraphsAreNotProvenance() {
        for raw in [short + "My literal marker.", full + "My literal example.", "I mention [Hermes HQ Auto] here",
                    "Quote: " + short + "words", "\n" + short + "words", "[Hermes HQ Auto]\nwords",
                    "[Hermes HQ Auto]\n[Different guidance]\n\nwords",
                    "[Hermes HQ Auto]\n" + UserTextProjection.autoParagraph + " altered\n\nwords"] {
            #expect(UserTextProjection.project(raw) == raw)
            #expect(Hydration.fold([row(raw)]).messages.first?.plainText == raw.trimmingCharacters(in: .whitespacesAndNewlines))
            #expect(Hydration.fold([row(raw, original: raw)]).messages.first?.plainText == raw.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    @Test func nestedCaptionIsNeverReprojectedByHydrationCacheOrLatest() throws {
        let caption = short + "This is my literal caption."
        let wrapped = full + caption
        let page = Hydration.fold([row(wrapped, original: caption)])
        #expect(page.messages.first?.plainText == caption)
        let reopened = try TranscriptEntry.decode(TranscriptEntry(messages: page.messages, meta: page.meta, savedAt: Date()).encoded())
        #expect(reopened.messages.first?.plainText == caption)
        #expect(VisibleText.lines([.init(role: "user", kind: nil, text: caption, alreadyProjected: true)]).first??.text == caption)
        var projected = try #require(row(wrapped).object)
        projected["display_content"] = .string(caption)
        projected["display_metadata"] = ["typed_ask": "This is my literal caption."]
        #expect(SessionLatestRules.latestMessage([.object(projected)])?.text == "[Hermes HQ Auto] This is my literal caption.")
    }

    @Test func watchAutoAndThreadComposeWithOneProjectionPerLayer() {
        let caption = short + "Literal Auto caption inside a thread."
        let seed = ThreadEnvelope.wrap(caption, history: "user:\nseed")
        let raw = full + seed + "\n\n[Sent from HQ on Apple Watch]"
        #expect(Hydration.fold([row(raw, original: seed)], threadFirstUserRow: 1).messages.first?.plainText == caption)
        #expect(VisibleText.lines([.init(role: "user", kind: nil, text: raw, firstThreadUser: true, originalUserText: seed)]).first??.text == caption)
        #expect(Hydration.fold([row(raw, original: seed)]).messages.first?.plainText == seed)
        #expect(Hydration.fold([row("first"), row(raw, id: 2, original: seed)], threadFirstUserRow: 1).messages.last?.plainText == seed)
    }

    @Test(arguments: [false, true], [false, true]) func crossDeviceUsesOnlyServerMetadata(legacy: Bool, nestedLiteral: Bool) throws {
        let caption = nestedLiteral ? short + "A literal tag 🐈‍⬛." : "Check the blue kite."
        let prefix = UserTextProjection.autoTag + "\n" + (legacy ? UserTextProjection.legacyAutoParagraph : UserTextProjection.autoParagraph) + "\n\n"
        let raw = prefix + caption
        let submission = "hq-local-user-777-424242"
        let owner = "00000000-0000-5000-8000-000000000001"
        #expect(AutoProjectionReceipts.originalText(for: raw, submissionID: submission) == nil)
        let stored = row(raw, submission: submission, owner: owner)
        #expect(stored["display_metadata"]?.object?.count == 2)
        let page = Hydration.fold([stored])
        #expect(page.messages.first?.plainText == caption)
        #expect(SessionLatestRules.latestMessage([stored])?.text == VisibleText.flat(caption))
        #expect(VisibleText.lines([.init(role: "user", kind: nil, text: raw, submissionID: submission, gatewayInputOwner: owner)]).first??.text == caption)
        let reopened = try TranscriptEntry.decode(TranscriptEntry(messages: page.messages, meta: page.meta, savedAt: Date()).encoded())
        #expect(reopened.messages.first?.plainText == caption)
        // No server metadata means even the complete version-exact example stays literal.
        #expect(Hydration.fold([row(raw)]).messages.first?.plainText == raw)
        #expect(Hydration.fold([row(caption, submission: submission, owner: owner)]).messages.first?.plainText == caption)
        // Exercise the alternate text-key history shape used by older gateways.
        let textRow: JSONValue = ["role": "user", "text": .string(raw), "display_metadata": stored["display_metadata"]!]
        #expect(Hydration.fold([textRow]).messages.first?.plainText == caption)
    }

    @Test func serverMetadataRequiresBothExactIDShapesAndKnownFullGuidance() {
        let id = "hq-local-user-777-424242", owner = "00000000-0000-5000-8000-000000000001"
        let raw = full + "Words"
        for (submission, stamp) in [(id, nil), (nil, owner), ("other-client-777-424242", owner),
                                    (id + "\n", owner), (id, "demo-owner"), (id, owner + "\n")] as [(String?, String?)] {
            #expect(Hydration.fold([row(raw, submission: submission, owner: stamp)]).messages.first?.plainText == raw)
        }
        for text in [short + "Words", full.replacingOccurrences(of: "Answer quick questions directly.", with: "Different guidance.") + "Words", "Quote: " + raw] {
            #expect(Hydration.fold([row(text, submission: id, owner: owner)]).messages.first?.plainText == text)
        }
        for suffix in ["queued-", "queued-auto-", "queued-inline-", "queued-inline-auto-"] {
            let queued = "hq-local-user-" + suffix + "00000000-0000-4000-8000-000000000001"
            #expect(Hydration.fold([row(raw, submission: queued, owner: owner)]).messages.first?.plainText == "Words")
        }
        var trusted = row(raw, submission: id, owner: owner).object!
        trusted["display_content"] = .string(raw)
        #expect(Hydration.fold([.object(trusted)]).messages.first?.plainText == raw)
    }

    @Test(arguments: ["Check the blue kite.", "[Hermes HQ Auto]\n\nA literal tag."]) func realAutoAdmissionRestoresOnlyItsOwnOriginalText(caption: String) async throws {
        let h = try ChatHarness(stored: UUID().uuidString, ready: ["session_authority": true])
        h.setPage("24", rows: [])
        let s = h.make()
        defer { s.stopObserving(); s.stopListening() }
        try #require(await h.open())
        s.applyServerQueue(from: ["queue_held": false, "pending": []])
        h.client.onCall { method, _ in method == "prompt.submit" ? ["status": "started", "user_row_id": 1] : [:] }
        s.send(caption, mode: .auto)
        try #require(await waitUntil { h.client.calls("prompt.submit").count == 1 })
        let params = try #require(h.client.calls("prompt.submit").first?.params)
        let model = try #require(params["api_text"]?.string)
        let submission = try #require(params["submission_id"]?.string)
        // Older gateways stamp typed_ask after expanding api_text. It must not mask
        // the stronger local admission receipt.
        let stored = row(model, original: model, submission: submission)
        #expect(Hydration.fold([stored]).messages.first?.plainText == caption)
        #expect(SessionLatestRules.latestMessage([stored])?.text == VisibleText.flat(caption))
        #expect(VisibleText.lines([.init(role: "user", kind: nil, text: model, submissionID: submission)]).first??.text == caption)
        #expect(Hydration.fold([row(model, submission: "different-admission")]).messages.first?.plainText == model)
        #expect(!UserTextProjection.isUnsafePreview(caption))
        #expect(!SessionSearch.matchSnippet(caption).isEmpty)
    }

    @Test func admissionReceiptsAreExactBoundedAndSurviveReload() throws {
        let suite = "q-thread-ctx-tests-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let caption = "Żółty latawiec 🐈‍⬛ é"
        let raw = full + caption
        AutoProjectionReceipts.record(submissionID: "hq-demo-1", text: caption, modelText: raw, defaults: defaults)
        let reopened = try #require(UserDefaults(suiteName: suite))
        #expect(AutoProjectionReceipts.originalText(for: raw, submissionID: "hq-demo-1", defaults: reopened) == caption)
        #expect(AutoProjectionReceipts.originalText(for: raw, submissionID: "hq-other", defaults: reopened) == nil)
        #expect(AutoProjectionReceipts.originalText(for: raw + " changed", submissionID: "hq-demo-1", defaults: reopened) == nil)
        #expect(AutoProjectionReceipts.originalText(for: full + "Different", submissionID: "hq-demo-1", defaults: reopened) == nil)
        #expect(UserTextProjection.project(raw, originalUserText: caption) == caption)
        for n in 2...130 {
            AutoProjectionReceipts.record(submissionID: "hq-demo-\(n)", text: caption, modelText: raw, defaults: defaults)
        }
        #expect(AutoProjectionReceipts.originalText(for: raw, submissionID: "hq-demo-1", defaults: defaults) == nil)
    }
}
