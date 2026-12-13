// [watch] "Open on iPhone" from the Apple Watch (#1149): which chat the Handoff names and which message it brings on
// screen. Made-up ids only.

import Foundation
import Testing
@testable import HermesHQNative

@Suite("Watch Handoff opens a chat")
struct WatchOpenRoutingTests {
    private func bot(_ id: String, session: String?) -> Bot {
        Bot(id: id, name: id.capitalized, role: nil, preview: nil, lastActive: nil, isWorking: false, unread: false, pinned: false,
            pinOrder: nil, sectionName: nil, hidden: false, canonicalSessionId: session, head: nil)
    }

    private func message(_ id: String, row: Int?) -> ChatMessage {
        ChatMessage(id: id, role: .assistant, parts: [], timestamp: nil, rowId: row)
    }

    @Test func theChatTheWatchNamedWinsElseTheBotsBotChat() {
        let bots = [bot("otto", session: "20260101_090000_aa0001"), bot("ivy", session: nil)]
        #expect(WatchOpenRouting.stored(for: .init(gateway: nil, profile: "otto", session: "thread-9", row: nil), bots: bots) == "thread-9")
        #expect(WatchOpenRouting.stored(for: .init(gateway: nil, profile: "otto", session: nil, row: nil), bots: bots) == "20260101_090000_aa0001")
        #expect(WatchOpenRouting.stored(for: .init(gateway: nil, profile: "ivy", session: nil, row: nil), bots: bots) == nil)
        #expect(WatchOpenRouting.stored(for: .init(gateway: nil, profile: "nobody", session: nil, row: nil), bots: bots) == nil)
    }

    @Test func aSessionIdAnAlertWouldRefuseIsRefused() {
        let bots = [bot("otto", session: "20260101_090000_aa0001")]
        // Bad characters fall back to the bot's own chat, never to the odd id.
        #expect(WatchOpenRouting.stored(for: .init(gateway: nil, profile: "otto", session: "../x y", row: nil), bots: bots) == "20260101_090000_aa0001")
    }

    @Test func theActivityTypeIsListedInTheAppsInfoPlist() throws {
        let plist = try #require(Bundle.main.object(forInfoDictionaryKey: "NSUserActivityTypes") as? [String])
        #expect(plist.contains(WatchOpenTarget.activityType))
    }

    @Test func aRowIsFoundExactlyOrBetweenItsNeighbours() {
        let messages = [message("a", row: 10), message("b", row: 14), message("local", row: nil), message("c", row: 20)]
        #expect(WatchRowAnchor.place(ofRow: 14, in: messages) == .found("b"))
        // A tool row inside a turn belongs to the message of its first row.
        #expect(WatchRowAnchor.place(ofRow: 16, in: messages) == .found("b"))
        #expect(WatchRowAnchor.place(ofRow: 20, in: messages) == .found("c"))
    }

    @Test func aRowTheChatDoesntHoldYetWaits() {
        let messages = [message("a", row: 10), message("b", row: 14)]
        #expect(WatchRowAnchor.place(ofRow: 5, in: messages) == .pending)    // older than what is loaded
        #expect(WatchRowAnchor.place(ofRow: 40, in: messages) == .pending)   // newer than a cached page
        #expect(WatchRowAnchor.place(ofRow: 1, in: []) == .pending)
    }
}
