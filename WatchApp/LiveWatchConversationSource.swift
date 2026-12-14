import Foundation
import os
import WatchKit

/// The watch's own reads of the gateway the iPhone is using (`WatchHandoff.active`), over HTTP only (WatchLiveWire.swift
/// says why), and sends through the iPhone (`WatchRelay`). Bots and their Bot Chats come from the iPhone's roster; one
/// chat's messages are kept in memory while it is on screen (`WatchHistory`).
@MainActor final class LiveWatchConversationSource: WatchConversationSource {
    /// One request: the body and the HTTP status. Tests put a stub here.
    typealias Fetch = @Sendable (URLRequest) async throws -> (Data, Int)

    private nonisolated static let asksLog = Logger(subsystem: "hermeshq.watch", category: "asks")

    private(set) var account: WatchAccount
    var environmentName: String { account.label }
    private(set) var bots: [WatchBot] = []

    let fetch: Fetch   // internal: also used by WatchLiveEvents.swift
    private let relay: any WatchRelay
    /// The id of the message being relayed, kept while its try ended without an answer, so the same words sent again are
    /// the same message to the iPhone (`WatchRelayLedger`), not a second one.
    private var relayIDs = WatchRelayIDs()
    var changed: @MainActor () -> Void = {}   // internal: WatchLiveEvents.swift
    private var failed: @MainActor (WatchFailure) -> Void = { _ in }

    private(set) var openConversation: String?   // internal reads: WatchLiveEvents.swift
    private(set) var history = WatchHistory()
    /// The Watch API v1 (`WatchLiveEvents.swift`): a streamed reply's bubbles, the gateway's capabilities, the switches.
    let stream = WatchLiveStreamState()
    /// Where chats are kept between visits (disk), and the last few of them in memory (`remembered`, newest last): a chat
    /// that was open before comes back at once, and the gateway's newest page is merged in quietly.
    private let cache: WatchChatCache?
    private var remembered: [(profile: String, snapshot: WatchChatSnapshot)] = []
    static let rememberedChats = 4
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

    /// The open chat's questions and approvals from the Hermes HQ plugin (`WatchAsksWire`), oldest first.
    private var asks: [LiveAsk] = []
    /// Ids answered from here or gone (answered elsewhere): never shown again while the chat stays open.
    private var settledAsks: Set<String> = []
    /// False after the plugin said it has no such route (older than 0.9.105): no cards, as before, until the chat opens again.
    private var asksSupported = true
    /// The last read said a turn runs in the chat: read again every `askInterval`, not every `idleRefresh`.
    private var asksWorking = false
    /// The chat's first list since it opened is in: what arrives after it taps the wrist.
    private var asksRead = false
    private var asksPoller: Task<Void, Never>?

    /// The newest row of the open chat as the last quiet read had it, and its fingerprint (`WatchWire.signature`): a read
    /// that finds the same needs no parse and no redraw.
    /// The open chat came from what was kept (memory or disk): a failed refresh leaves it on screen.
    private var restoredFromCache = false
    var lastProbe: Data?   // internal: WatchLiveEvents.swift
    var lastSignature: Int?
    /// Which of the two "working" routes answered (0: `serve/working`, 1: `sessions/working`): the one that has no such
    /// route is not asked again while the chat stays open.
    private var workingRoute = 0
    /// When the open chat's turn state was last read from `/watch/asks` (it carries `working`).
    private var asksWorkingAt: ContinuousClock.Instant?

    var pollInterval: Duration = .milliseconds(1500)
    /// How often an open chat with nothing going on is looked at (its newest row only; the whole page when that changed).
    var idleRefresh: Duration = .seconds(15)
    /// How often the open chat is asked for questions and approvals while no turn runs in it.
    var asksIdle: Duration = .seconds(8)
    /// Whether the app is on screen. Nothing is asked in the background (no timer-driven read while the wrist is down).
    var isActive: @MainActor () -> Bool = { WKApplication.shared().applicationState == .active }
    /// The page's parse (JSON, `VisibleText`, cards), run off the main thread. Tests put a recorder here.
    var parsePage: @Sendable (Data) throws -> (page: WatchHistoryPage, signature: Int?) = { try WatchWire.read($0) }
    var replyTimeout: Duration = .seconds(600)
    /// How often a chat with a turn running is asked for its questions and approvals.
    var askInterval: Duration = .seconds(3)
    /// After an answer is taken: the card's answer animation, then the card goes.
    var answerSettle: Duration = .milliseconds(900)
    /// Before an answer that got no answer at all is sent once more.
    var answerRetry: Duration = .milliseconds(800)
    /// The wrist taps for questions and approvals (tests put a recorder here).
    var haptic: @MainActor (WatchAskHaptic) -> Void = { $0.play() }

