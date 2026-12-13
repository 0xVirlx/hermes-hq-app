import Foundation

/// The watch's own reads of the gateway the iPhone is using (`WatchHandoff.active`), over HTTP only (WatchLiveWire.swift
/// says why), and sends through the iPhone (`WatchRelay`). Bots and their Bot Chats come from the iPhone's roster; one
/// chat's messages are kept in memory while it is on screen (`WatchHistory`).
@MainActor final class LiveWatchConversationSource: WatchConversationSource {
    /// One request: the body and the HTTP status. Tests put a stub here.
    typealias Fetch = @Sendable (URLRequest) async throws -> (Data, Int)

    let account: WatchAccount
    var environmentName: String { account.label }
    private(set) var bots: [WatchBot] = []

    private let fetch: Fetch
    private let relay: any WatchRelay
    private var changed: @MainActor () -> Void = {}
    private var failed: @MainActor (WatchFailure) -> Void = { _ in }

    private var openConversation: String?
    private var history = WatchHistory()
    /// Sent from the watch and not read back yet, and the watch's own notes ("Not sent…"); dropped with the chat.
    private var echoes: [WatchMessage] = []
    private var loadingOlder = false
    /// The last older page could not be read; Try Again (`loadOlder`) clears it.
    private var olderFailed = false
    private var replying: Set<String> = []
    private var readBots: Set<String> = []
    private var refresher: Task<Void, Never>?
    /// The bot menu: each Bot Chat's model and level as last read or changed, by profile.
    private var chatSettingsRead: [String: WatchChatSettings] = [:]

    var pollInterval: Duration = .milliseconds(1500)
    var idleRefresh: Duration = .seconds(8)
    var replyTimeout: Duration = .seconds(600)

    init(account: WatchAccount, relay: any WatchRelay, fetch: @escaping Fetch = LiveWatchConversationSource.network) {
        self.account = account
        self.relay = relay
        self.fetch = fetch
        rebuildBots()
    }

