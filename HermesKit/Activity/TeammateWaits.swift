// Waiting on teammates (Hermes 0.23.3+, `bot_delivery.list`, `apps/desktop/src/plugins/hermes-bots/teammate-waits.tsx`):
// read-only strip above a bot's Bot Chat composer listing every `message_agent` delivery from that bot that has not
// settled yet. Never resends automatically; `unknown_outcome` tells the user to open the teammate's chat first.

import Foundation

nonisolated enum BotDeliveryState: String, Sendable, Equatable, Codable {
    case queued
    case claimed
    case working
    case waitingOnYou = "waiting_on_you"
    case failed
}

nonisolated struct BotDeliveryRow: Sendable, Equatable, Identifiable {
    var deliveryId: String
    var target: String
    var targetHandle: String
    var state: BotDeliveryState
    /// Receipt's last write time (epoch seconds).
    var since: Double
    var preview: String
    /// Set for `.waitingOnYou` (e.g. `"clarify"` or `"approval"`).
    var waitingOn: String?
    /// Typed failure code for `.failed` (e.g. `"unknown_outcome"`, `"runtime_offline"`).
    var reason: String?
    var error: String?

    /// Receipts untouched for 24 h are treated as stale/abandoned (matching the gateway's 24 h failure window) so
    /// orphaned `claimed` / `queued` files from older runs never pin the Activity shelf or spin forever.
    static let staleAfterSeconds: Double = 24 * 3600

    var id: String { deliveryId }
    var isWaitingOnYou: Bool { state == .waitingOnYou }
    var isCancelled: Bool { state == .failed && reason == "cancelled" }
    var isFailed: Bool { state == .failed && !isCancelled }
    var isUnknownOutcome: Bool { state == .failed && reason == "unknown_outcome" }
    /// Waiting on your answer/approval or a real failure (user-cancelled runs do not scream attention).
    var needsAttention: Bool { isWaitingOnYou || isFailed }
    var isActive: Bool { state == .queued || state == .claimed || state == .working }
    /// Only `.working` has an active running turn on the teammate; `.queued` and `.claimed` should not spin the pill.
    var isWorking: Bool { state == .working }

    func isStale(now: Double) -> Bool {
        since > 0 && (now - since) >= Self.staleAfterSeconds
    }

    init(deliveryId: String, target: String, targetHandle: String, state: BotDeliveryState, since: Double,
         preview: String, waitingOn: String? = nil, reason: String? = nil, error: String? = nil) {
        self.deliveryId = deliveryId
        self.target = target
        self.targetHandle = targetHandle
        self.state = state
        self.since = since
        self.preview = preview
        self.waitingOn = waitingOn
        self.reason = reason
        self.error = error
    }

    init?(json: JSONValue) {
        guard let deliveryId = json["delivery_id"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !deliveryId.isEmpty,
              let target = json["target"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !target.isEmpty,
              let rawState = json["state"]?.string,
              let state = BotDeliveryState(rawValue: rawState) else { return nil }
        let handle = json["target_handle"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let since = json["since"]?.double ?? 0
        let preview = json["preview"]?.string ?? ""
        self.init(
            deliveryId: deliveryId,
            target: target,
            targetHandle: handle.isEmpty ? target : handle,
            state: state,
            since: since.isFinite ? since : 0,
            preview: preview,
            waitingOn: json["waiting_on"]?.string,
            reason: json["reason"]?.string,
            error: json["error"]?.string
        )
    }

    /// Plain words for a failed row's typed reason (`teammate-waits.tsx::failureReasonText`).
    var failureReasonText: String {
        if let reason, reason != "unknown", let words = Self.reasonWords[reason] {
            return words
        }
        let trimmed = error?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "Unknown error" : trimmed
    }

    var statusLine: String {
        switch state {
        case .queued:
            return "Queued"
        case .claimed:
            return "Picked up"
        case .working:
            return "Working"
        case .waitingOnYou:
            return waitingOn == "clarify"
                ? "Waiting on you — answer question"
                : "Waiting on you — approve or deny"
        case .failed:
            if isCancelled { return "Cancelled" }
            return isUnknownOutcome ? "Outcome unknown" : "Failed: \(failureReasonText)"
        }
    }

    static func fallbackDisplayName(for target: String) -> String {
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "default" { return "Hermes" }
        return RosterRules.titleCase(trimmed)
    }

    static let neverResentNotice = "Items here are never resent automatically. Outcome unknown means the teammate may already have acted — open its chat before asking again."

    static let reasonWords: [String: String] = [
        "provider_auth_or_access": "Model provider rejected the key",
        "provider_quota_limit": "Provider is out of credits",
        "provider_rate_limit": "Provider rate limit",
        "provider_server_error": "Provider couldn’t be reached",
        "missing_config": "No model configured",
        "model_unavailable": "Model unavailable",
        "context_overflow": "Context limit reached",
        "runtime_offline": "Teammate offline",
        "queued_expired": "Never picked up",
        "delivery_timeout": "Timed out",
        "agent_blocked": "Blocked",
        "cancelled": "Cancelled",
        "unknown_outcome": "Outcome unknown",
    ]

    /// Compact elapsed age ("<1m", "5m", "2h", "3d").
    static func compactAge(since: Double, now: Double) -> String {
        guard since > 0, now >= since else { return "<1m" }
        let seconds = Int(now - since)
        if seconds < 60 { return "<1m" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        if hours < 48 { return "\(hours)h" }
        return "\(hours / 24)d"
    }
}

/// Truthful summary of visible teammate deliveries for the Activity shelf pill and overview row.
/// Distinguishes `waiting_on_you` ("Teammate needs you"), real failures ("Teammate failed"),
/// cancelled runs ("Teammate cancelled"), and active work so failed/cancelled deliveries never
/// falsely claim a teammate is waiting on your answer.
nonisolated struct TeammateWaitsSummary: Sendable, Equatable {
    let total: Int
    let waitingCount: Int
    let failedCount: Int
    let cancelledCount: Int
    let workingCount: Int

    init(_ rows: [BotDeliveryRow]) {
        total = rows.count
        waitingCount = rows.filter(\.isWaitingOnYou).count
        failedCount = rows.filter(\.isFailed).count
        cancelledCount = rows.filter(\.isCancelled).count
        workingCount = rows.filter(\.isWorking).count
    }

    var needsAttention: Bool { waitingCount > 0 || failedCount > 0 }
    var isWorking: Bool { workingCount > 0 }

    var pillWords: String {
        if waitingCount > 0 {
            return waitingCount == 1 ? "Teammate needs you" : "\(waitingCount) teammates need you"
        }
        if failedCount > 0 {
            return failedCount == 1 ? "Teammate failed" : "\(failedCount) teammates failed"
        }
        if cancelledCount == total && total > 0 {
            return total == 1 ? "Teammate cancelled" : "\(total) teammates cancelled"
        }
        return "\(total) \(total == 1 ? "teammate" : "teammates")"
    }

    var overviewValue: String {
        if waitingCount > 0 {
            return waitingCount == 1 ? "1 needs you" : "\(waitingCount) need you"
        }
        if failedCount > 0 {
            return "\(failedCount) failed"
        }
        if cancelledCount == total && total > 0 {
            return "\(total) cancelled"
        }
        if workingCount > 0 {
            return "\(workingCount) working"
        }
        return "\(total) waiting"
    }

    var accessibilityWords: String {
        if waitingCount > 0 || failedCount > 0 || (cancelledCount == total && total > 0) {
            return pillWords
        }
        return "Waiting on \(total) \(total == 1 ? "teammate" : "teammates")"
    }
}

/// A bounded, per-delivery register: unrelated dismissals are joined, not replaced by a whole-key timestamp.
nonisolated enum TeammateDismissals {
    static let prefix = "hermes.teammate-waits.dismissed.v2|"
    struct Record: Equatable {
        var state: String
        var at: Double
    }

    static func decode(_ raw: Any?) -> [String: Record] {
        guard let raw = raw as? [String: [String: Any]] else { return [:] }
        var records: [String: Record] = [:]
        for (id, entry) in raw where !id.isEmpty {
            guard let state = entry["state"] as? String, BotDeliveryState(rawValue: state) != nil,
                  let at = entry["at"] as? Double, at.isFinite else { continue }
            records[id] = Record(state: state, at: at)
        }
        return trimmed(records)
    }

    static func trimmed(_ records: [String: Record]) -> [String: Record] {
        Dictionary(uniqueKeysWithValues: records.sorted {
            $0.value.at == $1.value.at ? $0.key < $1.key : $0.value.at > $1.value.at
        }.prefix(256).map { ($0.key, $0.value) })
    }

    static func encode(_ records: [String: Record]) -> [String: [String: Any]] {
        records.mapValues { ["state": $0.state, "at": $0.at] }
    }

    static func joined(_ lhs: [String: Record], _ rhs: [String: Record]) -> [String: Record] {
        trimmed(lhs.merging(rhs) { a, b in
            // Stable ties make both devices converge even when dismissals share a timestamp.
            if a.at == b.at { return a.state < b.state ? b : a }
            return a.at > b.at ? a : b
        })
    }
}

/// Dismissals belong to a gateway, not a bot or this device. A different receipt state still resurfaces.
@MainActor final class TeammateWaitsStore {
    static let didChange = Notification.Name("TeammateWaitsStore.didChange")
    static let refreshRequested = Notification.Name("TeammateWaitsStore.refreshRequested")

    static func requestRefresh(accountId: String) {
        NotificationCenter.default.post(name: refreshRequested, object: nil, userInfo: ["accountId": accountId])
    }
    private static var stores: [String: TeammateWaitsStore] = [:]
    static func of(accountId: String) -> TeammateWaitsStore {
        if let store = stores[accountId] { return store }
        let store = TeammateWaitsStore(accountId: accountId)
        stores[accountId] = store
        return store
    }

    private static let legacyKey = "hermes.teammate-waits.dismissed"
    private static let stateKey = "hermes.teammate-waits.dismissed.v2"
    let accountId: String
    private let defaults: UserDefaults
    private let storageKey: String
    private var records: [String: TeammateDismissals.Record] = [:]
    private var legacy: [String: TeammateDismissals.Record] = [:]
    private var observer: NSObjectProtocol?
    var dismissed: Set<String> { Set(records.keys) }

    init(accountId: String = "", defaults: UserDefaults = .standard) {
        self.accountId = accountId
        self.defaults = defaults
        storageKey = accountId.isEmpty ? Self.stateKey : TeammateDismissals.prefix + accountId
        records = TeammateDismissals.decode(defaults.object(forKey: storageKey))
        legacy = TeammateDismissals.decode(defaults.object(forKey: Self.stateKey))
        if let dict = defaults.dictionary(forKey: Self.legacyKey) as? [String: Double] {
            for (id, at) in dict where !id.isEmpty && at.isFinite && legacy[id] == nil {
                legacy[id] = .init(state: BotDeliveryState.failed.rawValue, at: at)
            }
        } else if let ids = defaults.stringArray(forKey: Self.legacyKey) {
            let now = Date().timeIntervalSince1970
            for (index, id) in ids.enumerated() where !id.isEmpty && legacy[id] == nil {
                legacy[id] = .init(state: BotDeliveryState.failed.rawValue, at: now - Double(ids.count - index))
            }
        }
        if accountId.isEmpty { records = TeammateDismissals.joined(records, legacy) }
        observer = NotificationCenter.default.addObserver(forName: SettingsSync.didApply, object: defaults, queue: .main) { [weak self] note in
            let keys = note.userInfo?["keys"] as? [String] ?? []
            MainActor.assumeIsolated {
                guard let self, keys.contains(self.storageKey) else { return }
                self.reloadStored()
            }
        }
    }

    isolated deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    func reloadStored() {
        let next = TeammateDismissals.decode(defaults.object(forKey: storageKey))
        guard next != records else { return }
        records = next
        changed()
    }

    private func changed(local: Bool = false) {
        NotificationCenter.default.post(name: Self.didChange, object: self,
                                        userInfo: ["accountId": accountId, "local": local])
    }

    func dismiss(_ deliveryId: String, state: BotDeliveryState = .failed, now: Double = Date().timeIntervalSince1970) {
        guard !deliveryId.isEmpty, now.isFinite, records[deliveryId]?.state != state.rawValue else { return }
        records[deliveryId] = .init(state: state.rawValue, at: max(now, (records[deliveryId]?.at ?? 0).nextUp))
        trimAndSave()
    }

    func dismissAll(_ rows: [BotDeliveryRow], now: Double = Date().timeIntervalSince1970) {
        guard now.isFinite else { return }
        var changed = false
        for row in rows where !row.deliveryId.isEmpty && records[row.deliveryId]?.state != row.state.rawValue {
            records[row.deliveryId] = .init(state: row.state.rawValue, at: max(now, (records[row.deliveryId]?.at ?? 0).nextUp))
            changed = true
        }
        if changed { trimAndSave() }
    }

    func migrateLegacy(_ rows: [BotDeliveryRow]) {
        // Old keys had no account. Migrate only IDs actually returned by this gateway, never the entire global map.
        var changed = false
        for row in rows where records[row.deliveryId] == nil {
            if let old = legacy[row.deliveryId] {
                records[row.deliveryId] = old
                changed = true
            }
        }
        if changed {
            let next = TeammateDismissals.trimmed(records)
            if TeammateDismissals.decode(defaults.object(forKey: storageKey)) != next { trimAndSave() }
            else { records = next }
        }
    }

    func isDismissed(_ row: BotDeliveryRow) -> Bool {
        records[row.deliveryId]?.state == row.state.rawValue
    }

    func visible(_ rows: [BotDeliveryRow], now: Double = Date().timeIntervalSince1970) -> [BotDeliveryRow] {
        rows.filter { !$0.isStale(now: now) && !isDismissed($0) }
    }

    private func trimAndSave() {
        records = TeammateDismissals.trimmed(records)
        defaults.set(TeammateDismissals.encode(records), forKey: storageKey)
        changed(local: true)
    }
}

nonisolated enum TeammateWaitsAPI {
    /// Result of polling `bot_delivery.list` for a sender bot profile.
    enum Outcome: Sendable, Equatable {
        case rows([BotDeliveryRow])
        /// The gateway does not implement `bot_delivery.list` (`-32601`): stop polling this session.
        case unsupported
    }

    static func list(client: any GatewayClient, profile: String?) async throws -> Outcome {
        let trimmed = profile?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let params: JSONValue = trimmed.isEmpty ? .object([:]) : .object(["profile": .string(trimmed)])
        do {
            let result = try await client.call("bot_delivery.list", params, timeout: .seconds(10))
            let rows = (result["deliveries"]?.array ?? []).compactMap(BotDeliveryRow.init(json:))
            return .rows(rows)
        } catch let error as RPCError where error.code == -32601 {
            return .unsupported
        }
    }
}