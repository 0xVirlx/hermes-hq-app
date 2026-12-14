import Testing
import UIKit
@testable import HermesHQNative

@MainActor @Suite(.serialized)
struct GatewayPaneTests {
    private func gateway(_ name: String, store: AccountStore) throws -> FakeGatewayClient {
        // Keep cached drafts and queued sends isolated across routes and repeated runs.
        let host = "\(UUID().uuidString.lowercased()).example.com"
        let saved = StoredAccount(url: "https://\(host)", username: "demo",
                                  cookies: [SavedCookie(name: "session", value: "fixture", domain: host, secure: true)],
                                  label: name, engine: .hermes)
        try store.save(saved)
        let account = try #require(saved.gatewayAccount)
        let client = FakeGatewayClient(account: account)
        let id = "\(host)-chat"
        client.onCall { method, _ in
            switch method {
            case "profiles.list":
                return ["profiles": [["name": "default", "display_name": .string(name), "is_default": true,
                                      "canonical_session": ["id": .string(id), "title": .string(RosterRules.botChatTitle)],
                                      "ui_meta": ["hermes-bots": ["title": .string(name), "pinned": .bool(name == "Otto")]]]]]
            case "session.resume", "session.activate":
                return ["session_id": .string(id), "stored_session_id": .string(id), "profile": "default",
                        "running": false, "messages": [], "info": ["profile": "default", "model": "demo"]]
            case "session.active_list", "session.list": return ["sessions": []]
            case "prompt.submit": return ["status": "streaming"]
            default: return [:]
            }
        }
        return client
    }

    @Test func paneIdentityIncludesAccountForBotsAndStoredChats() throws {
        let cache = makeTempCache()
        func pane(_ id: String, bot: Bool) -> ChatViewController {
            var account = FakeGatewayClient().account
            account.id = id
            let live = LiveChatSession(client: FakeGatewayClient(account: account), account: account, profile: "default",
                                       storedSessionId: "same-id", title: "Demo", head: nil, cache: cache, resolveSessionId: nil)
            live.menus.isBotChat = bot
            return ChatViewController(session: live)
        }
        for bot in [true, false] {
            let a = pane("a", bot: bot), b = pane("b", bot: bot), again = pane("a", bot: bot)
            #expect(!a.isSameChat(as: b))
            #expect(a.isSameChat(as: again))
            let key = try #require(a.paneMemoryKey)
            #expect(key != b.paneMemoryKey)
            #expect(key == again.paneMemoryKey)
        }
    }

    #if targetEnvironment(macCatalyst)
    @Test(arguments: ["sidebar", "list"])
    func switchDefaultBotAndSend(route: String) async throws {
        let vault = AccountVault(service: "hq.tests.pane.\(UUID())", signedOutKey: UUID().uuidString)
        defer { vault.removeAll() }
        let store = AccountStore(vault: vault)
        let a = try gateway("Otto", store: store)
        let b = try gateway("Ivy", store: store)
        _ = try store.select(a.account)
        let signIn = SignInService(store: store)
        signIn.debugClientFactory = { account in account.id == a.account.id ? a : b }
        let old = (AllGatewaysMode.isOn, MacSidebar.botsInSidebar, MacSidebar.pinnedOnly)
        defer { (AllGatewaysMode.isOn, MacSidebar.botsInSidebar, MacSidebar.pinnedOnly) = old }
        AllGatewaysMode.isOn = true
        MacSidebar.botsInSidebar = route == "sidebar"
        MacSidebar.pinnedOnly = false
        let model = AppModel(signIn: signIn)
        model.activate(a.account)
        defer { model.gatewayPool.tearDownAll() }
        let rig = try PaneRouterTests.rig(services: model)
        defer { rig.close() }
        rig.tabs.select(.bots)
        let list = rig.tabs.botsViewController
        list.loadViewIfNeeded()
        var keys = [String]()
        for (step, target) in [a, b, a].enumerated() {
            let account = target.account
            let key = ScopedBotKey(accountId: account.id, profile: "default").wireKey
            try #require(await waitUntil { model.unifiedRoster().botsByWireKey[key] != nil })
            if route == "sidebar" {
                let sidebar = rig.split.macSidebar
                sidebar.botsChanged()
                try #require(await waitUntil { sidebar.row(forBot: key) != nil })
                let row = try #require(sidebar.row(forBot: key) as? UIControl)
                row.sendActions(for: .touchUpInside)
            } else {
                rig.split.setListHidden(false, animated: false)
                list.reload(animated: false)
                let collection = try #require(list.collectionView)
                let item = try #require(model.unifiedRoster().botsByWireKey[key])
                let row = try #require(await findRow(collection, title: item.gatewayTitle))
                list.collectionView(collection, didSelectItemAt: row)
            }
            try #require(await waitUntil { model.account?.id == account.id })
            let switched = await waitUntil {
                guard let live = rig.tabs.chatOnShow?.session as? LiveChatSession else { return false }
                return live.account.id == account.id && live.openSettled
            }
            #expect(switched)
            let pane = try #require(rig.tabs.chatOnShow)
            let live = try #require(pane.session as? LiveChatSession)
            #expect(live.account.id == account.id)
            let stored = "\(try #require(account.baseURL.host))-chat"
            #expect(live.storedSessionId == stored)
            keys.append(try #require(pane.paneMemoryKey))
            guard step > 0 else { continue }
            let text = "dummy-\(route)-\(step)"
            pane.composer.text = text
            pane.debugSendComposer()
            func recipients() -> [String] {
                [a, b].flatMap { client in
                    client.calls("prompt.submit").filter { $0.params["text"]?.string == text }.map { _ in client.account.label }
                }
            }
            _ = await waitUntil { !recipients().isEmpty }
            print("\(text) prompt.submit recipients \(recipients())")
            #expect(recipients() == [account.label])
            for client in [a, b] where recipients().contains(client.account.label) {
                let call = try #require(client.calls("prompt.submit").last)
                let runtime = try #require(call.params["session_id"]?.string)
                #expect(runtime == stored)
                client.emit(GatewayEvent(type: "message.complete", sessionId: runtime, seq: step,
                                         payload: ["text": "Done", "status": "complete"]))
            }
            #expect(await waitUntil { !live.isRunning })
        }
        #expect(a.calls("prompt.submit").map { $0.params["text"]?.string } == ["dummy-\(route)-2"])
        #expect(b.calls("prompt.submit").map { $0.params["text"]?.string } == ["dummy-\(route)-1"])
        #expect(keys[0] != keys[1])
        #expect(keys[0] == keys[2])
    }

    private func findRow(_ collection: UICollectionView, title: String) async -> IndexPath? {
        var result: IndexPath?
        _ = await waitUntil {
            collection.layoutIfNeeded()
            result = collection.visibleCells.first {
                ["bot-row-\(title)-default", "bot-tile-\(title)-default"].contains($0.accessibilityIdentifier ?? "")
            }.flatMap { collection.indexPath(for: $0) }
            return result != nil
        }
        return result
    }
    #endif
}
