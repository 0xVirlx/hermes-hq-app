// [watch] The iPhone's side of the Apple Watch app (#1149): it hands the watch every saved Hermes gateway (address,
// name, session cookies or a Nous access token, a Cloudflare Access pair, whether it needs this iPhone's SSH tunnel),
// which one is current and the current gateway's bots with their Bot Chats, through WatchConnectivity's application
// context; each bot's face follows as a small PNG file when it changes. Sent again when the saved gateways change (a
// sign-in, a switch, a renewed cookie or token: `AccountVault.didChange`) and when the Bots list does. Only while a
// paired watch has the app. The Nous refresh token never leaves the phone: it is single-use, so the watch gets only the
// access token and the phone sends a new one after it renews. Nothing secret is logged.
//
// The handoff also carries the iPhone's dictation setting (`WatchDictationSource.phone`, from Settings › Voice: Live
// Words and Words From), sent again when it changes.
//
// It also sends a message for the watch (`WatchRelayMessage`): a watch app can't open the gateway's WebSocket (TN3135)
// and the gateway takes prompts no other way, so the phone sends it as the Ask Bot shortcut does.

import Foundation
import WatchConnectivity

@MainActor final class WatchSync: NSObject {
    static let shared = WatchSync()

    private var roster: WatchSyncRoster?
    private var lastSent: Data?
    /// Face keys already handed to the watch, by profile.
    private var sentFaces: [String: String] = [:]
    private var pending: Task<Void, Never>?
    private var observer: NSObjectProtocol?
    private var defaultsObserver: NSObjectProtocol?
    private var lastDictation: WatchDictationSource?
    private var started = false

    func start() {
        guard !started, WCSession.isSupported() else { return }
        started = true
        WCSession.default.delegate = self
        WCSession.default.activate()
        // No queue: the vault posts inside its lock, so the observer only hands the work to the main actor and returns.
        observer = NotificationCenter.default.addObserver(forName: AccountVault.didChange, object: nil, queue: nil) { _ in
            Task { @MainActor in WatchSync.shared.schedule() }
        }
        // Settings › Voice writes Live Words and Words From to the defaults; only a change of the result is sent.
        lastDictation = Self.dictation
        defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { _ in
            Task { @MainActor in WatchSync.shared.dictationMaybeChanged() }
        }
    }

    /// The iPhone's dictation setting as the watch uses it.
    static var dictation: WatchDictationSource {
        WatchDictationSource.phone(liveWordsOn: LiveWords.isOn, wordsFromDevice: LiveWords.source == .device)
    }

    private func dictationMaybeChanged() {
        let now = Self.dictation
        guard now != lastDictation else { return }
        lastDictation = now
        schedule()
    }

    /// The Bots list changed for the current gateway (`StoredAccount.key`).
    func rosterChanged(bots: [Bot], account: String) {
        roster = WatchSyncRoster(account: account, bots: bots)
        schedule()
    }

    /// Signed out or switched: the old gateway's bots stop being sent.
    func rosterCleared() {
        roster = nil
        schedule()
    }

