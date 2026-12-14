import Foundation
import WatchKit

// The watch's client of the Hermes HQ plugin's Watch API v1 (`HermesKit/Watch/WatchEventsWire.swift` is its wire format;
// docs/watch-live.md says how it is used). Three parts:
// - `WatchEventsTransport` and `WatchEventFollower`: the chat's events as a stream (SSE over `URLSession.bytes`), then as
//   long-polls, with reconnects from the last cursor;
// - `WatchCapabilityCache`: what the gateway said it can do, per gateway and bot, kept 10 minutes;
// - an extension of `LiveWatchConversationSource` (the one hook is `reply`): a send over HTTP with a `client_id`, and the
//   answer drawn word by word. Whatever doesn't work (no plugin, another bot, no network) leaves the older path
//   (the iPhone relay, reading the chat every 1.5 s) exactly as it was.

// MARK: Transport

nonisolated struct WatchEventsTransport: Sendable {
    struct Opened: Sendable {
        var status: Int
        var contentType: String?
        /// The body as it arrives, cut into lines.
        var chunks: AsyncThrowingStream<Data, Error>
    }

    /// Opens a request and answers once the headers are in (a stream's body follows in `chunks`).
    var open: @Sendable (URLRequest) async throws -> Opened
    /// A request answered whole (a long-poll, which the gateway holds up to 25 s).
    var poll: @Sendable (URLRequest) async throws -> (Data, Int)

    /// Its own session: the shared one gives a request 25 s in all, a long-poll alone waits that long. Streams and
    /// polls fail at once without a network (the follower falls back), nothing is cached or stored, no redirect.
    nonisolated static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 45        // the gateway pings every 15 s
        configuration.timeoutIntervalForResource = 330      // a stream lives 300 s at most
        configuration.waitsForConnectivity = false
        configuration.httpMaximumConnectionsPerHost = 2
        return URLSession(configuration: configuration, delegate: EventsNoRedirects.shared, delegateQueue: nil)
    }()

    nonisolated static let live = WatchEventsTransport(
        open: { request in
            let (bytes, response) = try await session.bytes(for: request)
            let http = response as? HTTPURLResponse
            let chunks = AsyncThrowingStream<Data, Error> { continuation in
                let reader = Task {
                    do {
                        var line = Data()
                        for try await byte in bytes {
                            line.append(byte)
                            if byte == 0x0A { continuation.yield(line); line.removeAll(keepingCapacity: true) }
                        }
                        if !line.isEmpty { continuation.yield(line) }
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
                continuation.onTermination = { _ in reader.cancel() }
            }
            return Opened(status: http?.statusCode ?? 0, contentType: http?.value(forHTTPHeaderField: "Content-Type"), chunks: chunks)
        },
        poll: { request in
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        })
}

nonisolated private final class EventsNoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    static let shared = EventsNoRedirects()
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

// MARK: Follower

/// A chat's events from a cursor: a stream first, then long-polls, and an error when neither works (the caller then
/// reads the chat as before). A stream that ends or drops is opened again from the last cursor (`Last-Event-ID` and
/// `after=`), so nothing repeats and nothing is lost; a `gap` ends it (the caller reloads the chat and follows again).
nonisolated struct WatchEventFollower: Sendable {
    /// The request for events after a cursor; `stream` asks for SSE, else a long-poll. nil: no credentials.
    typealias MakeRequest = @Sendable (_ after: String?, _ stream: Bool) -> URLRequest?

    struct Follow: Sendable {
        var events: AsyncThrowingStream<WatchEventFrame, Error>
        /// Closes the stream or the poll at once without ending the caller's own task.
        var cancel: @Sendable () -> Void
    }

    var transport: WatchEventsTransport
    var capabilities: WatchCapabilities
    var makeRequest: MakeRequest
    /// The pause before a reconnect (grows with each failure in a row), and how many failures in a row end a mode.
    var retryDelay: Duration = .seconds(1)
    var maxFailures = 3
    /// Long-polls only: the gateway answers 0.25 s after the first event, so a bot that writes all the time would make 3 or
    /// 4 requests a second. A poll that brought events is followed by the next no sooner than this after it began: the
    /// words come in batches, but the radio is not asked for them every 300 ms (only a poll with words is followed by the pause).
    var pollPace: Duration = .seconds(2)

    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var task: Task<Void, Never>?
        func set(_ task: Task<Void, Never>) { lock.withLock { self.task = task } }
        func cancel() { lock.withLock { task }?.cancel() }
    }

    func follow(after cursor: String?) -> Follow {
        let box = Box()
        let events = AsyncThrowingStream<WatchEventFrame, Error> { continuation in
            let task = Task { await self.run(from: cursor, into: continuation) }
            box.set(task)
            continuation.onTermination = { _ in task.cancel() }
        }
        return Follow(events: events, cancel: { box.cancel() })
    }

    private func run(from start: String?, into out: AsyncThrowingStream<WatchEventFrame, Error>.Continuation) async {
        var cursor = start
        var streaming = capabilities.eventsSSE
        var failures = 0
        var delay = retryDelay
        while !Task.isCancelled {
            if streaming {
                guard let request = makeRequest(cursor, true) else { out.finish(throwing: WatchFailure.signInExpired); return }
                do {
                    let opened = try await transport.open(request)
                    guard opened.status == 200 else {
                        if opened.status == 401 || opened.status == 403 { out.finish(throwing: WatchFailure.signInExpired); return }
                        // 429 (too many streams), 5xx, anything else: not a stream today.
                        if capabilities.eventsPoll { streaming = false; failures = 0; continue }
                        out.finish(throwing: WatchFailure.gateway(opened.status)); return
                    }
                    guard (opened.contentType ?? "").lowercased().contains("text/event-stream") else {
                        // A proxy answered with a page, or the route ignored the Accept header.
                        if capabilities.eventsPoll { streaming = false; failures = 0; continue }
                        out.finish(throwing: WatchFailure.unreadable); return
                    }
                    var parser = WatchSSEParser()
                    var alive = false
                    for try await chunk in opened.chunks {
                        for item in parser.feed(chunk) {
                            switch item {
                            case .comment:
                                alive = true
                            case .retry(let ms):
                                delay = .milliseconds(min(max(ms, 500), 10_000))
                            case .message(let message):
                                alive = true
                                if let id = message.id { cursor = id }
                                guard let frame = WatchEventsWire.frame(message) else { continue }
                                out.yield(frame)
                                if case .gap = frame.event { out.finish(); return }
                            }
                        }
                    }
                    failures = alive ? 0 : failures + 1     // closed by the gateway (300 s, a newer stream): open again
                    if alive { try? await Task.sleep(for: .milliseconds(200)) }
                } catch {
                    if Task.isCancelled || error is CancellationError { out.finish(); return }
                    failures += 1
                }
                if Task.isCancelled { out.finish(); return }
                if failures >= maxFailures {
                    if capabilities.eventsPoll { streaming = false; failures = 0; continue }
                    out.finish(throwing: WatchFailure.unreachable); return
                }
                if failures > 0 { try? await Task.sleep(for: delay * failures) }
            } else {
                guard let request = makeRequest(cursor, false) else { out.finish(throwing: WatchFailure.signInExpired); return }
                let began = ContinuousClock.now
                do {
                    let (data, status) = try await transport.poll(request)
                    switch WatchEventsWire.poll(status: status, body: data) {
                    case .signedOut:
                        out.finish(throwing: WatchFailure.signInExpired); return
                    case .refused(let code):
                        // 404/501/503: this gateway doesn't follow events (for this bot); 429 and the rest: try again, then give up.
                        if [404, 501, 503].contains(code) { out.finish(throwing: WatchFailure.gateway(code)); return }
                        failures += 1
                    case .events(let frames, let next, let superseded):
                        for frame in frames {
                            out.yield(frame)
                            if case .gap = frame.event { out.finish(); return }
                        }
                        if let next { cursor = next }
                        failures = superseded && frames.isEmpty ? failures + 1 : 0
                        let spent = ContinuousClock.now - began
                        // Only a poll that brought words is paced: the one that brought `turn.started` is followed at once,
                        // so the first words arrive 0.25 s after they were written.
                        let words = frames.contains { if case .delta = $0.event { true } else { false } }
                        if words, spent < pollPace { try? await Task.sleep(for: pollPace - spent) }
                    }
                } catch {
                    if Task.isCancelled || error is CancellationError { out.finish(); return }
                    failures += 1
                }
                if Task.isCancelled { out.finish(); return }
                if failures >= maxFailures { out.finish(throwing: WatchFailure.unreachable); return }
                if failures > 0 { try? await Task.sleep(for: delay * failures) }
            }
        }
        out.finish()
    }
}

