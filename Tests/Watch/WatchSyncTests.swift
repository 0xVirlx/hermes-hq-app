// [watch] What the iPhone hands the Apple Watch (WatchSync.handoff): only Hermes gateways, only what a request needs,
// never a Nous refresh token, the current gateway's bots alone. Made-up gateways and secrets only.

import Foundation
import Testing
@testable import HermesHQNative

@Suite("Watch handoff from the iPhone")
struct WatchSyncTests {
    private let cookie = SavedCookie(name: "hermes_session_at", value: "cookie-1", domain: "hermes.example.com", path: "/",
                                     expires: 1_900_000_000, secure: true)

    private func bot(_ id: String, _ name: String, session: String?, hidden: Bool = false, unread: Bool = false) -> Bot {
        Bot(id: id, name: name, role: nil, preview: nil, lastActive: nil, isWorking: false, unread: unread, pinned: false,
            pinOrder: nil, sectionName: nil, hidden: hidden, canonicalSessionId: session, head: nil)
    }

    @Test func everyHermesGatewayGoesWithOnlyWhatARequestNeeds() throws {
        let password = StoredAccount(url: "https://hermes.example.com", username: "me", cookies: [cookie], label: "Studio",
                                     access: CloudflareAccess(clientId: "id.access", clientSecret: "secret-1"))
        let nous = StoredAccount(url: "https://nous.example.com", username: "nous:user-1",
                                 cookies: [cookie],
                                 nous: NousTokens(accessToken: "access-1", refreshToken: "refresh-1", expiresAt: 1_900_000_000,
                                                  userId: "user-1", obtainedAt: nil))
        let openclaw = StoredAccount(url: "https://claw.example.com", username: "openclaw", engine: .openclaw)
        let saved = SavedAccounts(current: password.key, accounts: [password, nous, openclaw])
        let roster = WatchSyncRoster(account: password.key, bots: [
            bot("otto", "Otto", session: "20260101_090000_aa0001", unread: true),
            bot("wren", "Wren", session: nil, hidden: true),
            bot("ivy", "Ivy", session: "20260101_090000_aa0003")
        ])

        let handoff = WatchSync.handoff(saved: saved, roster: roster)
        #expect(handoff.accounts.count == 2)                       // OpenClaw speaks another protocol
        #expect(handoff.current == password.key)
        let first = try #require(handoff.active)
        #expect(first.label == "Studio")
        #expect(first.url == "https://hermes.example.com")
        #expect(first.cookies == [WatchCookie(name: "hermes_session_at", value: "cookie-1", domain: "hermes.example.com",
                                              path: "/", expires: 1_900_000_000, secure: true)])
        #expect(first.bearer == nil)
        #expect(first.access?.clientId == "id.access")
        #expect(first.bots.map(\.profile) == ["otto", "ivy"])       // hidden bots stay off the watch
        #expect(first.bots.first?.unread == true)
        #expect(first.bots.first?.session == "20260101_090000_aa0001")

        let second = handoff.accounts[1]
        #expect(second.bearer == "access-1")
        #expect(second.bearerExpiresAt == 1_900_000_000)
        #expect(second.cookies.isEmpty)                             // a Nous account's requests carry only its token
        #expect(second.bots.isEmpty)                                // bots only for the current gateway
        let encoded = String(decoding: try handoff.encoded(), as: UTF8.self)
        #expect(!encoded.contains("refresh-1"))                     // the single-use refresh token never leaves
    }

    @Test func anSSHGatewayIsMarkedAndNothingSavedSendsAnEmptyHandoff() {
        let tunnel = SSHTunnel(host: "ssh.example.com", port: 22, user: "me", remotePort: 9119, localPort: 19119,
                               privateKey: Data(repeating: 1, count: 32), hostKey: "ssh-ed25519 AAAAexample")
        let ssh = StoredAccount(url: "http://127.0.0.1:19119", username: "me", cookies: [cookie], ssh: tunnel)
        let handoff = WatchSync.handoff(saved: SavedAccounts(current: ssh.key, accounts: [ssh]), roster: nil)
        #expect(handoff.accounts.first?.overSSH == true)
        #expect(handoff.routes == [.sshOnPhone])
        #expect(!String(decoding: (try? handoff.encoded()) ?? Data(), as: UTF8.self).contains("AQEB"))   // no key bytes
        #expect(WatchSync.handoff(saved: nil, roster: nil).accounts.isEmpty)
        #expect(WatchSync.handoff(saved: SavedAccounts(), roster: nil).current == nil)
    }

    @Test func theDictationSettingIsPickedAsTheIPhonePicksItsWords() throws {
        // Words from this device only with Live Words on and Words From this device; otherwise Hermes transcribes.
        #expect(WatchDictationSource.phone(liveWordsOn: true, wordsFromDevice: true) == .device)
        #expect(WatchDictationSource.phone(liveWordsOn: true, wordsFromDevice: false) == .hermes)
        #expect(WatchDictationSource.phone(liveWordsOn: false, wordsFromDevice: true) == .hermes)
        #expect(WatchDictationSource.phone(liveWordsOn: false, wordsFromDevice: false) == .hermes)
        let handoff = WatchSync.handoff(saved: SavedAccounts(), roster: nil, dictation: .hermes)
        #expect(handoff.dictation == .hermes)
        #expect(String(decoding: try handoff.encoded(), as: UTF8.self).contains("\"dictation\":\"hermes\""))
        #expect(WatchHandoff.decode(try handoff.encoded())?.dictation == .hermes)
    }

    @Test func theStarredModelsGoWithTheCurrentGatewayAndTheirLevels() throws {
        let password = StoredAccount(url: "https://hermes.example.com", username: "me", cookies: [cookie])
        let other = StoredAccount(url: "https://other.example.com", username: "me", cookies: [cookie])
        let saved = SavedAccounts(current: password.key, accounts: [password, other])
        let roster = WatchSyncRoster(account: password.key, bots: [bot("otto", "Otto", session: "20260101_090000_aa0001")])
        let models = [
            WatchSync.watchChoice(ModelChoice(id: "claude-opus-5-5", name: "Opus 5.5", provider: "anthropic", providerName: "Anthropic"),
                                  caps: nil),
            WatchSync.watchChoice(ModelChoice(id: "gpt-5.4", name: "GPT 5.4", provider: "openai"),
                                  caps: ModelCapabilities(reasoning: true, canDisableReasoning: false,
                                                          reasoningEfforts: ["low", " medium ", "high"])),
            WatchSync.watchChoice(ModelChoice(id: "flash-1", name: "Flash", provider: "openrouter"),
                                  caps: ModelCapabilities(reasoning: false, canDisableReasoning: nil))
        ]
        #expect(models[0].efforts == nil)                     // no catalog: the whole scale, as the chat's menu assumes
        #expect(models[0].canTurnOff)
        #expect(models[1].efforts == ["low", "medium", "high"])
        #expect(!models[1].canTurnOff)
        #expect(models[2].efforts == [])                      // doesn't think
        let handoff = WatchSync.handoff(saved: saved, roster: roster, models: models)
        #expect(handoff.active?.models == models)
        #expect(handoff.accounts[1].models == nil)            // only the current gateway's stars
        let decoded = try #require(WatchHandoff.decode(try handoff.encoded()))
        #expect(decoded.active?.models?.map(\.key) == ["anthropic::claude-opus-5-5", "openai::gpt-5.4", "openrouter::flash-1"])
        #expect(WatchSync.handoff(saved: saved, roster: roster).active?.models == nil)
    }

    @Test func aRefusalIsSaidOnTheWatchInPlainWords() {
        #expect(WatchSync.words(.refused("Your gateway said: unknown reasoning value: x")) == "Your gateway said: unknown reasoning value: x")
        #expect(WatchSync.words(.noChat) == "Open this bot in Hermes HQ on your iPhone once, then try again.")
        #expect(WatchSync.words(.signedOut) == "Not changed. Open Hermes HQ on your iPhone and try again.")
        #expect(ShareChatSettings(info: ["model": "gpt-5.4", "provider": "openai", "reasoning_effort": "none"])
                == ShareChatSettings(model: "gpt-5.4", provider: "openai", reasoning: "none"))
    }

    @Test func theHandoffReadsBackOnTheWatchSide() throws {
        let saved = SavedAccounts(current: nil, accounts: [StoredAccount(url: "https://hermes.example.com", username: "me", cookies: [cookie])])
        let handoff = WatchSync.handoff(saved: saved, roster: nil)
        #expect(WatchHandoff.decode(try handoff.encoded()) == handoff)
    }
}