    /// Changes come in bursts (a renewal writes the Keychain, then the roster follows): sent once it is quiet.
    func schedule() {
        guard started else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.send()
        }
    }

    private var watchReady: Bool {
        let session = WCSession.default
        return session.activationState == .activated && session.isPaired && session.isWatchAppInstalled
    }

    private func send() {
        guard watchReady else { return }
        let handoff = Self.handoff(saved: try? AccountVault.app.load(), roster: roster, dictation: Self.dictation)
        guard let data = try? handoff.encoded() else { return }
        if data != lastSent {
            do {
                try WCSession.default.updateApplicationContext([WatchHandoff.contextKey: data])
                lastSent = data
                AppLog.note("watch", "handed \(handoff.accounts.count) gateway(s) to the watch")
            } catch {
                AppLog.note("watch", "handoff not sent (\((error as NSError).code))")
            }
        }
        sendFaces()
    }

    /// The current gateway's faces the watch doesn't have yet, drawn off the main thread.
    private func sendFaces() {
        guard let roster else { return }
        let due = roster.bots.filter { !$0.hidden && sentFaces[$0.id] != faceKey($0) }
        guard !due.isEmpty else { return }
        for bot in due { sentFaces[bot.id] = faceKey(bot) }
        let photos = Dictionary(uniqueKeysWithValues: due.compactMap { bot in ShareRosterWriter.photo(for: bot).map { (bot.id, $0.url) } })
        Task.detached(priority: .utility) {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("WatchFaces", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for bot in due {
                let png = photos[bot.id].flatMap { ShareRosterWriter.photoPNG(at: $0) } ?? ShareRosterWriter.face(for: bot)
                guard let png else { continue }
                let file = folder.appendingPathComponent(UUID().uuidString + ".png")
                guard (try? png.write(to: file)) != nil else { continue }
                await MainActor.run { _ = WCSession.default.transferFile(file, metadata: ["face": bot.id]) }
            }
        }
    }

    /// Changes exactly when the face would: its head (`ShareRosterRows.imageKey`) or the photo it wears.
    private func faceKey(_ bot: Bot) -> String {
        ShareRosterRows.imageKey(head: bot.head, profile: bot.id) + "|" + (ShareRosterWriter.photo(for: bot)?.fingerprint ?? "")
    }

    /// What the watch gets: Hermes gateways only (an OpenClaw gateway speaks another protocol), the current one's bots.
    nonisolated static func handoff(saved: SavedAccounts?, roster: WatchSyncRoster?,
                                    dictation: WatchDictationSource? = nil) -> WatchHandoff {
        guard let saved else { return WatchHandoff(current: nil, accounts: [], dictation: dictation) }
        let accounts: [WatchAccount] = saved.accounts.compactMap { stored in
            guard (stored.engine ?? .hermes) == .hermes else { return nil }
            let key = stored.key
            let label = URL(string: stored.url).map { GatewayNaming.title(url: $0, label: stored.label) } ?? stored.url
            return WatchAccount(
                id: key, label: label, url: stored.url,
                cookies: stored.nous == nil ? (stored.cookies ?? []).map {
                    WatchCookie(name: $0.name, value: $0.value, domain: $0.domain, path: $0.path, expires: $0.expires, secure: $0.secure)
                } : [],
                bearer: stored.nous?.accessToken, bearerExpiresAt: stored.nous?.expiresAt,
                access: stored.access, overSSH: stored.ssh != nil,
                bots: roster?.account == key ? roster?.rows ?? [] : [])
        }
        let current = accounts.contains { $0.id == saved.current } ? saved.current : nil
        return WatchHandoff(current: current, accounts: accounts, dictation: dictation)
    }
}

/// The current gateway's bots as the watch lists them: the Bots list's order, no hidden bots.
nonisolated struct WatchSyncRoster: Sendable {
    let account: String
    let bots: [Bot]

    var rows: [WatchRosterBot] {
        bots.filter { !$0.hidden }.map {
            WatchRosterBot(profile: $0.id, name: $0.name, session: $0.canonicalSessionId, unread: $0.unread,
                           faceKey: ShareRosterRows.imageKey(head: $0.head, profile: $0.id))
        }
    }
}

extension WatchSync: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in WatchSync.shared.schedule() }
    }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    /// A different watch was paired: activate again for it, and hand it everything afresh.
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
        Task { @MainActor in
            WatchSync.shared.lastSent = nil
            WatchSync.shared.sentFaces = [:]
            WatchSync.shared.schedule()
        }
    }
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        let installed = session.isWatchAppInstalled
        Task { @MainActor in
            if !installed { WatchSync.shared.lastSent = nil; WatchSync.shared.sentFaces = [:] }
            WatchSync.shared.schedule()
        }
    }

    /// The watch asks to send a message to a bot's Bot Chat; the answer says whether it went.
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                             replyHandler: @escaping ([String: Any]) -> Void) {
        guard let relay = WatchRelayMessage(message) else { replyHandler(WatchRelayMessage.reply(error: "Not sent.")); return }
        let reply = UncheckedReply(replyHandler)
        Task { @MainActor in
            do {
                _ = try await AskBotIntent.send(profile: relay.profile, name: relay.name, message: relay.text, wait: false,
                                                 origin: relay.origin)
                reply.call(WatchRelayMessage.reply(error: nil))
            } catch {
                AppLog.note("watch", "relay not sent")
                reply.call(WatchRelayMessage.reply(error: "Not sent. Open Hermes HQ on your iPhone and try again."))
            }
        }
    }
}

/// WatchConnectivity's reply handler isn't marked Sendable; it is called once, from the main actor.
nonisolated private struct UncheckedReply: @unchecked Sendable {
    let handler: ([String: Any]) -> Void
    init(_ handler: @escaping ([String: Any]) -> Void) { self.handler = handler }
    func call(_ value: [String: Any]) { handler(value) }
}

extension WatchRelayMessage {
    /// [1158] Where the message was written. `MessageOrigin` cleans the name and drops a generic one ("Apple Watch").
    var origin: MessageOrigin { MessageOrigin(kind: .watch, name: deviceName) }
}
