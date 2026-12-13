// Offline, pointer-free replay of the production Tasks router. This selects data and actions, never a layout variant.
#if DEBUG && targetEnvironment(macCatalyst)
import UIKit

@MainActor enum MacTasksPanelDemo {
    static var enabled: Bool { UserDefaults.standard.bool(forKey: "HQDemoTasksPanel") }
    static let client = MacTasksPanelDemoClient()
    static func start(_ window: UIWindow) {
        guard enabled else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            let width = UserDefaults.standard.integer(forKey: "TasksPanelWidth")
            window.windowScene?.requestGeometryUpdate(.Mac(systemFrame: CGRect(x: 60, y: 50, width: CGFloat(width > 0 ? width : 1512), height: 950))) { error in
                print("TASKS_PANEL_ERROR \(error.localizedDescription)")
            }
            try? await Task.sleep(for: .seconds(0.5))
            guard let page = TasksHub.showPage(), let split = MainTabController.current?.split else { print("TASKS_PANEL_ERROR no page"); return }
            page.loadViewIfNeeded()
            await page.store.refresh(force: true)
            page.show(.today)
            if UserDefaults.standard.bool(forKey: "TasksPanelWork") { page.show(.list("demo-work")) }
            if UserDefaults.standard.bool(forKey: "TasksPanelStress") { page.debugSetPanelOverview(query: "Review", offset: 450) }
            @MainActor func settle() async {
                split.view.setNeedsLayout(); split.view.layoutIfNeeded()
                try? await Task.sleep(for: .seconds(1))
            }
            await settle()
            let before = page.debugPanelState
            let state = UserDefaults.standard.integer(forKey: "TasksPanelState")
            if [2, 4, 5, 6, 7, 8, 9].contains(state) { page.openTask("demo-launch") }
            if state == 3 { split.macWorkspaceBar.debugActivateTasksBot("default") }
            await settle()
            let opened = page.debugPanelState
            let detail = split.detail.viewControllers.first
            let panel: [String: Any] = ["controller": detail.map { String(describing: type(of: $0)) } ?? "none",
                "close": detail?.navigationItem.leftBarButtonItem?.accessibilityIdentifier ?? "", "width": split.detail.view.bounds.width]
            var taskClosed: [String: Any] = [:]
            var botOpened: [String: Any] = [:]
            if state == 4 {
                detail?.navigationItem.leftBarButtonItem?.primaryAction?.performWithSender(nil, target: nil)
                await settle()
                taskClosed = page.debugPanelState
                split.macWorkspaceBar.debugActivateTasksBot("default")
                await settle()
                botOpened = page.debugPanelState
                split.view.endEditing(true)
                (UIApplication.shared.delegate as? AppDelegate)?.hqEscape(nil)
            }
            if state == 7 { page.openTask("demo-agenda") }
            if state == 8 { page.show(.list("demo-home")) }
            if state == 9 { page.show(.list("demo-work")) }
            await settle()
            let receipt: [String: Any] = ["state": state, "overview": before, "opened": opened,
                "panel": panel, "taskClosed": taskClosed, "botOpened": botOpened,
                "final": page.debugPanelState, "detailEmpty": split.detailIsEmpty,
                "escapeCloses": KeyCommands.closesTasksPanel(split.tabs), "appSidebarCollapsed": MacSidebar.isCollapsed,
                "windowWidth": window.bounds.width, "windowHeight": window.bounds.height]
            if let data = try? JSONSerialization.data(withJSONObject: receipt, options: [.sortedKeys]), let text = String(data: data, encoding: .utf8) {
                FileHandle.standardOutput.write(Data(("TASKS_PANEL_READY " + text + "\n").utf8))
            }
        }
    }
}

/// In-process data only: no restored account, HTTP transport, socket or keychain.
nonisolated final class MacTasksPanelDemoClient: GatewayClient, Sendable {
    let account = GatewayAccount(id: "tasks-panel-demo", baseURL: URL(string: "https://example.com")!, kind: .password, username: "demo", label: "Demo")
    private let list: Data
    init() {
        let today = TodoViews.dayKey(Date(), calendar: Calendar.current)
        var rows: [[String: Any]] = [
            ["id": "demo-launch", "title": "Review the launch checklist", "who": "together", "bot": "default", "status": "needs_you",
             "status_note": "The draft is ready for your review.", "section": "demo-work", "due": today,
             "notes": "Check the release notes and choose the final wording before sharing the demo.",
             "steps": [["id": "demo-step-1", "title": "Review the release notes", "done": false], ["id": "demo-step-2", "title": "Choose the final wording", "done": false]]],
            ["id": "demo-slides", "title": "Prepare the project slides", "who": "together", "bot": "wren", "status": "working", "status_note": "Putting the first draft together.", "section": "demo-work", "due": today],
            ["id": "demo-agenda", "title": "Write the team agenda", "who": "me", "status": "open", "section": "demo-work", "due": today],
            ["id": "demo-notes", "title": "Organize the workshop notes", "who": "me", "status": "open", "section": "demo-work"],
            ["id": "demo-supplies", "title": "Order workshop supplies", "who": "me", "status": "open", "section": "demo-home", "due": today],
            ["id": "demo-train", "title": "Compare train options", "who": "bot", "bot": "wren", "status": "working"],
            ["id": "demo-inbox", "title": "Read the new proposal", "who": "me", "status": "open"]
        ].enumerated().map { index, row in
            var row = row; row["rev"] = 1; row["position"] = index + 1; row["chat"] = NSNull(); return row
        }
        if UserDefaults.standard.bool(forKey: "TasksPanelStress") {
            for i in 1...48 { rows.append(["id": "demo-extra-\(i)", "title": "Review the demo checklist item \(i)", "who": "me", "status": "open", "section": "demo-work", "due": today, "rev": 1, "position": 10 + i, "chat": NSNull()]) }
        }
        if UserDefaults.standard.bool(forKey: "TasksPanelStress") {
            rows = rows.map { row in var row = row; row["priority"] = 1; row["tags"] = ["Demo"]; return row }
        }
        list = try! JSONSerialization.data(withJSONObject: ["rev": 1, "tasks": rows, "unchanged": false,
            "settings": ["enabled": true, "ideas": true], "fields": true, "lists": true, "ideas": 0, "goals": [],
            "sections": [["id": "demo-work", "name": "Work", "icon": "briefcase", "color": "blue", "today": true],
                         ["id": "demo-home", "name": "Home", "icon": "house", "color": "green", "today": true],
                         ["id": "demo-weekend", "name": "Weekend", "icon": "sun.max", "color": "orange"]]])
    }
    func rest(_ method: String, _ path: String, query: [URLQueryItem], body: Data?) async throws -> Data {
        if path == TasksAPI.base { return list }
        if path == TasksAPI.base + "/ideas" { return Data(#"{"on":true,"bot":"default","ideas":[]}"#.utf8) }
        if path.hasSuffix("/status") { return Data(#"{"tasks":true}"#.utf8) }
        return Data("{}".utf8)
    }
    func call(_ method: String, _ params: JSONValue, timeout: Duration) async throws -> JSONValue { .object([:]) }
    func events() -> AsyncStream<GatewayEvent> { AsyncStream { $0.finish() } }
    func connectionStates() -> AsyncStream<ConnectionState> { AsyncStream { $0.yield(.ready); $0.finish() } }
    var latestReady: JSONValue? { nil }
    func appDidBecomeActive() {}
    func appDidEnterBackground() {}
    func shutdown() {}
}
#endif