// MARK: Capabilities, remembered

/// What each bot's gateway answered to `GET /capabilities`: the features, or nil for "no such route" (404/501). Kept
/// 10 minutes; an answer that failed is not kept (the next reply asks again).
nonisolated final class WatchCapabilityCache: @unchecked Sendable {
    static let shared = WatchCapabilityCache()

    private let lock = NSLock()
    private var entries: [String: (capabilities: WatchCapabilities?, at: Date)] = [:]
    let lifetime: TimeInterval
    private let now: @Sendable () -> Date

    init(lifetime: TimeInterval = 600, now: @escaping @Sendable () -> Date = { Date() }) {
        self.lifetime = lifetime
        self.now = now
    }

    /// `.some(nil)`: remembered as unsupported. nil: not known (or too old).
    func lookup(_ key: String) -> WatchCapabilities?? {
        lock.withLock {
            guard let entry = entries[key], now().timeIntervalSince(entry.at) < lifetime else { return nil }
            return .some(entry.capabilities)
        }
    }

    func store(_ capabilities: WatchCapabilities?, for key: String) {
        lock.withLock { entries[key] = (capabilities, now()) }
    }

    func removeAll() { lock.withLock { entries = [:] } }
}

// MARK: The source's state for a streamed reply

/// What `LiveWatchConversationSource` keeps for the Watch API: the bubbles of the reply being drawn, and the switches.
@MainActor final class WatchLiveStreamState {
    var transport = WatchEventsTransport.live
    var capabilities = WatchCapabilityCache.shared
    /// Off: the older path always (tests, and a way to compare).
    var enabled = true
    /// The reply's bubbles while its words arrive (and after, until the stored chat has them).
    var messages: [WatchMessage] = []
    /// The reply's events are being followed: questions and approvals come as `ask` events, so they are not polled.
    var asksFollowEvents = false
    /// The app is not on screen: the events are closed, and open again from the cursor when it is back.
    var paused = false
    var cancelCurrent: (@Sendable () -> Void)?
    /// After a turn whose bubbles stayed (the stored chat did not have its answer yet): they go once it has one newer than this.
    var settledBaseline: Int?
    /// The bubble redraws at most this often, and the Markdown part advances at most this often.
    var flushInterval: Duration = .milliseconds(100)
    var commitInterval: Duration = .milliseconds(500)
    /// How often the app's state is looked at while events are followed.
    var activityCheck: Duration = .seconds(2)
    /// Before another try of a send (with the same `client_id`), and the stored chat read again for an answer not in it yet.
    var sendRetryDelay: Duration = .milliseconds(600)
    var storedRetryDelay: Duration = .milliseconds(400)
    var retryDelay: Duration = .seconds(1)
    /// Long-polls bring events at most this often (`WatchEventFollower.pollPace`).
    var pollPace: Duration = .seconds(2)
    /// Counters for tests and the report: requests of the Watch API this source made.
    var sendRequests = 0

