import Foundation
import Testing
@testable import HermesHQNative

@MainActor @Suite(.serialized) struct TeammateWaitsSyncTests {
    private func defaults() -> (UserDefaults, String) {
        let suite = "teammates.sync.test.\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite)!, suite)
    }

    private func row(_ id: String, _ state: BotDeliveryState = .failed) -> BotDeliveryRow {
        BotDeliveryRow(deliveryId: id, target: "ivy", targetHandle: "Ivy", state: state, since: 100, preview: "Demo")
    }

    @Test func accountKeysMapWithoutGlobalOrCredentialKeys() {
        let key = TeammateDismissals.prefix + "phone"
        let wire = TeammateDismissals.prefix + "{account}"
        #expect(SyncedSettingKeys.synced(key, accountId: "phone", library: false) == wire)
        #expect(SyncedSettingKeys.local(wire, accountId: "mac") == TeammateDismissals.prefix + "mac")
        #expect(SyncedSettingKeys.synced(key, accountId: "other", library: false) == nil)
        #expect(SyncedSettingKeys.synced(TeammateDismissals.prefix + "phone-other", accountId: "phone", library: false) == nil)
        #expect(SyncedSettingKeys.synced(key, accountId: "phone", library: true) == nil)
        #expect(SyncedSettingKeys.synced("hermes.teammate-waits.dismissed.v2", accountId: "phone", library: false) == nil)
        #expect(SyncedSettingKeys.synced(TeammateDismissals.prefix + "phone|secret", accountId: "phone", library: false) == nil)
    }

    @Test(arguments: [GatewaySyncMerge.firstContact, .replace, .rebase])
    func mergesPerDeliveryRegardlessOfWholeKeyStamp(_ mode: GatewaySyncMerge) {
        let (a, an) = defaults(), (b, bn) = defaults()
        defer { a.removePersistentDomain(forName: an); b.removePersistentDomain(forName: bn) }
        let left = TeammateWaitsStore(accountId: "phone", defaults: a)
        let right = TeammateWaitsStore(accountId: "mac", defaults: b)
        let sa = SettingsSync(library: false, accountId: "phone", defaults: a)
        let sb = SettingsSync(library: false, accountId: "mac", defaults: b)
        defer { sa.close(); sb.close() }
        sa.now = { 9000 }; sb.now = { 1000 }
        left.dismiss("a", now: 10)
        left.dismiss("same", state: .working, now: 10)
        right.dismiss("b", now: 20)
        right.dismiss("same", state: .waitingOnYou, now: 20)
        sa.checkNow(); sb.checkNow()
        sa.adoptSynced(sb.syncValue(), merge: mode, base: nil)
        sb.adoptSynced(sa.syncValue(), merge: mode, base: nil)
        #expect(left.dismissed == ["a", "b", "same"])
        #expect(right.dismissed == left.dismissed)
        #expect(left.isDismissed(row("same", .waitingOnYou)))
        #expect(!left.isDismissed(row("same", .working)))
        #expect(sa.syncValue() == sb.syncValue())
    }

    @Test func pullWithinDefaultsDebounceDoesNotLoseLocalDismissal() {
        let (a, an) = defaults(), (b, bn) = defaults()
        defer { a.removePersistentDomain(forName: an); b.removePersistentDomain(forName: bn) }
        let left = TeammateWaitsStore(accountId: "phone", defaults: a)
        let right = TeammateWaitsStore(accountId: "mac", defaults: b)
        let sa = SettingsSync(library: false, accountId: "phone", defaults: a)
        let sb = SettingsSync(library: false, accountId: "mac", defaults: b)
        defer { sa.close(); sb.close() }
        left.dismiss("local", now: 10)
        right.dismiss("remote", now: 20)
        sb.checkNow() // The receiver's 300 ms defaults scan has not happened yet.
        sa.adoptSynced(sb.syncValue(), merge: .replace, base: nil)
        #expect(left.dismissed == ["local", "remote"])
        sb.adoptSynced(sa.syncValue(), merge: .replace, base: nil)
        #expect(right.dismissed == left.dismissed)
    }

