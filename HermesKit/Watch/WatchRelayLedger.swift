import Foundation

// #1149: the iPhone answers a message the watch relays only after it has sent it (`AskBotIntent.send`). When that takes
// longer than the watch waits, the watch says "Not sent" although the message went, and a second try would send it again.
// Each relayed message carries an id; the iPhone keeps the ids it has seen for a while: an id that is being sent waits for
// the same outcome, one that was sent gets its outcome again, neither sends a second time. A message without an id (an older
// watch) is always sent. Pure and Foundation-only; compiled into the iPhone app, the watch app and the tests.

nonisolated struct WatchRelayLedger: Sendable {
    /// How long an outcome is kept; far longer than the watch waits for an answer.
    static let keep: TimeInterval = 300
    static let maxEntries = 64

    /// What `begin` says about an id.
    enum Start: Equatable, Sendable {
        /// Never seen: send it, then `finish` it.
        case send
        /// Being sent right now: wait for its outcome (`finish` tells it).
        case wait
        /// Sent before: this is its outcome (the iPhone's words on a failure, nil on success).
        case answered(error: String?)
    }

    private enum Entry: Sendable { case sending(Date), done(Date, String?) }
    private var entries: [String: Entry] = [:]

    mutating func begin(id: String?, now: Date) -> Start {
        guard let id else { return .send }
        prune(now: now)
        switch entries[id] {
        case .sending: return .wait
        case .done(_, let error): return .answered(error: error)
        case nil:
            entries[id] = .sending(now)
            return .send
        }
    }

    /// The outcome of a send that `begin` said to send. A failure is forgotten at once: sending again is what the person wants then.
    mutating func finish(id: String?, error: String?, now: Date) {
        guard let id else { return }
        if error == nil { entries[id] = .done(now, nil) } else { entries[id] = nil }
    }

    private mutating func prune(now: Date) {
        entries = entries.filter { _, entry in
            switch entry {
            case .sending(let at), .done(let at, _): now.timeIntervalSince(at) < Self.keep
            }
        }
        if entries.count >= Self.maxEntries {
            let oldest = entries.min { lhs, rhs in Self.date(lhs.value) < Self.date(rhs.value) }?.key
            if let oldest { entries[oldest] = nil }
        }
    }

    private static func date(_ entry: Entry) -> Date {
        switch entry { case .sending(let at), .done(let at, _): at }
    }
}