    func reset() {
        cancelCurrent?()
        cancelCurrent = nil
        messages = []
        asksFollowEvents = false
        settledBaseline = nil
    }
}

nonisolated struct WatchSendError: Error, Equatable {
    static let words = "Not sent. Couldn't reach the gateway. Try again."
}

/// One streamed reply's drawing: the turn so far and the pace of its redraws.
@MainActor private final class WatchStreamPump {
    let id = String(UUID().uuidString.prefix(8)).lowercased()
    var turn: WatchReplyTurn
    var committed = 0
    var lastFlush: ContinuousClock.Instant?
    var lastCommit: ContinuousClock.Instant?
    var pending: Task<Void, Never>?
    var lastYield = ""
    var refreshingAsks = false

    init(admission: String?) { turn = WatchReplyTurn(admission: admission) }
}

// MARK: The hook into the source

extension LiveWatchConversationSource {
    /// How a reply starts over the Watch API: what the gateway can do for this bot, the send (when the gateway takes it),
    /// and where the events begin.
    struct WatchAPIStart {
        var capabilities: WatchCapabilities?
        /// The message is on its way (HTTP): the iPhone must not send it too.
        var sent = false
        var cursor: String?
        var admission: String?
        /// The send did not go through and may or may not have been admitted: say so, don't send it another way.
        var failed = false

