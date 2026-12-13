// The stored user row carries the device attribution line (MessageOrigin.apiText). It must never show, and must not
// stop the sent bubble and its stored row from being one message.

import Foundation
import Testing
@testable import HermesHQNative

@Suite("Origin suffix display", .serialized)
@MainActor
struct MessageOriginDisplayTests {
    private let png = "data:image/png;base64," + String(repeating: "A", count: 200)

    @Test(arguments: [
        "Demo\n\n[Sent from HQ on iPhone]", "Demo\n\n[Sent from HQ on iPad]", "Demo\n\n[Sent from HQ on Apple Watch]",
        "Demo\n\n[Sent from HQ on Mac “My Mac”]", "Demo\n\n[Sent from HQ on iPhone “Demo phone”]\n", "Demo\r\n\r\n[Sent from HQ on Mac]  \n\n",
    ]) func suffixIsStripped(_ stored: String) {
        #expect(MessageOrigin.strippingSuffix(stored) == "Demo")
        #expect(Hydration.strippingTurnContext(stored) == "Demo")
        #expect(Hydration.displayContent(role: "user", content: .string(stored)) == "Demo")
    }

    @Test func everyApiTextVariantRoundTrips() {
        for origin in [MessageOrigin(kind: .iPhone), MessageOrigin(kind: .mac, name: "My Mac"), MessageOrigin(kind: .watch)] {
            let sent = MessageOrigin.apiText("@file:/demo/a.txt\n\nLook", origin: origin, authority: true) ?? ""
            #expect(MessageOrigin.strippingSuffix(sent) == "@file:/demo/a.txt\n\nLook")
        }
    }

    @Test func legitimatePhraseIsUntouched() {
        for text in ["I wrote [Sent from HQ on iPhone] in the middle\nand more",
                     "[Sent from HQ on iPhone] first\n\nthen text",
                     "ends inline [Sent from HQ on iPhone]",
                     "Demo\n\n[Sent from HQ on Android]",
                     "Demo\n\n[Sent from HQ on iPhone] trailing words"] {
            #expect(MessageOrigin.strippingSuffix(text) == text)
            #expect(Hydration.displayContent(role: "user", content: .string(text)) == text)
            #expect(Hydration.strippingTurnContext(text) == text)
        }
        // Assistant rows are never touched.
        let reply = "Quote:\n\n[Sent from HQ on iPhone]"
        #expect(Hydration.displayContent(role: "assistant", content: .string(reply)) == reply)
    }

    @Test func storedPhotoRowShowsCleanText() {
        let rows: [JSONValue] = [
            ["role": "user", "content": [["type": "text", "text": "what is this?\n\n[Sent from HQ on iPhone]"],
                                         ["type": "image_url", "image_url": ["url": .string(png)]]], "id": 1, "timestamp": 1],
            ["role": "user", "content": [["type": "text", "text": "[Sent from HQ on iPhone]"],
                                         ["type": "image_url", "image_url": ["url": .string(png)]]], "id": 2, "timestamp": 2],
            ["role": "user", "content": "plain\n\n[Sent from HQ on Mac “My Mac”]", "id": 3, "timestamp": 3],
        ]
        let folded = Hydration.fold(rows, pageSeq: 1)
        let users = folded.messages.filter { $0.role == .user }
        #expect(users.count == 3)
        #expect(users.allSatisfy { !$0.plainText.contains("Sent from HQ") })
        #expect(users.first?.plainText == "what is this?")
        #expect(users.last?.plainText == "plain")
    }

    @Test func displayKeyMatchesWithAndWithoutSuffix() {
        let sent = "what is this?"
        let stored = "what is this?\n\n[Sent from HQ on iPhone]"
        #expect(Hydration.userDisplayKey(stored) == Hydration.userDisplayKey(sent))
        let withImage = "[image]\nwhat is this?\n\n[Sent from HQ on Mac “My Mac”]"
        #expect(Hydration.userDisplayKey(withImage) == Hydration.userDisplayKey("[image]\nwhat is this?"))
        // Context Hermes appends after the attribution line goes too.
        #expect(Hydration.strippingTurnContext("Hi\n\n[Sent from HQ on iPhone]\n(Hermes HQ: steer)") == "Hi")
    }

    @Test func sessionListSnippetIsClean() {
        let snippet = Hydration.strippingTurnContext("Plan the trip\n\n[Sent from HQ on iPad]")
        #expect(snippet == "Plan the trip")
    }

    @Test func sentBubbleAndGatewayPromptWithSuffixAreOneBubble() async throws {
        let h = try ChatHarness()
        try h.setPage("24", "perf-page-latest-24.json")
        let s = h.make()
        #expect(await h.open())
        _ = await waitUntil { s.olderTask == nil }
        let baseRows = try ChatFixtures.json("perf-page-latest-24.json")["messages"]?.array ?? []
        let suffixed = "go\n\n[Sent from HQ on iPhone]"   // what the gateway stores and reports as the turn's prompt
        h.client.onCall { method, _ in
            switch method {
            case "prompt.submit": return ["status": "streaming", "user_row_id": 5000]
            case "session.activate":
                return ["session_id": "5cc537d1", "running": true, "inflight": ["user": .string(suffixed), "assistant": "Checking. ", "streaming": true]]
            case "session.events.since":
                return ["events": [], "latest_seq": 99, "truncated": true, "count": 0, "epoch": "fixture-epoch", "open_requests": []]
            default: return [:]
            }
        }
        s.send("go", display: nil, origin: MessageOrigin(kind: .iPhone))
        await h.emit([h.event("message.start", seq: 1), h.event("message.delta", ["text": "Checking. "], seq: 2)])
        h.setPage("24", rows: Array(baseRows.suffix(23)) + [
            ["role": "user", "content": .string(suffixed), "row_id": 5000, "timestamp": 1791590000],
            ["role": "assistant", "content": "Checking. ", "row_id": 5001, "timestamp": 1791590001]], hasMore: true)
        h.client.setReady(["heartbeat": true, "change_events": true, "replay_epoch": "fixture-epoch"])
        #expect(await waitUntil { !h.client.calls("session.events.since").isEmpty })
        try? await Task.sleep(for: .milliseconds(150))
        s.flushChanges()
        #expect(s.messages.filter { $0.role == .user && $0.plainText.hasPrefix("go") }.map(\.plainText) == ["go"])
        #expect(s.messages.allSatisfy { !$0.plainText.contains("[Sent from HQ on") })
    }

    @Test func lostSendMatchesStoredRowWithSuffix() {
        #expect(Hydration.userDisplayKey("Demo request\n\n[Sent from HQ on iPhone]") == Hydration.userDisplayKey("Demo request"))
    }
}
