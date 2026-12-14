#if DEBUG && targetEnvironment(macCatalyst)
import Testing
import UIKit
@testable import HermesHQNative

/// The folded rail shows the same places and the user's separators, in the same order, as the open sidebar: no forced
/// Chats/Bots pair and no line of its own: every separator is the user's. (Reverses the folded pair #1221 kept.)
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
        // What the projection leaves standing alone is not drawn, in either width: the layout keeps it.
        let alone = SidebarLayout.displayed([.separator(0), bots, .separator(1), .separator(2), tasks, chats, .separator(3)], openClaw: true)
        let shown = MacSidebar.displayedSequence(alone, placed: alone.compactMap(\.place))
        #expect(!(shown.first?.isSeparator ?? true) && !(shown.last?.isSeparator ?? true))
        #expect(!zip(shown, shown.dropFirst()).contains { $0.isSeparator && $1.isSeparator })
        #expect(shown.filter { !$0.isSeparator } == alone.filter { !$0.isSeparator })
    }

    @Test func loneLinesAreCollapsedInTheDisplayOnly() {
        let layout: [SidebarEntry] = [.separator(0), bots, .separator(1), .separator(2), tasks, .separator(3), chats, .separator(4)]
        let all: [TabChoice] = [.main(.bots), .page("tasks"), .main(.sessions)]
        #expect(MacSidebar.displayedSequence(layout, placed: all) == [bots, .separator(1), tasks, .separator(3), chats])
        // Tasks has no row: the lines round it meet and become one.
        #expect(MacSidebar.displayedSequence(layout, placed: [.main(.bots), .main(.sessions)]) == [bots, .separator(1), chats])
        #expect(layout.count == 8)   // the layout is untouched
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
        #expect(!open.isEmpty && open.allSatisfy { $0.contains("drag true") })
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
        let hadBots = MacSidebar.botsInSidebar
        MacSidebar.botsInSidebar = false   // Bots has a row, whatever this Mac chose
        defer {
            MacSidebar.botsInSidebar = hadBots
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
        #expect(!open.contains("—"))
        #expect(!open.isEmpty)
        sidebar.toggleCollapsed()
        sidebar.rebuild()
        #expect(MacSidebar.isCollapsed)
        #expect(order(sidebar) == open)   // no line the user didn't put there
        #expect(!order(sidebar).contains("—"))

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
        #expect(!folded.contains("—"))
        #expect(folded.firstIndex(of: "|") == 1)   // Bots has a row here, so the line sits after the first place
    }

    @Test func toolsSitAfterThePlacesFoldedAndOpen() {
        // `-HQDemoPages` gives the fake services a gateway nobody answers, so the real page tabs, and Tools, are made.
        let defaults = UserDefaults.standard
        let hadDemoPages = defaults.object(forKey: "HQDemoPages")
        defaults.set(true, forKey: "HQDemoPages")
        let tabs = MainTabController(services: FakeAppServices()) { _ in UIViewController() }
        let sidebar = MacSidebar(tabs: tabs)
        let wasFolded = MacSidebar.isCollapsed
        let hadBots = MacSidebar.botsInSidebar
        MacSidebar.botsInSidebar = false
        defer {
            MacSidebar.botsInSidebar = hadBots
            if MacSidebar.isCollapsed != wasFolded { sidebar.toggleCollapsed() }
            if let hadDemoPages { defaults.set(hadDemoPages, forKey: "HQDemoPages") } else { defaults.removeObject(forKey: "HQDemoPages") }
        }
        if MacSidebar.isCollapsed { sidebar.toggleCollapsed() }
        sidebar.rebuild()
        let open = order(sidebar)
        sidebar.toggleCollapsed()
        sidebar.rebuild()
        let folded = order(sidebar)
        #expect(open.filter { $0 == "Tools" }.count == 1, "the open heading is found: \(open)")
        #expect(folded.filter { $0 == "Tools" }.count == 1, "the folded button is found: \(folded)")
        #expect(folded == open)   // the places, then Tools, the same either width
        #expect(open.last == "Tools")
        #expect(!open.contains("—") && !folded.contains("—"))
    }
}
#endif