        var follows: Bool { capabilities?.canFollow == true && cursor != nil }
    }

    private func capabilityKey(_ bot: WatchRosterBot) -> String { account.id + "|" + bot.profile }

    private func watchAPI(path: String, bot: WatchRosterBot, query: [URLQueryItem], method: String = "GET", body: Data? = nil,
                      timeout: TimeInterval = 10) async -> (Data, Int)? {
        guard var request = account.request(path, query: query, method: method, body: body) else { return nil }
        request.timeoutInterval = timeout
        return try? await fetch(request)
    }

    /// What this bot's gateway can do over the Watch API; nil: use the older path. Asked once per 10 minutes.
    func capabilities(of bot: WatchRosterBot) async -> WatchCapabilities? {
        guard stream.enabled, !account.overSSH else { return nil }
        if let known = stream.capabilities.lookup(capabilityKey(bot)) { return known }
        guard let answer = await watchAPI(path: WatchEventsWire.capabilitiesPath, bot: bot, query: WatchEventsWire.query(profile: bot.profile)) else { return nil }
        switch WatchEventsWire.capabilities(status: answer.1, body: answer.0) {
        case .supported(let caps):
            stream.capabilities.store(caps, for: capabilityKey(bot))
            return caps
        case .unsupported:
            stream.capabilities.store(nil, for: capabilityKey(bot))
            return nil
        case .unavailable:
            return nil
        }
    }

    /// The first step of a reply: capabilities, then the send over HTTP when the gateway takes it (the same `client_id`
    /// for every try, so a try that only looked lost is not a second message), else the chat's cursor for following a
    /// send through the iPhone. Nothing here throws: whatever fails leaves `sent == false` and the older path.
    func startOverWatchAPI(text: String, bot: WatchRosterBot, session: String) async -> WatchAPIStart {
        var start = WatchAPIStart()
        guard let caps = await capabilities(of: bot) else { return start }
        start.capabilities = caps
        if caps.canSend {
            let clientID = WatchEventsWire.clientID()
            let body = WatchEventsWire.sendBody(clientID: clientID, text: text)
            let query = WatchEventsWire.query(profile: bot.profile)
            var attempts = 0
            while attempts < 3 {
                attempts += 1
                if attempts > 1 { try? await Task.sleep(for: stream.sendRetryDelay * (attempts - 1)) }
                guard !Task.isCancelled else { return start }
                stream.sendRequests += 1
                let answer = await watchAPI(path: WatchEventsWire.messagesPath(session: session), bot: bot, query: query, method: "POST", body: body, timeout: 24)
                let outcome = answer.map { WatchEventsWire.sendOutcome(status: $0.1, body: $0.0) } ?? .retry
                switch outcome {
                case .accepted(let cursor, let admission, _):
                    start.sent = true
                    start.cursor = cursor
                    start.admission = admission
                    return start
                case .unavailable:
                    // Another bot's chat, or an older gateway: remembered, and the iPhone sends.
                    stream.capabilities.store(nil, for: capabilityKey(bot))
                    start.capabilities = nil
                    return start
                case .refused, .signedOut:
                    start.capabilities = nil
                    return start
                case .retry:
                    continue
                }
            }
            start.failed = true
            return start
        }
        if caps.canFollow, let answer = await watchAPI(path: WatchEventsWire.statePath(session: session), bot: bot, query: WatchEventsWire.query(profile: bot.profile)),
           let state = WatchEventsWire.state(status: answer.1, body: answer.0) {
            start.cursor = state.cursor
        }
        return start
    }

    enum FollowEnd { case finished, fallBack }

