// [rail-user-order] DEBUG: `-HQDebugMacShotsRailParity YES`. The user's order Bots, Tasks, Chats with one separator after
// Tasks, photographed open (`<name>-open2.png`) and folded (`<name>-folded2.png`); `<name>-railparity.txt` logs both
// sequences and each row's drag and menu. What was stored goes back at the end.

#if DEBUG && targetEnvironment(macCatalyst)
import UIKit

extension MacShots {
    @MainActor static func railParityTour(_ window: UIWindow, tabs: MainTabController, name: String, folder: URL) async {
        guard let split = tabs.split else { return }
        let bar = split.macSidebar
        let accountId = tabs.services.account?.id
        let defaults = UserDefaults.standard
        let orderKey = accountId.map(TabOrder.key(for:)) ?? TabOrder.key
        let separatorKey = accountId.map(SidebarLayout.key(for:)) ?? SidebarLayout.key
        let storedOrder = defaults.object(forKey: orderKey)
        let storedSeparators = defaults.object(forKey: separatorKey)
        let wasFolded = defaults.bool(forKey: MacSidebar.collapsedKey)
        let wasNamed = MacSidebar.railNamed
        var log = ""
        func shoot(_ label: String) async {
            try? await Task.sleep(for: .seconds(1.2))
            log += "\(label): \(bar.debugSequence)\n  \(bar.debugPlaceInteractions)\n"
            MacShots.shoot(window, to: folder.appending(path: "\(name)-\(label).png"))
        }
        MacSidebar.railNamed = false
        var entries: [SidebarEntry] = [.place(.main(.bots)), .place(.page("tasks")), .separator(0), .place(.main(.sessions))]
        let rest = SidebarLayout.entries(for: accountId).filter { entry in
            guard let place = entry.place else { return false }
            return ![TabChoice.main(.bots), .page("tasks"), .main(.sessions)].contains(place)
        }
        entries += rest
        SidebarLayout.setEntries(entries, for: accountId)
        if MacSidebar.isCollapsed { bar.toggleCollapsed() }
        bar.rebuild()
        await shoot("open2")
        bar.toggleCollapsed()
        bar.rebuild()
        await shoot("folded2")
        MacSidebar.railNamed = wasNamed
        if MacSidebar.isCollapsed != wasFolded { bar.toggleCollapsed() }
        defaults.set(wasFolded, forKey: MacSidebar.collapsedKey)
        if let storedOrder { defaults.set(storedOrder, forKey: orderKey) } else { defaults.removeObject(forKey: orderKey) }
        if let storedSeparators { defaults.set(storedSeparators, forKey: separatorKey) } else { defaults.removeObject(forKey: separatorKey) }
        try? log.write(to: folder.appending(path: "\(name)-railparity.txt"), atomically: true, encoding: .utf8)
        post(folder.appending(path: "\(name)-railparity.txt"))
        try? await Task.sleep(for: .seconds(1.5))
    }
}
#endif
