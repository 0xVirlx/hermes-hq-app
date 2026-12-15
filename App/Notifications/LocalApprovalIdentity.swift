import Foundation

/// Notification-side capability snapshot. Transport IDs are deliberately not identity.
nonisolated struct LocalApprovalIdentity: Equatable, Sendable {
    let request: String
    let digest: String
    let expiresAt: Double
    let owner: String
    let accountId: String
    let runtime: String
    let stored: String
    let profile: String
    let generation: String

    init?(info: [AnyHashable: Any], now: Date = Date()) {
        guard let request = info["request"] as? String, PushPolicy.validRequest(request),
              let digest = info["approvalDigest"] as? String, digest.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil,
              let expiresAt = (info["expiresAt"] as? String).flatMap(Double.init) ?? (info["expiresAt"] as? NSNumber)?.doubleValue, expiresAt.isFinite,
              expiresAt > now.timeIntervalSince1970,
              let owner = info["account"] as? String, !owner.isEmpty,
              let accountId = info["gatewayAccountId"] as? String, !accountId.isEmpty,
              let runtime = info["runtime"] as? String, NotificationRules.valid(runtime),
              let stored = info["stored"] as? String, NotificationRules.valid(stored),
              let profile = info["profile"] as? String, !profile.isEmpty,
              let generation = info["loginGeneration"] as? String, !generation.isEmpty else { return nil }
        self.request = request; self.digest = digest; self.expiresAt = expiresAt
        self.owner = owner; self.accountId = accountId; self.runtime = runtime
        self.stored = stored; self.profile = profile; self.generation = generation
    }

    @MainActor static func fields(params: JSONValue, runtime: String, entry: NotificationHub.Entry?, generation: String?) -> [String: String] {
        var result = ["runtime": runtime]
        if let request = params["request_id"]?.nonEmptyString ?? params["approval_id"]?.nonEmptyString {
            result["request"] = request
        }
        result["approvalDigest"] = ServerRequestCenter.approvalDigest(of: params)
        // Missing server expiry is not replaced with a fresh local lifetime on replay.
        if let expiry = params["expires_at"]?.double { result["expiresAt"] = String(expiry) }
        result["loginGeneration"] = generation
        return result
    }

    @MainActor func matches(center: ServerRequestCenter) -> Bool {
        guard let mapping = center.runtimes[runtime], mapping.profile == profile, mapping.storedId == stored else { return false }
        return center.entries.contains {
            $0.kind == .approval && $0.sessionId == runtime &&
            ($0.params["request_id"]?.string ?? $0.queueRequestId ?? $0.params["approval_id"]?.string) == request &&
            ServerRequestCenter.approvalDigest(of: $0.params) == digest
        }
    }

    /// TODO(approval-alert-api): replace this single adapter with the immutable-id,
    /// digest, expiry and owner API when the approval branch supplies it. Do not bind
    /// a runtime from notification data or fall back to a bare transport identifier.
    @MainActor func answer(center: ServerRequestCenter, approve: Bool, valid: () -> Bool) async throws -> ServerRequestCenter.AlertAnswer {
        guard valid(), Date().timeIntervalSince1970 < expiresAt, matches(center: center),
              let entry = center.entries.first(where: {
                  $0.sessionId == runtime && ($0.params["request_id"]?.string ?? $0.queueRequestId ?? $0.params["approval_id"]?.string) == request
              }) else { return .gone }
        return try await center.answerApprovalFromAlert(entry.id, approve ? .once : .deny, within: .zero,
            expectedDigest: digest, runtime: runtime, profile: profile,
            valid: { valid() && Date().timeIntervalSince1970 < expiresAt && matches(center: center) })
    }
}
