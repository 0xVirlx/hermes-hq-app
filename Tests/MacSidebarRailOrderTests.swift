#if DEBUG && targetEnvironment(macCatalyst)
import Testing
import UIKit
@testable import HermesHQNative

/// The folded rail shows the same places and the user's separators, in the same order, as the open sidebar: no forced
/// Chats/Bots pair and no line of its own (PR #1221: every separator is the user's).
@MainActor
struct MacSidebarRailOrderTests {
    /// `debugDivider` as tokens, the open-only heading and Sessions' disclosure rows left out.
    private func order(_ sidebar: MacSidebar) -> [String] {
        sidebar.debugDivider.split(separator: " ").map(String.init).filter { $0 != "Tools▾" }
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
    }
}
#endif
