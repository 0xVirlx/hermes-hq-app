// [all-gateways] The app's side of the gateway sections (spec 3x-all-gateways §3): every Hermes gateway in the shared
// order with its header's facts, a client per gateway (looked up by account id every time, never by which one is in
// use), the page's folds and filter, and one change callback for the pool, a focus hop, the mode and the order.
// `GatewayPageAdapter` lets a page be built for a gateway other than the one in use.

import UIKit

@MainActor final class GatewaySectionsSource {
    /// The page's name for its own folds and filter (`GatewayPageState`): "bots", "tasks", "tiles", …
    let page: String
    let kind: GatewayPageSelector.Kind
    private weak var model: AppModel?
    /// Called after `sections` changed (and only then).
    var onChange: (() -> Void)?
    private(set) var sections: [GatewaySection] = []
    private var poolWatch: UUID?
    private var gatewaysWatch: UUID?
    private var notes: [NSObjectProtocol] = []

    init(model: AppModel, page: String, kind: GatewayPageSelector.Kind = .sections) {
        self.model = model
        self.page = page
        self.kind = kind
        poolWatch = model.gatewayPool.observe { [weak self] in self?.reload() }
        gatewaysWatch = model.gateways.observe { [weak self] in self?.reload() }
        let names: [Notification.Name] = [.hqGatewayDidFocus, .hqGatewayDidSwitch, AllGatewaysMode.didChange,
                                          GatewayGroupPrefs.didChange, GatewayPageState.didChange]
        notes = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reload() }
            }
        }
        sections = build()
    }

    isolated deinit {
        if let poolWatch { model?.gatewayPool.stopObserving(poolWatch) }
        if let gatewaysWatch { model?.gateways.stopObserving(gatewaysWatch) }
        notes.forEach(NotificationCenter.default.removeObserver)
    }

    var state: GatewayPageState { GatewayPageState(page: page) }

    /// Whether the page lists gateways at all: All Gateways in effect (rule 2).
    var isActive: Bool { model?.isAllGatewaysActive ?? false }

    /// Every Hermes gateway in the shared order (the selector's items; Move Up / Move Down's frame).
    var orderedIds: [String] {
        guard let model else { return [] }
        return GatewaySections.order(AllGatewaysMode.eligibleAccounts(model.signIn.store.accounts).map(\.id),
                                     saved: GatewayGroupPrefs.order)
    }

    func reload() {
        let next = build()
        guard next != sections else { return }
        sections = next
        onChange?()
    }

    private func build() -> [GatewaySection] {
        guard let model, model.isAllGatewaysActive else { return [] }
        let metas = model.unifiedRoster().gateways.map(\.meta)
        return GatewaySections.build(metas, savedOrder: GatewayGroupPrefs.order, collapsed: state.collapsed,
                                     filter: state.filter)
    }

    // MARK: Clients, by account id

    /// The gateway's client: the app's own for the one in use, the pool's for the others, or a fresh pooled one.
    func client(for accountId: String) -> (any GatewayClient)? {
        guard let model else { return nil }
        if accountId == model.account?.id { return model.client }
        if let live = model.gatewayPool.context(for: accountId)?.client, !live.isShutDown { return live }
        guard let account = model.signIn.store.accounts.first(where: { $0.id == accountId }),
              model.settingsHub.switcher.hasUsableSession(account) else { return nil }
        return model.signIn.pooledClient(for: account)
    }

    /// A page's services for `accountId` (the page is built for that gateway, whichever one is in use).
    func pageServices(for accountId: String) -> GatewayPageAdapter? {
        guard let model, model.signIn.store.accounts.contains(where: { $0.id == accountId }) else { return nil }
        return GatewayPageAdapter(model: model, accountId: accountId)
    }

    // MARK: What the headers do

    func toggle(_ accountId: String) {
        Haptics.play(.selection)
        state.toggleCollapsed(accountId)
    }

    func move(_ accountId: String, by delta: Int) {
        Haptics.play(.selection)
        GatewayGroupPrefs.move(accountId, by: delta, among: orderedIds)
    }

    /// The Mac's drag: `accountId`'s header dropped on `target`'s place.
    func move(_ accountId: String, to target: String) {
        guard accountId != target else { return }
        Haptics.play(.selection)
        GatewayGroupPrefs.move(accountId, to: target, among: orderedIds)
    }

    /// The header's menu (Sign In / Wake / Reconnect, Focus Only, Move Up / Down, Manage Gateways…).
    func menu(for section: GatewaySection, from presenter: UIViewController?) -> UIMenu? {
        model?.gatewayHeaderMenu(for: section.meta, orderedIds: orderedIds, from: presenter)
    }

    /// The row under a gateway with nothing to list (D9).
    func perform(_ action: GatewaySectionAction, for accountId: String, from presenter: UIViewController?) {
        guard let model else { return }
        switch action {
        case .signIn:
            if let account = model.signIn.store.accounts.first(where: { $0.id == accountId }) {
                AddGatewayFlow.present(from: presenter, services: model, prefill: account)
            }
        case .wake:
            model.gatewayPool.wakeAndConnect(accountId: accountId)
        case .reconnect:
            if accountId == model.account?.id {
                model.client?.reconnectNow()
                model.refreshBots()
            } else {
                model.gatewayPool.wakeAndConnect(accountId: accountId)
            }
        case .connecting:
            break
        }
    }

    /// The accessibility actions a header offers (Move Up / Move Down, the D9 row's action).
    func accessibilityActions(for section: GatewaySection, from presenter: UIViewController?) -> [UIAccessibilityCustomAction] {
        var actions: [UIAccessibilityCustomAction] = []
        if section.canMoveUp {
            actions.append(UIAccessibilityCustomAction(name: "Move Up") { [weak self] _ in self?.move(section.id, by: -1); return true })
        }
        if section.canMoveDown {
            actions.append(UIAccessibilityCustomAction(name: "Move Down") { [weak self] _ in self?.move(section.id, by: 1); return true })
        }
        if let action = section.action, action.isActionable {
            actions.append(UIAccessibilityCustomAction(name: action.title) { [weak self, weak presenter] _ in
                self?.perform(action, for: section.id, from: presenter); return true
            })
        }
        return actions
    }
}

