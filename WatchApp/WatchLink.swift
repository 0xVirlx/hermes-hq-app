import Foundation
import WatchConnectivity
import WatchKit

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
    /// Asks the iPhone to read or change a chat's model and level; answers what the chat has.
    func settings(_ message: WatchRelaySettings) async throws -> WatchRelaySettingsState
}

extension WatchRelay {
    func settings(_ message: WatchRelaySettings) async throws -> WatchRelaySettingsState {
        throw WatchSettingsFailure.phoneAway
    }
}

@MainActor struct PhoneRelay: WatchRelay {
    func settings(_ message: WatchRelaySettings) async throws -> WatchRelaySettingsState {
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated, session.isReachable else {
            throw WatchSettingsFailure.phoneAway
        }
        let payload = message.dictionary
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<WatchRelaySettingsState, Error>) in
            session.sendMessage(payload, replyHandler: { reply in
                if let words = WatchRelayMessage.error(in: reply) {
                    continuation.resume(throwing: WatchRelaySettings.failure(words: words))
                } else if let state = WatchRelaySettings.state(in: reply) {
                    continuation.resume(returning: state)
                } else {
                    // An iPhone build without the bot menu answers a plain "ok" (or nothing it knows).
                    continuation.resume(throwing: WatchSettingsFailure.oldPhone)
                }
            }, errorHandler: { _ in continuation.resume(throwing: WatchSettingsFailure.phoneAway) })
        }
    }

    func send(_ message: WatchRelayMessage) async throws {
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated, session.isReachable else {
            throw WatchRelayError.phoneAway
        }
        var stamped = message
        if stamped.deviceName == nil { stamped.deviceName = WKInterfaceDevice.current().name }   // [1158] the origin note's name
        let payload = stamped.dictionary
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