    @Test func appliedSettingsReloadExistingStoreAndNotifyActivityImmediately() {
        let (a, an) = defaults(), (b, bn) = defaults()
        defer { a.removePersistentDomain(forName: an); b.removePersistentDomain(forName: bn) }
        let source = TeammateWaitsStore(accountId: "mac", defaults: a)
        let receiver = TeammateWaitsStore(accountId: "phone", defaults: b)
        let other = TeammateWaitsStore(accountId: "other", defaults: b)
        let sa = SettingsSync(library: false, accountId: "mac", defaults: a)
        let sb = SettingsSync(library: false, accountId: "phone", defaults: b)
        defer { sa.close(); sb.close() }
        // Observe the same notice as an installed ChatActivityController. No polling/reopening is needed.
        final class Counter { var changes = 0 }
        let counter = Counter()
        let observer = NotificationCenter.default.addObserver(forName: TeammateWaitsStore.didChange, object: nil, queue: .main) { note in
            let changedStore = note.object as? TeammateWaitsStore
            MainActor.assumeIsolated {
                if changedStore === receiver { counter.changes += 1 }
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        source.dismissAll([row("failed"), row("cancelled"), row("active", .working)], now: 200)
        sa.checkNow()
        sb.adoptSynced(sa.syncValue(), merge: .replace, base: nil)
        #expect(receiver.visible([row("failed"), row("cancelled"), row("active", .working)], now: 200).isEmpty)
        #expect(counter.changes == 1)
        #expect(other.dismissed.isEmpty)
        #expect(receiver.visible([row("active", .waitingOnYou)], now: 200).count == 1)
        #expect(receiver.visible([row("failed", .working)], now: 200).count == 1)
        sb.adoptSynced(sa.syncValue(), merge: .replace, base: nil)
        #expect(counter.changes == 1, "An unchanged pull does not repeatedly invalidate open chats")
    }

    @Test func openChatShelfReactsToSyncedDismissalWithoutAnotherDeliveryPoll() async throws {
        let accountId = "teammates-ui-\(UUID().uuidString)"
        let key = TeammateDismissals.prefix + accountId
        let account = GatewayAccount(id: accountId, baseURL: URL(string: "https://example.com")!,
                                     kind: .password, username: "demo", label: "Demo")
        let now = Date().timeIntervalSince1970
        let client = FakeGatewayClient()
        client.onCall { method, _ in
            if method == "bot_delivery.list" {
                return ["deliveries": [["delivery_id": "demo-failed", "target": "ivy", "state": "failed", "since": .number(now)]]]
            }
            return .object([:])
        }
        let session = LiveChatSession(client: client, account: account, profile: "default", storedSessionId: "demo-chat",
                                      title: "Demo", head: nil, cache: makeTempCache(), resolveSessionId: nil, frameMode: .manual)
        session.menus.isBotChat = true
        session.connection = .ready
        let chat = ChatViewController(session: session)
        chat.loadViewIfNeeded()
        chat.activity.setAttached(true)
        let settings = SettingsSync(library: false, accountId: accountId)
        defer {
            chat.activity.setAttached(false)
            chat.activity.uninstall()
            settings.close()
            UserDefaults.standard.removeObject(forKey: key)
            UserDefaults.standard.removeObject(forKey: "hq.gatewaySync.stamps.settings|\(accountId)")
        }
        for _ in 0..<100 where chat.activity.teammateWaits.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(chat.activity.shelf.summary.entries.contains { $0.kind == .teammates })
        let polls = client.calls("bot_delivery.list").count
        let encoded = try #require(SyncedDefaultsValue.encode(["demo-failed": ["state": "failed", "at": now]]))
        let incoming: JSONValue = .object([TeammateDismissals.prefix + "{account}": ["at": .number(now * 1000), "v": encoded]])
        settings.adoptSynced(incoming, merge: .replace, base: nil)
        #expect(!chat.activity.shelf.summary.entries.contains { $0.kind == .teammates })
        #expect(chat.activity.teammateWaits.count == 1, "The receipt is still present; only its synced dismissal changed")
        #expect(client.calls("bot_delivery.list").count == polls)
    }

    @Test func concurrentDismissalsSurviveRealGatewaySyncRounds() async {
        let server = SyncFakeServer()
        let phone = GatewaySyncTests.Device("phone", server: server, accountId: "phone")
        let mac = GatewaySyncTests.Device("mac", server: server, accountId: "mac")
        defer { phone.sync.shutdown(); mac.sync.shutdown(); phone.settings.close(); mac.settings.close(); phone.library.close(); mac.library.close() }
        let left = TeammateWaitsStore(accountId: "phone", defaults: phone.defaults)
        let right = TeammateWaitsStore(accountId: "mac", defaults: mac.defaults)
        phone.start(); mac.start()
        await phone.round(); await mac.round()
        left.dismiss("a", now: 10); right.dismiss("b", now: 20)
        phone.settings.checkNow(); mac.settings.checkNow()
        await phone.round(); await mac.round(); await phone.round()
        #expect(left.dismissed == ["a", "b"])
        #expect(right.dismissed == left.dismissed)
        #expect(phone.settings.syncValue() == mac.settings.syncValue())
    }

    @Test func deterministicMergeAndTrimKeepNewest256() {
        var a: [String: TeammateDismissals.Record] = [:]
        var b: [String: TeammateDismissals.Record] = [:]
        for n in 0..<400 {
            if n < 200 { a["d\(n)"] = .init(state: "failed", at: Double(n)) }
            else { b["d\(n)"] = .init(state: "working", at: Double(n)) }
        }
        a["tie"] = .init(state: "failed", at: 1000)
        b["tie"] = .init(state: "waiting_on_you", at: 1000)
        let merged = TeammateDismissals.joined(a, b)
        #expect(merged == TeammateDismissals.joined(b, a))
        #expect(merged.count == 256)
        #expect(merged["d144"] == nil)
        #expect(merged["d145"] != nil)
        #expect(merged["tie"]?.state == "waiting_on_you")
        #expect(TeammateDismissals.joined(merged, a) == merged)
    }

    @Test func localSaveAndReloadAreBoundedAndRedismissalAdvancesState() {
        let (d, name) = defaults()
        defer { d.removePersistentDomain(forName: name) }
        let store = TeammateWaitsStore(accountId: "phone", defaults: d)
        for n in 0..<300 { store.dismiss("d\(n)", now: Double(n)) }
        #expect(store.dismissed.count == 256)
        #expect(!store.dismissed.contains("d43"))
        #expect(store.dismissed.contains("d44"))
        store.dismiss("d299", state: .waitingOnYou, now: 1) // skewed clock must not undo the newer dismissal
        let loaded = TeammateWaitsStore(accountId: "phone", defaults: d)
        #expect(loaded.dismissed.count == 256)
        #expect(loaded.isDismissed(row("d299", .waitingOnYou)))
        #expect(!loaded.isDismissed(row("d299", .failed)))
        #expect(TeammateDismissals.decode(d.object(forKey: TeammateDismissals.prefix + "phone"))["d299"]!.at > 299)
    }

    @Test func legacyMigrationOnlyClaimsDeliveriesSeenOnThisGateway() {
        let (d, name) = defaults()
        defer { d.removePersistentDomain(forName: name) }
        d.set(["a": ["state": "working", "at": 10.0]], forKey: "hermes.teammate-waits.dismissed.v2")
        d.set(["b": 20.0], forKey: "hermes.teammate-waits.dismissed")
        let phone = TeammateWaitsStore(accountId: "phone", defaults: d)
        let other = TeammateWaitsStore(accountId: "other", defaults: d)
        #expect(phone.dismissed.isEmpty)
        phone.migrateLegacy([row("a", .waitingOnYou)])
        other.migrateLegacy([row("b")])
        #expect(phone.dismissed == ["a"])
        #expect(other.dismissed == ["b"])
        #expect(!phone.isDismissed(row("a", .waitingOnYou)))
        #expect(phone.isDismissed(row("a", .working)))
        #expect(other.isDismissed(row("b")))
    }
}