    init(account: WatchAccount, relay: any WatchRelay, fetch: @escaping Fetch = LiveWatchConversationSource.network,
         cache: WatchChatCache? = nil) {
        self.account = account
        self.relay = relay
        self.fetch = fetch
        self.cache = cache
        rebuildBots()
    }

    /// The iPhone handed over its gateways again and this one is still the same (same id and address): the roster and the
    /// credentials are replaced where they stand. What is open, what is being answered and the questions read stay.
    func update(account fresh: WatchAccount) {
        let before = openConversation.flatMap { roster($0)?.session }
        account = fresh
        rebuildBots()
        if fresh.bearerExpired() { failed(.signInExpired) }
        // Another Bot Chat behind the open chat (a new chat on the iPhone): what is shown is the old one's.
        if let open = openConversation, roster(open)?.session != before {
            close(open, remember: false)
            self.open(open)
        }
        changed()
    }

    /// The watch's own session: nothing cached or stored (the answers are read once and the credentials are set by hand),
    /// short timeouts, and a read that starts while the radio wakes waits for the network a few seconds instead of
    /// failing at once. No redirect is followed: cookies and tokens never reach another host (ShareSender's rule).
    nonisolated static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 25
        configuration.waitsForConnectivity = true
        configuration.httpMaximumConnectionsPerHost = 3
        return URLSession(configuration: configuration, delegate: NoRedirects.shared, delegateQueue: nil)
    }()

    nonisolated static let network: Fetch = { request in
        let (data, response) = try await session.data(for: request)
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
        // No request here: a gateway that refuses the saved session or is out of reach says so on the first read of a chat
        // (and on Try Again), which is a request the watch makes anyway.
        if account.bearerExpired() { failed(.signInExpired) }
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
        return history.messages + echoes + stream.messages + asks.map(\.message)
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
        stream.reset()
        forgetProbe()
        workingRoute = 0
        resetAsks()
        // A chat seen lately is on screen at once (memory now, disk a moment later); the gateway's newest page follows
        // and is merged in without a redraw of what did not change.
        restoredFromCache = false
        if let snapshot = rememberedSnapshot(conversation) { history = WatchHistory(restoring: snapshot); restoredFromCache = true }
        Task { await self.loadLatest(conversation, restoringFromDisk: !history.loaded) }
        refresher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: self?.idleRefresh ?? .seconds(15))
                guard let self, !Task.isCancelled, self.openConversation == conversation else { return }
                if !self.replying.contains(conversation), self.isActive() { await self.loadLatest(conversation, quiet: true) }
            }
        }
        startAsks(conversation)
    }

    func close(_ conversation: String) { close(conversation, remember: true) }

    private func close(_ conversation: String, remember: Bool) {
        guard openConversation == conversation else { return }
        if remember, let snapshot = snapshot(conversation) { keep(snapshot) }
        openConversation = nil
        history = WatchHistory()
        echoes = []
        stream.reset()
        loadingOlder = false
        olderFailed = false
        forgetProbe()
        refresher?.cancel()
        refresher = nil
        resetAsks()
    }

    /// Back on screen: the open chat's questions and approvals are read at once (and its newest page).
    func resumed() {
        guard let conversation = openConversation else { return }
        stream.paused = false   // a streamed reply opens its events again from the cursor
        Task {
            await self.refreshAsks(conversation)
            if !self.replying.contains(conversation) { await self.loadLatest(conversation, quiet: true) }
        }
    }

    private func forgetProbe() {
        lastProbe = nil
        lastSignature = nil
    }

    private func messagesPath(_ conversation: String) -> String? {
        roster(conversation)?.session.map { "/api/sessions/\(Self.pathPart($0))/messages" }
    }

    /// The page's parse, off the main thread (JSON, the chat's text rules, cards).
    private func parsed(_ data: Data) async throws -> (page: WatchHistoryPage, signature: Int?) {
        let parse = parsePage
        return try await Task.detached(priority: .userInitiated) { try parse(data) }.value
    }

    /// The chat's newest page (30 rows), whole.
    func fullPage(_ conversation: String) async throws -> (page: WatchHistoryPage, signature: Int?)? {
        guard let path = messagesPath(conversation) else { return nil }
        let data = try await get(path, query: WatchWire.messagesQuery(profile: conversation, offset: 0))
        return try await parsed(data)
    }

    private func latestPage(_ conversation: String) async throws -> WatchHistoryPage? {
        try await fullPage(conversation)?.page
    }

    private func loadLatest(_ conversation: String, quiet: Bool = false, restoringFromDisk: Bool = false) async {
        if restoringFromDisk { await restoreFromDisk(conversation) }
        do {
            if quiet, history.loaded {
                try await refreshQuietly(conversation)
            } else {
                let read = try await fullPage(conversation)
                guard openConversation == conversation else { return }
                lastProbe = nil
                lastSignature = read?.signature
                take(read?.page, in: conversation)
            }
        } catch {
            guard openConversation == conversation else { return }
            if !history.loaded { history.loaded = true; changed() }
            // A chat that is on screen from what was kept stays as it is when the gateway does not answer; only a
            // refused session is said.
            let failure = WatchWire.failure(error)
            if !quiet, !(restoredFromCache && failure != .signInExpired) { failed(failure) }
        }
    }

    /// A look at the open chat that costs one row while nothing changed: the newest row alone is read (`limit=1`); when it
    /// is the one already known (the same bytes, or the same fingerprint) nothing is parsed and nothing is redrawn, and
    /// only a different one brings the whole page.
    private func refreshQuietly(_ conversation: String) async throws {
        guard let path = messagesPath(conversation) else { return }
        let probe = try await get(path, query: WatchWire.messagesQuery(profile: conversation, offset: 0, limit: 1))
        guard openConversation == conversation, probe != lastProbe else { return }
        let signature = await Task.detached(priority: .userInitiated) { WatchWire.signature(probe) }.value
        guard openConversation == conversation else { return }
        if let signature, signature == lastSignature { lastProbe = probe; return }
        guard let read = try await fullPage(conversation), openConversation == conversation else { return }
        lastProbe = probe
        lastSignature = read.signature
        take(read.page, in: conversation)
    }

    func take(_ page: WatchHistoryPage?, in conversation: String) {
        guard openConversation == conversation else { return }
        var didChange: Bool
        if let page {
            didChange = history.takeLatest(page)
            let shown = Set(history.messages.suffix(12).filter(\.isUser).map { Self.key($0.text) })
            let before = echoes.count
            echoes.removeAll { $0.isUser && shown.contains(Self.key($0.text)) }
            if echoes.count != before { didChange = true }
        } else {
            didChange = history.takeLatest(WatchHistoryPage(messages: [], rows: 0, session: nil))   // no Bot Chat yet: empty
        }
        if dropStreamedBubbles(whenStoredIn: history.messages) { didChange = true }
        guard didChange else { return }
        changed()
        keepSoon(conversation)
        // A newest page of tool steps and silent runs holds few bubbles: read further back until the screen has some.
        if history.wantsMore { loadOlder(in: conversation) }
    }

    // MARK: Kept chats (memory and disk)

    /// The chat as it stands, as `WatchChatSnapshot` keeps it (the newest bubbles, nothing live).
    private func snapshot(_ conversation: String) -> WatchChatSnapshot? {
        WatchChatSnapshot(history, gateway: account.id, profile: conversation, botSession: roster(conversation)?.session)
    }

    /// Into memory (the last `rememberedChats`, newest last) and, after a moment, onto the disk.
    private func keep(_ snapshot: WatchChatSnapshot) {
        remembered.removeAll { $0.profile == snapshot.profile }
        remembered.append((snapshot.profile, snapshot))
        if remembered.count > Self.rememberedChats { remembered.removeFirst(remembered.count - Self.rememberedChats) }
        if let cache { Task { await cache.save(snapshot) } }
    }

    /// While the chat is open and changes, what is kept follows (the cache writes at most once a second).
    private func keepSoon(_ conversation: String) {
        guard cache != nil, openConversation == conversation, let snapshot = snapshot(conversation) else { return }
        keep(snapshot)
    }

    /// The memory's copy of the chat, if it is still the same Bot Chat.
    private func rememberedSnapshot(_ conversation: String) -> WatchChatSnapshot? {
        guard let kept = remembered.first(where: { $0.profile == conversation })?.snapshot,
              kept.botSession == roster(conversation)?.session else { return nil }
        return kept
    }

    /// The disk's copy, when the chat is still open and has nothing yet (the gateway may have answered first).
    private func restoreFromDisk(_ conversation: String) async {
        guard let cache, let kept = await cache.load(gateway: account.id, profile: conversation),
              kept.botSession == roster(conversation)?.session, openConversation == conversation, !history.loaded else { return }
        history = WatchHistory(restoring: kept)
        restoredFromCache = true
        changed()
    }

    // MARK: Prefetch (the carousel rests on a bot, the list shows one with something unread)

    /// At least this long between two prefetches of one bot's chat.
    var prefetchGap: Duration = .seconds(60)
    /// Whether this is a good moment to spend the radio on a chat nobody asked for: not on a metered link, not in Low
    /// Power Mode (`WatchNetworkCost`). Tests put their own here.
    var allowsPrefetch: @MainActor () -> Bool = { WatchNetworkCost.shared.allowsPrefetch }
    /// Requests made for prefetching (tests).
    private(set) var prefetchRequests = 0
    /// Prefetches that ended, with a page or without (tests).
    private(set) var prefetchCompleted = 0
    private var prefetchedAt: [String: ContinuousClock.Instant] = [:]
    private var prefetchQueue: [String] = []
    private var prefetcher: Task<Void, Never>?
    static let prefetchQueueLimit = 3

    /// The bot's newest page is read into the kept chats, so its first open shows messages at once. One read at a time (the
    /// rest wait, at most three), a bot at most once per `prefetchGap`, only with the app on screen and a link that
    /// is not metered. The chat that is open is left alone.
    func prefetch(_ conversation: String) {
        guard conversation != openConversation, messagesPath(conversation) != nil, isActive(), allowsPrefetch(),
              !prefetchQueue.contains(conversation), prefetchQueue.count < Self.prefetchQueueLimit else { return }
        if let at = prefetchedAt[conversation], ContinuousClock.now - at < prefetchGap { return }
        prefetchQueue.append(conversation)
        guard prefetcher == nil else { return }
        prefetcher = Task { [weak self] in
            while let self, !Task.isCancelled, !self.prefetchQueue.isEmpty {
                await self.prefetchOne(self.prefetchQueue.removeFirst())
            }
            self?.prefetcher = nil
        }
    }

    private func prefetchOne(_ conversation: String) async {
        defer { prefetchCompleted += 1 }
        guard conversation != openConversation, isActive(), allowsPrefetch() else { return }
        if let at = prefetchedAt[conversation], ContinuousClock.now - at < prefetchGap { return }
        prefetchedAt[conversation] = .now
        prefetchRequests += 1
        guard let read = try? await fullPage(conversation), conversation != openConversation else { return }
        var kept = rememberedSnapshot(conversation).map(WatchHistory.init(restoring:)) ?? WatchHistory()
        kept.takeLatest(read.page)
        guard let snapshot = WatchChatSnapshot(kept, gateway: account.id, profile: conversation, botSession: roster(conversation)?.session)
        else { return }
        keep(snapshot)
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
                      let page = try? await self.parsed(data).page else {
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
                guard let session = bot.session else { continuation.finish(); return }
                // The Watch API v1 (WatchLiveEvents.swift): a send over HTTP when the gateway takes it, and the answer
                // from its events. Where it can't, `start.sent` is false and everything below is as it always was.
                let start = await self.startOverWatchAPI(text: text, bot: bot, session: session)
                if start.failed {
                    if self.openConversation == conversation {
                        self.echoes.append(WatchMessage(id: "note-" + UUID().uuidString, isUser: false, text: WatchSendError.words, note: true))
                        self.changed()
                    }
                    continuation.finish(throwing: WatchSendError())
                    return
                }
                do {
                    if !start.sent {
                        let id = self.relayIDs.id(for: text, in: conversation, now: Date())
                        try await self.relay.send(WatchRelayMessage(profile: bot.profile, name: bot.name, text: text, gateway: self.account.id, id: id))
                        self.relayIDs.settle(in: conversation)
                    }
                } catch is CancellationError {
                    // The person left (or the app did): nothing to say, and the id stays for a try with the same words.
                    continuation.finish(throwing: CancellationError())
                    return
                } catch {
                    // The iPhone's own answer (sent, or its refusal) ends the message; no answer (away, unconfirmed) keeps its id.
                    if case .refused = error as? WatchRelayError { self.relayIDs.settle(in: conversation) }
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
                let sentAt = ContinuousClock.now
                var watch = WatchReplyWatch(baseline: baseline)
                let deadline = ContinuousClock.now + self.replyTimeout
                if start.follows,
                   await self.followReply(conversation: conversation, bot: bot, start: start, baseline: baseline, deadline: deadline,
                                          continuation: continuation) == .finished { return }
                var misses = 0
                while ContinuousClock.now < deadline {
                    do {
                        try await Task.sleep(for: self.pollInterval)
                        guard self.isActive() else { continue }
                        let page: WatchHistoryPage
                        if self.openConversation == conversation, self.history.loaded {
                            // The chat is on screen: the cheap look (one row), the whole page only when it changed; the
                            // watch below reads the bubbles from what the chat holds.
                            try await self.refreshQuietly(conversation)
                            page = WatchHistoryPage(messages: self.history.messages, rows: 0, session: nil)
                        } else {
                            guard let read = try await self.fullPage(conversation) else { break }
                            self.take(read.page, in: conversation)
                            page = read.page
                        }
                        let working = await self.working(bot, since: sentAt)
                        misses = 0
                        switch watch.step(page, working: working) {
                        case .waiting: break
                        case .text(let words): continuation.yield(words)
                        case .done(let words):
                            if let words { continuation.yield(words) }
                            continuation.finish()
                            // The turn ended: what it still waited on, if anything, is read at once.
                            Task { await self.refreshAsks(conversation) }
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

    /// A turn running in this bot's Bot Chat, from the Hermes HQ plugin's ledgers; nil when neither answers. The questions
    /// and approvals read already say it (`working`): when that read is newer than the send and not stale, it is used and
    /// nothing is asked. Otherwise one request: `serve/working`, and `sessions/working` only where the first has no route.
    private func working(_ bot: WatchRosterBot, since sent: ContinuousClock.Instant) async -> Bool? {
        if asksSupported, let at = asksWorkingAt, at >= sent, ContinuousClock.now - at < askInterval * 2 { return asksWorking }
        let ids = Set([bot.session].compactMap { $0 } + [history.session].compactMap { $0 })
        let routes = ["/api/plugins/hermes-hq-push/serve/working", "/api/plugins/hermes-hq-push/sessions/working"]
        while workingRoute < routes.count {
            do {
                let data = try await get(routes[workingRoute])
                return WatchWire.working(data, profile: bot.profile, sessions: ids)
            } catch WatchFailure.gateway(404) {
                workingRoute += 1
            } catch {
                return nil
            }
        }
        return nil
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
        let state: WatchRelaySettingsState
        do {
            state = try await relay.settings(WatchRelaySettings(profile: bot, name: roster.name, model: model?.id,
                                                                provider: model?.provider, reasoning: level, gateway: account.id))
        } catch let failure as WatchSettingsFailure where failure == .unconfirmed {
            // The change may have been made: what the chat has now is read again, and the menu shows that.
            await loadChatSettings(for: bot)
            throw failure
        }
        var after = state.settings(favorites: favoriteModels)
        if state.reasoning.isEmpty { after.level = settings.level }
        chatSettingsRead[bot] = after
        changed()
        return after
    }

    func appendReply(_ message: WatchMessage, in conversation: String) {}   // the reply is read back from the gateway

    func markRead(_ botID: String) {
        readBots.insert(botID)
        rebuildBots()
    }

    // MARK: Questions and approvals (the Hermes HQ plugin's `/watch/asks`, 0.9.105)

    /// The decision on the chat's first waiting approval, sent at once. `choice` is the receipt name the store passes
    /// (`WatchApprovalChoice.receiptName`); one this approval doesn't offer is ignored.
    func approve(_ choice: String, in conversation: String) {
        guard conversation == openConversation, let decision = WatchApprovalChoice(receiptName: choice),
              let index = asks.firstIndex(where: { $0.ask.isApproval && $0.sending == nil && $0.answer == nil }),
              asks[index].message.offers(decision) else { return }
        asks[index].sending = decision
        changed()
        let id = asks[index].ask.id
        Task { await self.post(WatchAsksWire.body(choice: decision), ask: id, in: conversation) }
    }

    /// An answer to the bot's question, sent at once. The card shows it while it goes; false when the question no
    /// longer takes one (answered already, or not one of its answers where only those are allowed).
    func answer(_ option: String, toQuestion messageID: String, in conversation: String) -> Bool {
        guard conversation == openConversation, let index = asks.firstIndex(where: { $0.message.id == messageID }),
              !asks[index].ask.isApproval, asks[index].answer == nil,
              let question = asks[index].message.question, question.accepts(option) else { return false }
        asks[index].answer = option
        changed()
        let id = asks[index].ask.id
        Task { await self.post(WatchAsksWire.body(answer: option), ask: id, in: conversation) }
        return true
    }

    private func resetAsks() {
        asksPoller?.cancel()
        asksPoller = nil
        asks = []
        settledAsks = []
        asksSupported = true
        asksWorking = false
        asksWorkingAt = nil
        asksRead = false
    }

    /// While the chat is open: its questions and approvals at once, then every `askInterval` while a turn runs in it
    /// (the plugin says so in the same answer, or the watch is waiting for a reply), every `asksIdle` otherwise; not at all
    /// while the app is not on screen.
    /// An older plugin's 404 ends it.
    private func startAsks(_ conversation: String) {
        asksPoller?.cancel()
        asksPoller = Task { [weak self] in
            var wait: Duration = .zero
            while !Task.isCancelled {
                if wait > .zero { try? await Task.sleep(for: wait) }
                guard let self, !Task.isCancelled, self.openConversation == conversation, self.asksSupported else { return }
                // While a reply's events are followed, questions and approvals arrive in them (`ask`): no polling.
                if self.isActive(), !self.stream.asksFollowEvents { await self.refreshAsks(conversation) }
                wait = self.stream.asksFollowEvents ? self.asksIdle
                    : self.asksWorking || self.replying.contains(conversation) ? self.askInterval : self.asksIdle
            }
        }
    }

    private func asksRequest(_ path: String, conversation: String, method: String = "GET", body: Data? = nil) -> URLRequest? {
        guard let bot = roster(conversation), let session = bot.session ?? history.session, !session.isEmpty else { return nil }
        return account.request(path, query: WatchAsksWire.query(session: session, bot: bot.profile), method: method, body: body)
    }

    func refreshAsks(_ conversation: String) async {
        guard asksSupported, openConversation == conversation,
              let request = asksRequest(WatchAsksWire.path, conversation: conversation) else { return }
        let listing: WatchAsksWire.Listing
        if let answer = try? await fetch(request) {
            listing = WatchAsksWire.listing(status: answer.1, body: answer.0)
            // A failing read shows no cards and no error on the wrist: leave a trace (a plugin 500 hid cards before).
            if !(200..<300).contains(answer.1) {
                Self.asksLog.error("watch/asks answered \(answer.1, privacy: .public)")
            }
        } else {
            listing = .unavailable
        }
        guard openConversation == conversation else { return }
        switch listing {
        case .unavailable:
            return
        case .unsupported:
            asksSupported = false
            asksWorking = false
            if !asks.isEmpty { asks = []; changed() }
        case .asks(let fresh, let working):
            asksWorking = working
            asksWorkingAt = .now
            take(fresh)
        }
    }

    /// The plugin's list replaces what is shown: new ones come in (with a tap on the wrist), answered ones go. One
    /// being answered from here stays until its answer is back.
    private func take(_ fresh: [WatchAsk]) {
        let listed = Set(fresh.map(\.id))
        var next = asks.filter { listed.contains($0.ask.id) || $0.inFlight }
        var arrived = false
        for ask in fresh where !settledAsks.contains(ask.id) {
            if let index = next.firstIndex(where: { $0.ask.id == ask.id }) {
                if !next[index].inFlight { next[index].ask = ask }
            } else {
                next.append(LiveAsk(ask: ask))
                arrived = true
            }
        }
        let first = !asksRead
        asksRead = true
        guard next != asks else { return }
        asks = next
        if arrived && !first { haptic(.arrived) }
        changed()
    }

    private func post(_ body: Data, ask id: String, in conversation: String) async {
        var outcome = WatchAsksWire.Outcome.failed
        for attempt in 0..<2 {
            guard let request = asksRequest(WatchAsksWire.answerPath(id), conversation: conversation, method: "POST", body: body) else { break }
            var status: Int?
            if let answer = try? await fetch(request) {
                status = answer.1
                outcome = WatchAsksWire.outcome(status: answer.1, body: answer.0)
            }
            guard outcome == .failed, attempt == 0, WatchAsksWire.worthRetrying(status: status) else { break }
            try? await Task.sleep(for: answerRetry)
        }
        settle(id, outcome, in: conversation)
    }

    private func settle(_ id: String, _ outcome: WatchAsksWire.Outcome, in conversation: String) {
        guard openConversation == conversation, let index = asks.firstIndex(where: { $0.ask.id == id }) else { return }
        switch outcome {
        case .resolved:
            settledAsks.insert(id)
            asks[index].done = true
            haptic(.sent)
            changed()
            // The answer's animation plays on the card, then the card goes.
            Task {
                try? await Task.sleep(for: self.answerSettle)
                guard self.openConversation == conversation else { return }
                self.asks.removeAll { $0.ask.id == id }
                self.changed()
            }
        case .gone:
            settledAsks.insert(id)
            asks.remove(at: index)
            echoes.append(WatchMessage(id: "note-" + UUID().uuidString, isUser: false, text: LiveAsk.goneNote, note: true))
            changed()
        case .failed:
            // The card comes back waiting (a new id, so it shows no answer), with a note: tap it again to retry.
            asks[index].answer = nil
            asks[index].sending = nil
            asks[index].attempt += 1
            echoes.append(WatchMessage(id: "note-" + UUID().uuidString, isUser: false,
                                       text: asks[index].ask.isApproval ? LiveAsk.decisionFailedNote : LiveAsk.answerFailedNote, note: true))
            haptic(.failed)
            changed()
        }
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

/// One question or approval on screen, and where its answer is.
nonisolated private struct LiveAsk: Equatable {
    var ask: WatchAsk
    /// Sends that failed: each brings the card back under a new id, waiting again.
    var attempt = 0
    /// A question's answer, on its way or taken.
    var answer: String?
    /// An approval's decision, on its way or taken.
    var sending: WatchApprovalChoice?
    /// Hermes took it: the card goes after the answer's animation.
    var done = false

    var inFlight: Bool { answer != nil || sending != nil || done }

    /// The card; an approval being decided is a short line in its place (the buttons are gone, no second tap).
    var message: WatchMessage {
        if let sending {
            return WatchMessage(id: "ask-\(ask.id)-decision", isUser: false,
                                text: done ? sending.receiptName : sending.receiptName + "…", note: true)
        }
        return ask.message(attempt: attempt, answer: answer)
    }

    static let goneNote = "Already answered, or no longer waiting."
    static let answerFailedNote = "Your answer wasn't sent. Tap it again to retry."
    static let decisionFailedNote = "Your decision wasn't sent. Try again."
}

/// The wrist taps of the live questions and approvals: one came in, an answer was taken, one wasn't.
enum WatchAskHaptic: Equatable, Sendable {
    case arrived, sent, failed

    @MainActor func play() {
        let type: WKHapticType = switch self {
        case .arrived: .notification
        case .sent: .success
        case .failed: .failure
        }
        WKInterfaceDevice.current().play(type)
    }
}
