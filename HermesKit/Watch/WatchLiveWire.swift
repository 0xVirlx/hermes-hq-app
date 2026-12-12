import Foundation

// The gateway's HTTP answers as the watch reads them. Over HTTP only: a normal watchOS app can't open a WebSocket on a
// real watch (TN3135: URLSessionWebSocketTask is low-level networking there), and the dashboard gateway the iPhone
// signs in to sends prompts and streams replies only over its WebSocket (`/api/ws`, hermes_cli/web_routers/chat_ws.py).
// Reads used here (hermes-agent v0.23.1):
//   GET /api/auth/me                                   — is the session still good (hermes_cli/dashboard_auth)
//   GET /api/sessions/{id}/messages?profile=&order=latest&limit=&offset=
//                                                      — a page of a chat, newest first by offset, oldest-first rows
//                                                        (hermes_cli/web_routers/sessions.py `get_session_messages`)
//   GET /api/plugins/hermes-hq-push/sessions/working, /serve/working
//                                                      — chats with a turn running (hermes-hq-push plugin, optional)
// Foundation only, no transport: the watch app's `LiveWatchConversationSource` makes the requests.

nonisolated enum WatchFailure: Error, Equatable, Sendable {
    /// No answer at all (offline, DNS, timeout, refused): the unreachable screen.
    case unreachable
    /// Hermes itself refused the saved session (401/403 with Hermes's JSON), or a Nous token expired: the iPhone has to
    /// sign in or renew, then hand the watch the new session.
    case signInExpired
    /// The gateway answered with something else.
    case gateway(Int)
    /// The answer wasn't what this build reads.
    case unreadable
}