    /// No redirect is followed: cookies and tokens never reach another host (ShareSender's rule).
    nonisolated static let network: Fetch = { request in
        let (data, response) = try await URLSession.shared.data(for: request, delegate: NoRedirects.shared)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    /// The bots as the iPhone lists them, with the faces it sent.
    func rebuildBots() {
        let count = account.bots.count
        bots = account.bots.enumerated().map { index, bot in
            WatchBot(id: bot.profile, name: bot.name, avatar: WatchAvatar.remote(WatchFaces.expected(profile: bot.profile, gateway: account.id)),
                     unread: bot.unread && !readBots.contains(bot.profile) ? 1 : 0, activity: count - index,
                     sort: account.sortMode, pinned: bot.pinned ?? false, lastActive: bot.lastActive,
                     preview: bot.preview, section: bot.section)
        }
    }

    private func roster(_ conversation: String) -> WatchRosterBot? { account.bots.first { $0.profile == conversation } }

    // MARK: Start, check

    func start(changed: @escaping @MainActor () -> Void, failed: @escaping @MainActor (WatchFailure) -> Void) {
        self.changed = changed
        self.failed = failed
        if account.bearerExpired() { failed(.signInExpired); return }
        Task { _ = await self.reconnect() }
    }

    func reconnect() async -> Bool {
        if account.bearerExpired() { failed(.signInExpired); return false }
        do {
            _ = try await get("/api/auth/me")
            return true
        } catch {
            failed(WatchWire.failure(error))
            return false
        }
    }

    private func get(_ path: String, query: [URLQueryItem] = []) async throws -> Data {
        guard let request = account.request(path, query: query) else { throw WatchFailure.signInExpired }
        let (data, status): (Data, Int)
        do { (data, status) = try await fetch(request) } catch { throw WatchWire.failure(error) }
        if let failure = WatchWire.failure(status: status, body: data) { throw failure }
        return data
    }

    // MARK: Chat

    func messages(in conversation: String) -> [WatchMessage] {
        guard conversation == openConversation else { return [] }
        return history.messages + echoes
    }

    func history(in conversation: String) -> WatchHistoryStatus {
        guard conversation == openConversation, history.loaded else { return .loading }
        if history.capped { return .capped }
        if loadingOlder { return .loadingOlder }
        if olderFailed { return .olderFailed }
        return history.canLoadOlder ? .more : .complete
    }

    func open(_ conversation: String) {
        if let current = openConversation, current != conversation { close(current) }
        guard openConversation != conversation else { return }
        openConversation = conversation
        history = WatchHistory()
        echoes = []
        Task { await self.loadLatest(conversation) }
        refresher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: self?.idleRefresh ?? .seconds(8))
                guard let self, !Task.isCancelled, self.openConversation == conversation else { return }
                if !self.replying.contains(conversation) { await self.loadLatest(conversation, quiet: true) }
            }
        }
    }

    func close(_ conversation: String) {
        guard openConversation == conversation else { return }
        openConversation = nil
        history = WatchHistory()
        echoes = []
        loadingOlder = false
        olderFailed = false
        refresher?.cancel()
        refresher = nil
    }

    private func latestPage(_ conversation: String) async throws -> WatchHistoryPage? {
        guard let session = roster(conversation)?.session else { return nil }
        let data = try await get("/api/sessions/\(Self.pathPart(session))/messages",
                                 query: WatchWire.messagesQuery(profile: conversation, offset: 0))
        return try WatchWire.page(data)
    }

    private func loadLatest(_ conversation: String, quiet: Bool = false) async {
        do {
            let page = try await latestPage(conversation)
            take(page, in: conversation)
        } catch {
            guard openConversation == conversation else { return }
            if !history.loaded { history.loaded = true; changed() }
            if !quiet { failed(WatchWire.failure(error)) }
        }
    }

    private func take(_ page: WatchHistoryPage?, in conversation: String) {
        guard openConversation == conversation else { return }
        if let page {
            history.takeLatest(page)
            let shown = Set(history.messages.suffix(12).filter(\.isUser).map { Self.key($0.text) })
            echoes.removeAll { $0.isUser && shown.contains(Self.key($0.text)) }
        } else {
            history.takeLatest(WatchHistoryPage(messages: [], rows: 0, session: nil))   // no Bot Chat yet: empty
        }
        changed()
        // A newest page of tool steps and silent runs holds few bubbles: read further back until the screen has some.
        if history.wantsMore { loadOlder(in: conversation) }
    }

    func loadOlder(in conversation: String) {
        guard conversation == openConversation, history.canLoadOlder, !loadingOlder,
              let session = roster(conversation)?.session else { return }
        loadingOlder = true
        olderFailed = false
        changed()
        Task {
            defer { if self.openConversation == conversation { self.loadingOlder = false; self.changed() } }
            // One older page, and more while it added too few bubbles to be worth the scroll (the offset counts stored
            // rows, so hidden ones move it but show nothing).
            var gained = 0
            var pages = 0
            while self.openConversation == conversation, self.history.canLoadOlder, pages < WatchHistory.fillPages,
                  gained < WatchHistory.minVisible {
                guard let data = try? await self.get("/api/sessions/\(Self.pathPart(session))/messages",
                                                     query: WatchWire.messagesQuery(profile: conversation, offset: self.history.rowsRead)),
                      let page = try? WatchWire.page(data) else {
                    // No answer or an unreadable one: say so at the top (Try Again asks once more).
                    if self.openConversation == conversation { self.olderFailed = true }
                    return
                }
                guard self.openConversation == conversation else { return }
                let before = self.history.messages.count
                self.history.takeOlder(page)
                gained += max(0, self.history.messages.count - before)
                pages += 1
                self.changed()
            }
        }
    }

    func send(_ text: String, in conversation: String) {
        echoes.append(WatchMessage(id: "local-" + UUID().uuidString, isUser: true, text: text))
        changed()
    }

    /// Through the iPhone, then the chat is read every `pollInterval` until the bot's answer after this message is in
    /// and no turn is running. Each new answer text is yielded (whole, not word by word: HTTP has no stream).
    func reply(to text: String, in conversation: String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { @MainActor in
                self.replying.insert(conversation)
                defer { self.replying.remove(conversation) }
                guard let bot = self.roster(conversation) else { continuation.finish(throwing: WatchFailure.unreadable); return }
                var known = self.history.newestRow
                if known == nil { known = (try? await self.latestPage(conversation))?.rowIDs.max() }
                let baseline = known ?? 0
                do {
                    try await self.relay.send(WatchRelayMessage(profile: bot.profile, name: bot.name, text: text, gateway: self.account.id))
                } catch {
                    var words = (error as? WatchRelayError)?.message ?? WatchRelayError.phoneAway.message
                    // The iPhone sends only to its own current gateway: say which one to switch to, by its name.
                    if words == WatchRelayMessage.otherGateway { words = WatchRelayMessage.notSent(toGateway: self.account.label) }
                    if self.openConversation == conversation {
                        self.echoes.append(WatchMessage(id: "note-" + UUID().uuidString, isUser: false, text: words, note: true))
                        self.changed()
                    }
                    continuation.finish(throwing: error)
                    return
                }
                var watch = WatchReplyWatch(baseline: baseline)
                let deadline = ContinuousClock.now + self.replyTimeout
                var misses = 0
                while ContinuousClock.now < deadline {
                    do {
                        try await Task.sleep(for: self.pollInterval)
                        guard let page = try await self.latestPage(conversation) else { break }
                        self.take(page, in: conversation)
                        let working = await self.working(bot)
                        misses = 0
                        switch watch.step(page, working: working) {
                        case .waiting: break
                        case .text(let words): continuation.yield(words)
                        case .done(let words):
                            if let words { continuation.yield(words) }
                            continuation.finish()
                            return
                        }
                    } catch is CancellationError {
                        continuation.finish(throwing: CancellationError())
                        return
                    } catch {
                        misses += 1
                        if misses >= 4 { continuation.finish(throwing: error); return }
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// A turn running in this bot's Bot Chat, from the Hermes HQ plugin's ledgers; nil when neither answers.
    private func working(_ bot: WatchRosterBot) async -> Bool? {
        let ids = Set([bot.session].compactMap { $0 } + [history.session].compactMap { $0 })
        var answers: [Bool] = []
        for path in ["/api/plugins/hermes-hq-push/serve/working", "/api/plugins/hermes-hq-push/sessions/working"] {
            if let data = try? await get(path), let working = WatchWire.working(data, profile: bot.profile, sessions: ids) {
                answers.append(working)
            }
        }
        return answers.isEmpty ? nil : answers.contains(true)
    }

    // MARK: Speech to Text (Hermes dictation)

    func transcribe(_ audio: Data, mime: String, in conversation: String) async throws -> String {
        let body = try WatchSpeechWire.body(audio: audio, mime: mime)
        guard var request = account.request(WatchSpeechWire.path, query: WatchSpeechWire.query(profile: conversation),
                                            method: "POST", body: body) else { throw WatchDictationFailure.signInExpired }
        request.timeoutInterval = WatchSpeechWire.timeout
        let (data, status): (Data, Int)
        do { (data, status) = try await fetch(request) } catch { throw WatchDictationFailure.unreachable }
        return try WatchSpeechWire.transcript(data, status: status)
    }

    func speechToTextEnabled(in conversation: String) async -> Bool? {
        guard let data = try? await get(WatchSpeechWire.configPath, query: WatchSpeechWire.query(profile: conversation)) else { return nil }
        return WatchSpeechWire.speechToTextEnabled(config: data)
    }

    // MARK: Bot menu

    /// The models starred on the iPhone for this gateway.
    var favoriteModels: [WatchModelChoice] { account.models ?? [] }

    func chatSettings(for bot: String) -> WatchChatSettings? { chatSettingsRead[bot] }

    /// Read over HTTP: the chat's stored model and level (`GET /api/sessions/{id}`), the bot's own level when the
    /// chat never set one (`GET /api/config`). Only when that fails is the iPhone asked (it opens the chat).
    func loadChatSettings(for bot: String) async {
        guard let roster = roster(bot) else { return }
        var read: WatchChatSettings?
        if let session = roster.session, !session.isEmpty,
           let data = try? await get(WatchSettingsWire.sessionPath(session), query: WatchSpeechWire.query(profile: bot)),
           let stored = WatchSettingsWire.session(data) {
            var level = stored.level
            if level == nil, let config = try? await get(WatchSettingsWire.configPath, query: WatchSpeechWire.query(profile: bot)) {
                level = WatchSettingsWire.level(config: config)
            }
            read = WatchRelaySettingsState(model: stored.model, provider: stored.provider, reasoning: level ?? "")
                .settings(favorites: favoriteModels)
        } else if let state = try? await relay.settings(WatchRelaySettings(profile: bot, name: roster.name, gateway: account.id)) {
            read = state.settings(favorites: favoriteModels)
        }
        guard let read else { return }
        chatSettingsRead[bot] = read
        changed()
    }

    /// Changed through the iPhone, as its chat's model menu changes them: the gateway takes a chat's model and level
    /// only over its WebSocket (`config.set`, `session.mutate`), which a watch app can't open (TN3135).
    func applyChatSettings(_ settings: WatchChatSettings, for bot: String) async throws -> WatchChatSettings {
        guard let roster = roster(bot) else { throw WatchSettingsFailure.phoneAway }
        let before = chatSettingsRead[bot]
        let model = settings.model.flatMap { $0 == before?.model ? nil : $0 }
        let level = settings.levels.isEmpty || settings.level == before?.level && model == nil ? nil : settings.level
        guard model != nil || level != nil else { return before ?? settings }
        let state = try await relay.settings(WatchRelaySettings(profile: bot, name: roster.name, model: model?.id,
                                                                provider: model?.provider, reasoning: level, gateway: account.id))
        var after = state.settings(favorites: favoriteModels)
        if state.reasoning.isEmpty { after.level = settings.level }
        chatSettingsRead[bot] = after
        changed()
        return after
    }

    func appendReply(_ message: WatchMessage, in conversation: String) {}   // the reply is read back from the gateway

    /// Approval requests reach the iPhone over its WebSocket only; the watch has no way to see or answer them yet.
    func approve(_ choice: String, in conversation: String) {}

    func markRead(_ botID: String) {
        readBots.insert(botID)
        rebuildBots()
    }

    private static func key(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// A session id as one path segment.
    static func pathPart(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? id
    }
}

/// Follows the chat after a send: the first person's row newer than `baseline` is the message, the bot's newest row
/// after it is the answer so far. Done once an answer is in and no turn runs; without the plugin's ledger, once the
/// answer has stayed the same for two reads.
nonisolated struct WatchReplyWatch: Sendable {
    enum Step: Equatable, Sendable { case waiting, text(String), done(String?) }

    let baseline: Int
    private var shown: String?
    private var unchanged = 0

    init(baseline: Int) { self.baseline = baseline }

    mutating func step(_ page: WatchHistoryPage, working: Bool?) -> Step {
        let newer = page.messages.filter { (WatchHistory.row($0.id) ?? 0) > baseline }
        guard let sent = newer.firstIndex(where: \.isUser) else { return .waiting }
        let answer = newer[(sent + 1)...].last { !$0.isUser }?.text
        guard let answer else { return .waiting }
        let fresh = answer != shown
        unchanged = fresh ? 0 : unchanged + 1
        shown = answer
        if working == false || (working == nil && unchanged >= 2) { return .done(fresh ? answer : nil) }
        return fresh ? .text(answer) : .waiting
    }
}

nonisolated private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    static let shared = NoRedirects()
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
