#if DEBUG && targetEnvironment(macCatalyst)
import Testing
import UIKit
@testable import HermesHQNative

/// The folded rail shows the same places and the user's separators, in the same order, as the open sidebar: no forced
/// Chats/Bots pair and no line of its own (PR #1221: every separator is the user's).
@MainActor
struct MacSidebarRailOrderTests {
    private func order(_ sidebar: MacSidebar) -> [String] { sidebar.debugSequence }

    private let bots = SidebarEntry.place(.main(.bots))
    private let tasks = SidebarEntry.place(.page("tasks"))
    private let chats = SidebarEntry.place(.main(.sessions))

    @Test func sequenceKeepsTheUsersOrderAndLines() {
        let placed: [TabChoice] = [.main(.sessions), .page("tasks"), .main(.bots)]
        #expect(MacSidebar.railSequence([bots, tasks, chats], placed: placed) == [bots, tasks, chats])
        #expect(MacSidebar.railSequence([bots, .separator(0), tasks, chats], placed: placed) == [bots, .separator(0), tasks, chats])
        // A place with no row (Bots while its bots are in the sidebar) is skipped; an unordered row goes last.
        #expect(MacSidebar.railSequence([bots, tasks, chats], placed: [.main(.sessions), .page("tasks")]) == [tasks, chats])
        #expect(MacSidebar.railSequence([tasks], placed: [.page("tasks"), .main(.sessions)]) == [tasks, chats])
    }

    @Test func openClawSequenceIsTheSameLayoutEitherWay() {
        // The layout is projected for OpenClaw once (`SidebarLayout.displayed`); the sequence adds nothing of its own.
        let layout = SidebarLayout.displayed([bots, .separator(0), tasks, chats], openClaw: true)
        let placed = layout.compactMap(\.place)
        #expect(MacSidebar.railSequence(layout, placed: placed) == layout)
        #expect(MacSidebar.railSequence(layout, placed: placed.reversed()) == layout)
    }

    @Test func dragAndMenuAreOnTheFoldedRowsToo() {
        let tabs = MainTabController(services: FakeAppServices()) { _ in UIViewController() }
        let sidebar = MacSidebar(tabs: tabs)
        let wasFolded = MacSidebar.isCollapsed
        defer { if MacSidebar.isCollapsed != wasFolded { sidebar.toggleCollapsed() } }
        func interactions(folded: Bool) -> [String] {
            if MacSidebar.isCollapsed != folded { sidebar.toggleCollapsed() }
            sidebar.rebuild()
            return sidebar.debugPlaceInteractions
        }
        let open = interactions(folded: false)
        #expect(interactions(folded: true) == open)
    }

    @Test func foldedRailFollowsTheSameOrderAndSeparatorsAsTheOpenSidebar() {
        let tabs = MainTabController(services: FakeAppServices()) { _ in UIViewController() }
        let sidebar = MacSidebar(tabs: tabs)
        let accountId = tabs.services.account?.id
        let defaults = UserDefaults.standard
        let orderKey = accountId.map(TabOrder.key(for:)) ?? TabOrder.key
        let separatorKey = accountId.map(SidebarLayout.key(for:)) ?? SidebarLayout.key
        let storedOrder = defaults.object(forKey: orderKey)
        let storedSeparators = defaults.object(forKey: separatorKey)
        let wasFolded = MacSidebar.isCollapsed
        defer {
            if MacSidebar.isCollapsed != wasFolded { sidebar.toggleCollapsed() }
            if let storedOrder { defaults.set(storedOrder, forKey: orderKey) } else { defaults.removeObject(forKey: orderKey) }
            if let storedSeparators { defaults.set(storedSeparators, forKey: separatorKey) } else { defaults.removeObject(forKey: separatorKey) }
        }
        // The owner's case: Bots before Chats and no separator beside them.
        var entries = SidebarLayout.entries(for: accountId)
        entries.removeAll { $0.isSeparator }
        if let bots = entries.firstIndex(of: .place(.main(.bots))), let chats = entries.firstIndex(of: .place(.main(.sessions))), bots > chats {
            entries.swapAt(bots, chats)
        }
        SidebarLayout.set(entries, for: accountId)

        if MacSidebar.isCollapsed { sidebar.toggleCollapsed() }
        sidebar.rebuild()
        let open = order(sidebar)
        #expect(!open.contains("|"))
        #expect(!open.isEmpty)
        sidebar.toggleCollapsed()
        sidebar.rebuild()
        #expect(MacSidebar.isCollapsed)
        #expect(order(sidebar) == open)   // no line the user didn't put there

        // A user separator after the first place shows in both, at the same spot.
        var withLine = entries
        withLine.insert(.separator(0), at: 1)
        SidebarLayout.set(withLine, for: accountId)
        sidebar.rebuild()
        let folded = order(sidebar)
        sidebar.toggleCollapsed()
        sidebar.rebuild()
        #expect(order(sidebar) == folded)
        #expect(folded.filter { $0 == "|" }.count == 1)
        #expect(folded.firstIndex(of: "|") == (open.isEmpty ? nil : 1))
    }
}
#endif