    /// Draws the bot's answer from the chat's events until the turn is done. `.fallBack`: the events can't be followed
    /// (no stream, no long-poll, the network); the caller reads the chat as before from where it stands.
    func followReply(conversation: String, bot: WatchRosterBot, start: WatchAPIStart, baseline: Int, deadline: ContinuousClock.Instant,
                     continuation: AsyncThrowingStream<String, Error>.Continuation) async -> FollowEnd {
        guard let session = bot.session, let caps = start.capabilities else { return .fallBack }
        let pump = WatchStreamPump(admission: start.admission)
        let account = self.account
        let profile = bot.profile
        let follower = WatchEventFollower(transport: stream.transport, capabilities: caps, makeRequest: { after, streaming in
            let query = WatchEventsWire.query(profile: profile, after: after, wait: streaming ? nil : Int(min(caps.waitMax, 25)))
            guard var request = account.request(WatchEventsWire.eventsPath(session: session), query: query) else { return nil }
            request.timeoutInterval = streaming ? 45 : 35
            if streaming {
                request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
                if let after { request.setValue(after, forHTTPHeaderField: "Last-Event-ID") }
            }
            return request
        }, retryDelay: stream.retryDelay, pollPace: stream.pollPace)
        var cursor = start.cursor
        stream.asksFollowEvents = caps.asksInEvents
        stream.paused = false
        let watcher = Task { @MainActor [weak self] in
            // The app left the screen: the stream is closed (nothing is held open for a wrist that is down); it opens
            // again from the cursor when the app is back (`resumed`, or the state seen here).
            while !Task.isCancelled {
                try? await Task.sleep(for: self?.stream.activityCheck ?? .seconds(2))
                guard let self, !Task.isCancelled else { return }
                if !self.isActive(), !self.stream.paused { self.stream.paused = true; self.stream.cancelCurrent?() }
                else if self.isActive(), self.stream.paused { self.stream.paused = false }
            }
        }
        defer {
            watcher.cancel()
            pump.pending?.cancel()
            stream.cancelCurrent = nil
            stream.asksFollowEvents = false
        }
        outer: while ContinuousClock.now < deadline {
            if Task.isCancelled { continuation.finish(throwing: CancellationError()); return .finished }
            guard openConversation == conversation else { continuation.finish(throwing: CancellationError()); return .finished }
            if stream.paused || !isActive() {
                try? await Task.sleep(for: .milliseconds(250))
                if isActive(), stream.paused, !Task.isCancelled { stream.paused = false }
                continue
            }
            let follow = follower.follow(after: cursor)
            stream.cancelCurrent = follow.cancel
            do {
                for try await frame in follow.events {
                    guard openConversation == conversation else { follow.cancel(); continuation.finish(throwing: CancellationError()); return .finished }
                    if let id = frame.id { cursor = id }
                    switch pump.turn.apply(frame.event) {
                    case .none:
                        break
                    case .text:
                        scheduleFlush(pump, conversation: conversation, continuation: continuation)
                    case .segmentEnded:
                        pump.committed = 0
                        flush(pump, final: true, conversation: conversation, continuation: continuation)
                    case .ask:
                        if !pump.refreshingAsks {
                            pump.refreshingAsks = true
                            Task { await self.refreshAsks(conversation); pump.refreshingAsks = false }
                        }
                    case .done:
                        follow.cancel()
                        flush(pump, final: true, conversation: conversation, continuation: continuation)
                        await settleStoredChat(conversation, baseline: baseline)
                        if !caps.asksInEvents { Task { await self.refreshAsks(conversation) } }
                        continuation.finish()
                        return .finished
                    case .gap(let next):
                        // Frames were missed: the chat's messages and state are read again, then the events go on from the
                        // gap's cursor. The words after a gap are not drawn (the stored answer comes at the end).
                        follow.cancel()
                        pump.pending?.cancel()
                        pump.pending = nil
                        stream.messages = []
                        changed()
                        if let next { cursor = next }
                        if let read = try? await fullPage(conversation), openConversation == conversation {
                            lastProbe = nil
                            lastSignature = read.signature
                            take(read.page, in: conversation)
                        }
                        if let answer = await watchAPI(path: WatchEventsWire.statePath(session: session), bot: bot, query: WatchEventsWire.query(profile: profile)),
                           let state = WatchEventsWire.state(status: answer.1, body: answer.0) {
                            if let fresh = state.cursor { cursor = fresh }
                            if !state.working {
                                await settleStoredChat(conversation, baseline: baseline)
                                continuation.finish()
                                return .finished
                            }
                        }
                        continue outer
                    }
                }
            } catch is CancellationError {
                follow.cancel()
                if Task.isCancelled { continuation.finish(throwing: CancellationError()); return .finished }
            } catch {
                // Neither a stream nor a long-poll works: what is drawn stays until the chat shows its answer, and the
                // chat is read as before.
                follow.cancel()
                pump.pending?.cancel()
                pump.pending = nil
                if pump.turn.hasText { stream.settledBaseline = baseline }
                return .fallBack
            }
            // The events closed without the turn's end: the app left the screen (it goes on from the cursor when back),
            // or the chat was left.
            if Task.isCancelled { continuation.finish(throwing: CancellationError()); return .finished }
            try? await Task.sleep(for: .milliseconds(200))
        }
        pump.pending?.cancel()
        if pump.turn.hasText { stream.settledBaseline = baseline }
        return .fallBack
    }