nonisolated enum WatchWire {
    static let pageSize = 30

    /// A transport error as one of the screens the watch has.
    static func failure(_ error: Error) -> WatchFailure {
        (error as? WatchFailure) ?? .unreachable
    }

    /// nil for a success. A 401/403 is about the session only when Hermes wrote it (`GatewayRefusal`): a proxy's or
    /// Cloudflare's refusal means the gateway is out of reach, not signed out.
    static func failure(status: Int, body: Data) -> WatchFailure? {
        if (200..<300).contains(status) { return nil }
        if [401, 403].contains(status) { return GatewayRefusal.isHermes(body) ? .signInExpired : .unreachable }
        if (300..<400).contains(status) { return .unreachable }   // a Cloudflare Access sign-in page and the like
        if [502, 503, 504].contains(status) { return .unreachable }
        return .gateway(status)
    }

    static func messagesQuery(profile: String, offset: Int, limit: Int = pageSize) -> [URLQueryItem] {
        [URLQueryItem(name: "profile", value: profile), URLQueryItem(name: "order", value: "latest"),
         URLQueryItem(name: "limit", value: String(limit)), URLQueryItem(name: "offset", value: String(offset)),
         URLQueryItem(name: "inline_images", value: "false")]
    }

    /// One page of `GET /api/sessions/{id}/messages`.
    static func page(_ data: Data) throws -> WatchHistoryPage {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rows = object["messages"] as? [[String: Any]] else { throw WatchFailure.unreadable }
        let pagination = object["pagination"] as? [String: Any]
        let returned = (pagination?["returned"] as? Int) ?? rows.count
        let messages = rows.compactMap(message)
        return WatchHistoryPage(messages: messages, rows: returned, session: object["session_id"] as? String,
                                rowIDs: rows.compactMap(rowID))
    }

    /// A stored row as the watch shows it: the person's and the bot's words. Tool calls, tool results, system rows and an
    /// assistant row with no words (a step that only called a tool) are left out.
    static func message(_ row: [String: Any]) -> WatchMessage? {
        guard let role = row["role"] as? String, role == "user" || role == "assistant" else { return nil }
        let text = self.text(row["content"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let id = rowID(row) else { return nil }
        if role == "user", row["display_kind"] == nil, text.hasPrefix("[System:") { return nil }
        return WatchMessage(id: "row-\(id)", isUser: role == "user", text: text)
    }

    static func rowID(_ row: [String: Any]) -> Int? {
        if let id = row["id"] as? Int { return id }
        if let id = row["row_id"] as? Int { return id }
        if let id = row["id"] as? String { return Int(id) }
        return nil
    }

    /// `content` is a string, or a list of parts of which the text parts count.
    static func text(_ content: Any?) -> String {
        if let text = content as? String { return text }
        guard let parts = content as? [[String: Any]] else { return "" }
        return parts.compactMap { part in
            guard (part["type"] as? String ?? "text") == "text" else { return nil }
            return part["text"] as? String
        }.joined(separator: "\n")
    }

    /// Is a turn running in this chat? nil when the answer doesn't say (no plugin, another shape).
    static func working(_ data: Data, profile: String, sessions: Set<String>) -> Bool? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rows = object["sessions"] as? [[String: Any]] else { return nil }
        return rows.contains { row in
            guard let id = row["id"] as? String, sessions.contains(id) else { return false }
            return (row["profile"] as? String).map { $0 == profile } ?? true
        }
    }
}

nonisolated struct WatchHistoryPage: Equatable, Sendable {
    /// Oldest first, display rows only.
    var messages: [WatchMessage]
    /// Stored rows the page covered (tool rows included): the next older page starts this many rows further back.
    var rows: Int
    /// The id the gateway resolved (the compression tip).
    var session: String?
    /// Every stored row's id on the page, tool rows included. Ids grow with time but are shared by all of a bot's chats.
    var rowIDs: [Int] = []
}

/// The messages of the one chat on screen: the newest page first, older pages on demand, never more than `cap`.
nonisolated struct WatchHistory: Equatable, Sendable {
    static let cap = 200
    static let cappedNote = "Showing the latest 200 messages. Older ones are on your iPhone."

    private(set) var messages: [WatchMessage] = []
    /// Stored rows read so far counted from the newest: the offset of the next older page.
    private(set) var rowsRead = 0
    /// The gateway has nothing older.
    private(set) var reachedStart = false
    /// The cap was reached: older messages stay on the iPhone.
    private(set) var capped = false
    private(set) var newestRow: Int?
    /// The chat's id as the gateway resolved it (the compression tip).
    private(set) var session: String?
    var loaded = false

    /// `WatchWire.message` ids are "row-" + the stored row's id.
    static func row(_ id: String) -> Int? { id.hasPrefix("row-") ? Int(id.dropFirst(4)) : nil }

    var canLoadOlder: Bool { loaded && !reachedStart && !capped }

    /// The newest page (first open, or a refresh while open). New rows since the last read move the older pages' offset.
    mutating func takeLatest(_ page: WatchHistoryPage, limit: Int = WatchWire.pageSize) {
        let newer = newestRow.map { before in page.rowIDs.filter { $0 > before }.count } ?? 0
        if !loaded || (newer >= limit && newer == page.rows) {
            // First read, or more new rows than one page holds: start again from the newest page.
            messages = page.messages
            rowsRead = page.rows
            reachedStart = page.rows < limit
            capped = false
            loaded = true
        } else {
            // The newer rows now sit in front of the old offset.
            rowsRead += newer
            let known = Set(messages.map(\.id))
            let fresh = page.messages.filter { !known.contains($0.id) }
            messages = merge(messages, page.messages, fresh: fresh)
        }
        if let newest = page.rowIDs.max() { newestRow = max(newestRow ?? newest, newest) }
        if let id = page.session { session = id }
        enforceCap()
    }

    /// An older page, put above what is shown. Rows already shown (the offset moved under us) are not repeated.
    mutating func takeOlder(_ page: WatchHistoryPage, limit: Int = WatchWire.pageSize) {
        let known = Set(messages.map(\.id))
        let older = page.messages.filter { !known.contains($0.id) }
        rowsRead += page.rows
        if page.rows < limit { reachedStart = true }
        messages = older + messages
        enforceCap()
    }

    /// The newest page's rows replace their own earlier copies (an edit) and new ones go at the end.
    private func merge(_ current: [WatchMessage], _ latest: [WatchMessage], fresh: [WatchMessage]) -> [WatchMessage] {
        let byID = Dictionary(latest.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        return current.map { byID[$0.id] ?? $0 } + fresh
    }

    /// Over the cap the oldest go; at the cap with more on the gateway, nothing older is asked for.
    private mutating func enforceCap() {
        if messages.count > Self.cap {
            messages.removeFirst(messages.count - Self.cap)
            capped = true
        } else if messages.count == Self.cap && !reachedStart {
            capped = true
        }
    }
}
