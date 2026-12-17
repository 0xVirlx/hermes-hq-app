// The #784 read signal belongs to the displayed chat's gateway, not the gateway
// currently owning the push registrar. Keep the same endpoint for its withdrawal.
import Foundation

@MainActor final class ChatReadReporter {
    struct Target {
        let chat: ViewingRules.Chat
        let client: any GatewayClient
    }

    private(set) var reported: Target?
    private var absentUntil: [String: Date] = [:]

    /// ViewingBeat serializes these calls. A failed PUT is retried on the next beat;
    /// absence on one gateway must not disable reads on another gateway.
    func update(_ target: Target?) async {
        if let old = reported, target == nil || old.client !== target?.client {
            _ = await send(old.client, method: "DELETE", body: nil)
            reported = nil
        }
        guard let target, !target.chat.session.isEmpty,
              !target.chat.profile.isEmpty, target.chat.profile != "all", target.chat.profile != "*",
              target.client.capabilities.contains(.pushRelay) else { return }
        let account = target.client.account.id
        guard Date() >= (absentUntil[account] ?? .distantPast) else { return }
        let body: [String: Any] = ["session": target.chat.session, "profile": target.chat.profile, "ttl": ViewingRules.ttl]
        let status = await send(target.client, method: "PUT", body: body)
        if status == 404 || status == 405 { absentUntil[account] = Date().addingTimeInterval(3600) }
        if status == 200 { reported = target }
    }

    private func send(_ client: any GatewayClient, method: String, body: [String: Any]?) async -> Int {
        for route in PushPolicy.routes(preferring: nil) {
            let answer = await AppModel.pushCall(client, path: route + "/viewing/" + PushRegistrar.deviceID,
                                                 method: method, body: body)
            if answer.status != 404 { return answer.status }
        }
        return 404
    }
}