    // MARK: Drawing

    /// A redraw now when the last one is older than `flushInterval`, else at that time (one pending at most): a word
    /// each 100 ms at most, however fast they arrive.
    private func scheduleFlush(_ pump: WatchStreamPump, conversation: String, continuation: AsyncThrowingStream<String, Error>.Continuation) {
        guard pump.pending == nil else { return }
        let now = ContinuousClock.now
        let due = pump.lastFlush.map { $0 + stream.flushInterval } ?? now
        if due <= now {
            flush(pump, final: false, conversation: conversation, continuation: continuation)
        } else {
            pump.pending = Task { @MainActor [weak self] in
                try? await Task.sleep(until: due, clock: .continuous)
                guard let self, !Task.isCancelled, self.openConversation == conversation else { return }
                pump.pending = nil
                self.flush(pump, final: false, conversation: conversation, continuation: continuation)
            }
        }
    }

    /// The bubbles of the turn so far: finished segments as Markdown, the current one cut into its Markdown part (parsed
    /// at most every `commitInterval`, at a paragraph's end) and its plain tail. `final`: all of it is Markdown.
    private func flush(_ pump: WatchStreamPump, final: Bool, conversation: String, continuation: AsyncThrowingStream<String, Error>.Continuation) {
        pump.pending?.cancel()
        pump.pending = nil
        guard openConversation == conversation else { return }
        let now = ContinuousClock.now
        pump.lastFlush = now
        let advance = final || pump.lastCommit.map { now - $0 >= stream.commitInterval } ?? true
        var bubbles = pump.turn.finished.enumerated().map {
            WatchMessage(id: "stream-\(pump.id)-\($0.offset)", isUser: false, text: $0.element)
        }
        let current = pump.turn.current
        if !current.isEmpty {
            let cut = WatchStreamText.split(current, committed: pump.committed, advance: advance, final: final)
            if advance { pump.lastCommit = now }
            pump.committed = cut.committed
            bubbles.append(WatchMessage(id: "stream-\(pump.id)-\(pump.turn.finished.count)", isUser: false, text: cut.stable,
                                        liveTail: cut.tail.isEmpty ? nil : cut.tail))
        }
        guard bubbles != stream.messages else { return }
        stream.messages = bubbles
        changed()
        // The store hears the first text (it marks the chat as streaming) and the end of each segment; a yield per redraw
        // would make it redraw the chat a second time each time.
        if !current.isEmpty, current != pump.lastYield, final || pump.lastYield.isEmpty { pump.lastYield = current; continuation.yield(current) }
    }

    /// After `turn.done`: the stored chat, read once (again a little later if its answer is not in yet), and the drawn
    /// bubbles let go in the same step, so the answer is never there twice and never missing.
    private func settleStoredChat(_ conversation: String, baseline: Int) async {
        for attempt in 0..<3 {
            if attempt > 0 { try? await Task.sleep(for: stream.storedRetryDelay) }
            guard openConversation == conversation else { return }
            guard let read = try? await fullPage(conversation), openConversation == conversation else { continue }
            lastProbe = nil
            lastSignature = read.signature
            let stored = read.page.messages.contains { !$0.isUser && (WatchHistory.row($0.id) ?? 0) > baseline }
            if stored || attempt == 2 {
                if stored { stream.messages = [] }
                else { stream.settledBaseline = baseline }
                take(read.page, in: conversation)
                changed()
                return
            }
        }
        stream.settledBaseline = baseline
    }

    /// A read of the stored chat that has the answer drops the drawn bubbles (their turn ended without the answer being
    /// stored yet, or the events failed): called by `take`.
    func dropStreamedBubbles(whenStoredIn messages: [WatchMessage]) -> Bool {
        guard let baseline = stream.settledBaseline, !stream.messages.isEmpty else { return false }
        guard messages.contains(where: { !$0.isUser && (WatchHistory.row($0.id) ?? 0) > baseline }) else { return false }
        stream.messages = []
        stream.settledBaseline = nil
        return true
    }
}