/// [all-gateways] A page's services for one gateway (`GatewaySectionsSource.pageServices(for:)`): its account, its
/// client and bots looked up by account id each time, so a page keeps showing its gateway while another one is in use.
/// Chats open through the app while this gateway is the one in use; on another gateway they say so (the app makes chats
/// on the gateway in use only; spec 3x-all-gateways §6, phase 2).
@MainActor final class GatewayPageAdapter: PagesServices {
    private weak var model: AppModel?
    let accountId: String
    var onSignOutPages: (() -> Void)?

    init(model: AppModel, accountId: String) {
        self.model = model
        self.accountId = accountId
    }

    var isInUse: Bool { model?.account?.id == accountId }

    var account: GatewayAccount? {
        model?.signIn.store.accounts.first { $0.id == accountId }
    }

    var gateway: (any GatewayClient)? {
        guard let model else { return nil }
        if isInUse { return model.client }
        if let live = model.gatewayPool.context(for: accountId)?.client, !live.isShutDown { return live }
        return nil
    }

    var bots: [Bot] {
        guard let model else { return [] }
        return isInUse ? model.bots : model.gatewayPool.context(for: accountId)?.bots ?? []
    }

    var readOnlyGateway: Bool { model?.readOnlyGateway ?? false }

    func chat(for session: SessionSummary) -> ChatSessionModel {
        guard let model, isInUse else {
            return UnavailableChat(title: session.title, profile: session.profile, head: nil)
        }
        return model.chat(for: session)
    }

    func newChat(for bot: Bot, folder: String?) -> ChatSessionModel {
        guard let model, isInUse else { return UnavailableChat(title: "New Chat", profile: bot.id, head: bot.head) }
        return model.newChat(for: bot, folder: folder)
    }

    func tileChat(for bot: Bot) -> ChatSessionModel {
        guard let model, isInUse else { return UnavailableChat(title: "New Chat", profile: bot.id, head: bot.head) }
        return model.tileChat(for: bot)
    }

    func botModelName(_ profile: String) -> String? {
        isInUse ? model?.botModelName(profile) : nil
    }
}
