import Foundation
import WatchConnectivity

/// The watch's end of WatchConnectivity: the iPhone's gateways (application context), the bots' faces (files) and the
/// relay that asks the iPhone to send a message. Only works on a watch paired with an iPhone that has Hermes HQ.
@MainActor final class WatchLink: NSObject {
    static let shared = WatchLink()

    /// A handoff arrived (already in the Keychain).
    var onHandoff: ((WatchHandoff) -> Void)?
    /// A bot's face arrived.
    var onFace: (() -> Void)?
    let vault = WatchVault()
    private var started = false

    func start() {
        guard !started, WCSession.isSupported() else { return }
        started = true
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    fileprivate func take(_ data: Data) {
        guard let handoff = WatchHandoff.decode(data) else { return }
        guard handoff != vault.load() else { return }
        vault.save(handoff)
        if handoff.accounts.isEmpty { WatchFaces.removeAll() } else { WatchFaces.prune(keeping: Set(handoff.accounts.map(\.id))) }
        onHandoff?(handoff)
    }
}

extension WatchLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        guard let data = session.receivedApplicationContext[WatchHandoff.contextKey] as? Data else { return }
        Task { @MainActor in WatchLink.shared.take(data) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = applicationContext[WatchHandoff.contextKey] as? Data else { return }
        Task { @MainActor in WatchLink.shared.take(data) }
    }

    /// The file is removed when this returns, so it is copied here, off the main actor.
    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        // `face` for the iPhone's current gateway (as before), `gatewayFace` for the others', `gateway` says whose.
        guard let profile = (file.metadata?["face"] ?? file.metadata?["gatewayFace"]) as? String, !profile.isEmpty else { return }
        WatchFaces.store(file.fileURL, profile: profile, gateway: file.metadata?["gateway"] as? String)
        Task { @MainActor in WatchLink.shared.onFace?() }
    }
}

nonisolated enum WatchRelayError: Error, Equatable, Sendable {
    /// The iPhone can't be reached right now (out of range, off).
    case phoneAway
    /// The iPhone tried and the gateway (or the iPhone) said no: its words.
    case refused(String)

    var message: String {
        switch self {
        case .phoneAway: "Not sent. Keep your iPhone nearby and try again."
        case .refused(let words): words
        }
    }
}

/// Sends a message through the paired iPhone (`WatchRelayMessage`).
@MainActor protocol WatchRelay {
    func send(_ message: WatchRelayMessage) async throws
}

@MainActor struct PhoneRelay: WatchRelay {
    func send(_ message: WatchRelayMessage) async throws {
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated, session.isReachable else {
            throw WatchRelayError.phoneAway
        }
        let payload = message.dictionary
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            session.sendMessage(payload, replyHandler: { reply in
                if let words = WatchRelayMessage.error(in: reply) {
                    continuation.resume(throwing: WatchRelayError.refused(words))
                } else {
                    continuation.resume()
                }
            }, errorHandler: { _ in continuation.resume(throwing: WatchRelayError.phoneAway) })
        }
    }
}
