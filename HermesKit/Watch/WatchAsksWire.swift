import Foundation

/// A question the bot asks (Hermes `clarify`) or a command it wants approved, waiting in a chat: read from the Hermes HQ
/// plugin (0.9.105, `GET /api/plugins/hermes-hq-push/watch/asks`) and answered there
/// (`POST /api/plugins/hermes-hq-push/watch/asks/{id}`). The plugin answers through Hermes's own answer path, the one the
/// iPhone's socket uses, so the card goes from the iPhone too (docs/watch-live.md, "Questions and approvals").
nonisolated struct WatchAsk: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// `options` may be empty (an open question); `allowsCustom`: the person may answer in their own words.
        case question(options: [String], allowsCustom: Bool)
        /// The decisions Hermes offers for this command, in the iPhone's order. Only Reject when the command is too
        /// long to show whole on the watch (`whole` false).
        case approval(command: String, choices: [WatchApprovalChoice], whole: Bool)
    }

    /// The gateway's own id for it (Hermes's prompt id).
    let id: String
    /// The question, or why the command needs approval.
    var text: String
    var kind: Kind

    var isApproval: Bool { if case .approval = kind { true } else { false } }

    /// As the chat shows it: the question card, or the approval card (`approval`, `command`). `answer` is the answer
    /// being sent for a question. `attempt` gives a card that comes back after a failed send a new id, so it shows
    /// waiting again instead of keeping the answer it had on screen.
    func message(attempt: Int = 0, answer: String? = nil) -> WatchMessage {
        let messageID = attempt == 0 ? "ask-\(id)" : "ask-\(id)-\(attempt)"
        switch kind {
        case .question(let options, let allowsCustom):
            return WatchMessage(id: messageID, isUser: false, text: text,
                                question: WatchQuestion(options: options, allowsCustom: allowsCustom, answer: answer), askID: id)
        case .approval(let command, let choices, _):
            return WatchMessage(id: messageID, isUser: false, text: text.isEmpty ? "Run this command?" : text, approval: true,
                                command: command, askID: id, approvalChoices: choices)
        }
    }
}

nonisolated enum WatchAsksWire {
    static let path = "/api/plugins/hermes-hq-push/watch/asks"
    static func answerPath(_ id: String) -> String {
        path + "/" + (id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? id)
    }

    /// `bot`, not `profile`: Hermes sends a plugin request whose `?profile=` names another bot to that bot's own plugin
    /// host, where no chat runs; `bot` keeps it in the gateway that runs every bot's chats.
    static func query(session: String, bot: String) -> [URLQueryItem] {
        [URLQueryItem(name: "session", value: session), URLQueryItem(name: "bot", value: bot)]
    }

    /// What `GET /watch/asks` said.
    enum Listing: Equatable, Sendable {
        /// The questions and approvals waiting, oldest first; `working`: a turn runs in the chat.
        case asks([WatchAsk], working: Bool)
        /// A plugin without these routes (older than 0.9.105), or a Hermes it can't answer on: no cards, as before.
        case unsupported
        /// No usable answer this time (offline, signed out, a gateway error): keep what is on screen.
        case unavailable
    }

    static func listing(status: Int, body: Data) -> Listing {
        let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let error = object?["error"] as? String
        // FastAPI's own 404 ({"detail": "Not Found"}) is a plugin without the route; the plugin's own 404 is a chat it
        // doesn't know, which has nothing waiting.
        if status == 404 { return error == nil ? .unsupported : .asks([], working: false) }
        if status == 501 { return .unsupported }
        guard (200..<300).contains(status), let object, let rows = object["asks"] as? [[String: Any]] else { return .unavailable }
        return .asks(rows.compactMap(ask), working: object["working"] as? Bool ?? false)
    }

    /// One row; nil for one this build doesn't know (a newer kind, a malformed row), which is left out.
    static func ask(_ row: [String: Any]) -> WatchAsk? {
        guard let id = row["id"] as? String, !id.isEmpty else { return nil }
        switch row["kind"] as? String {
        case "question":
            guard let question = row["question"] as? String else { return nil }
            let options = (row["choices"] as? [String] ?? []).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            return WatchAsk(id: id, text: question, kind: .question(options: options, allowsCustom: row["allows_text"] as? Bool ?? true))
        case "approval":
            let choices = (row["choices"] as? [String] ?? []).compactMap(choice)
            guard !choices.isEmpty else { return nil }
            return WatchAsk(id: id, text: row["description"] as? String ?? "",
                            kind: .approval(command: row["command"] as? String ?? "", choices: choices,
                                            whole: row["whole_command"] as? Bool ?? true))
        default:
            return nil
        }
    }

    /// Hermes's names for the decisions (`once`, `session`, `always`, `deny`).
    static func choice(_ wire: String) -> WatchApprovalChoice? {
        switch wire {
        case "once": .runOnce
        case "session": .allowForChat
        case "always": .alwaysAllow
        case "deny": .reject
        default: nil
        }
    }

    static func wire(_ choice: WatchApprovalChoice) -> String {
        switch choice {
        case .runOnce: "once"
        case .allowForChat: "session"
        case .alwaysAllow: "always"
        case .reject: "deny"
        }
    }

    static func body(answer: String) -> Data {
        (try? JSONSerialization.data(withJSONObject: ["answer": answer], options: [.sortedKeys])) ?? Data()
    }

    static func body(choice: WatchApprovalChoice) -> Data {
        (try? JSONSerialization.data(withJSONObject: ["choice": wire(choice)], options: [.sortedKeys])) ?? Data()
    }

    /// What `POST /watch/asks/{id}` did.
    enum Outcome: Equatable, Sendable {
        /// Hermes took it (also the same answer again after a lost reply).
        case resolved
        /// It isn't waiting any more: answered on the iPhone, timed out, or the turn ended (410, or 409 for one
        /// answered otherwise meanwhile). The card goes.
        case gone
        /// Not taken: say so and offer the card again.
        case failed
    }

    static func outcome(status: Int, body: Data) -> Outcome {
        if [409, 410].contains(status) { return .gone }
        guard (200..<300).contains(status),
              let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              object["ok"] as? Bool == true else { return .failed }
        return .resolved
    }

    /// Worth sending again at once: no answer at all, or the gateway out of reach for a moment. The plugin takes the
    /// same answer twice as one.
    static func worthRetrying(status: Int?) -> Bool {
        guard let status else { return true }
        return [0, 502, 503, 504].contains(status)
    }
}

extension WatchApprovalChoice {
    /// The choice a receipt name stands for (`WatchStore.approve` passes the receipt name).
    nonisolated init?(receiptName: String) {
        guard let found = Self.allCases.first(where: { $0.receiptName == receiptName || $0.rawValue == receiptName }) else { return nil }
        self = found
    }
}

extension WatchMessage {
    /// Whether this approval takes `choice`: a live one only the decisions Hermes offers, the demo's all of them.
    nonisolated func offers(_ choice: WatchApprovalChoice) -> Bool { approvalChoices?.contains(choice) ?? true }
    /// Allow for This Chat or Always Allow is on offer (the "More…" button).
    nonisolated var offersMore: Bool { offers(.allowForChat) || offers(.alwaysAllow) }
}
