#if DEBUG
import Foundation

/// DEBUG `-WatchDemoScreen gateways` / `gatewaySwitched` / `allGateways` / `settings`: three made-up gateways the iPhone
/// "saved", each with its own bots. Demo and Studio can be used; Lab is reached through SSH on the iPhone, so it is grey
/// in the list and left out of All Gateways Together.
enum WatchDemoGateways {
    static let handoff = WatchHandoff(current: "demo", accounts: [
        WatchAccount(id: "demo", label: "Demo", url: "https://demo.example.com", bearer: "demo-token",
                     bots: [WatchRosterBot(profile: "atlas", name: "Atlas", session: "demo-atlas", unread: true),
                            WatchRosterBot(profile: "nova", name: "Nova", session: "demo-nova", unread: true),
                            WatchRosterBot(profile: "scout", name: "Scout", session: "demo-scout")], rosterKnown: true),
        WatchAccount(id: "studio", label: "Studio", url: "https://studio.tail1234.ts.net", bearer: "demo-token",
                     bots: [WatchRosterBot(profile: "juno", name: "Juno", session: "studio-juno", unread: true),
                            WatchRosterBot(profile: "wren", name: "Wren", session: "studio-wren"),
                            WatchRosterBot(profile: "ivy", name: "Ivy", session: "studio-ivy")], rosterKnown: true),
        WatchAccount(id: "lab", label: "Lab", url: "http://127.0.0.1:19119", bearer: "demo-token", overSSH: true,
                     bots: [], rosterKnown: false)
    ])

    @MainActor static func source(for account: WatchAccount) -> any WatchConversationSource {
        guard account.id != "demo" else { return DemoWatchConversationSource() }
        return DemoWatchConversationSource(gateway: account.label, bots: account.bots.enumerated().map { index, bot in
            WatchBot(id: bot.profile, name: bot.name, unread: index == 0 ? 1 : 0, activity: account.bots.count - index)
        })
    }

    /// The bundled portraits of the demo bots on the first gateway; the others show their initial.
    static func face(_ account: WatchAccount, _ bot: WatchRosterBot) -> WatchAvatar? {
        switch bot.profile {
        case "atlas": .asset("AvatarAtlas")
        case "nova": .asset("AvatarNova")
        case "scout": .asset("AvatarScout")
        default: nil
        }
    }

    @MainActor static func store(screen: WatchDemoScreen, defaults: UserDefaults) -> WatchStore {
        let store = WatchStore(source: DemoWatchConversationSource(), appState: .bots, defaults: defaults, handoff: handoff,
                               live: { source(for: $0) }, faces: face)
        if screen == .gatewaySwitched { store.selectGateway("studio") }
        if screen == .allGateways { store.setAllGateways(true) }
        return store
    }
}
#endif
