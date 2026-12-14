import Foundation
import WatchConnectivity
import WatchKit

/// The watch's end of WatchConnectivity: the iPhone's gateways (application context), the bots' faces (files) and the
/// relay that asks the iPhone to send a message. Only works on a watch paired with an iPhone that has Hermes HQ.
@MainActor final class WatchLink: NSObject {
    static let shared = WatchLink()

    /// A handoff arrived (already in the Keychain).
    var onHandoff: ((WatchHandoff) -> Void)?
    /// A bot's face arrived: the file it was stored in.
    var onFace: ((URL) -> Void)?
    let vault = WatchVault()
    private var started = false

    func start() {
        guard !started, WCSession.isSupported() else { return }
        started = true
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// When the last handoff came and when the iPhone was last asked for one.
    private var refresh = WatchHandoffRefresh()

    /// The bots list is on screen or the app came to the front: if the last handoff is older than 30 s and the iPhone is
    /// reachable, ask for a fresh one (`WatchHandoffRequest`); at most once in 30 s. The answer is taken like a pushed one.
    func askForHandoff(now: Date = Date()) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, refresh.shouldAsk(now: now, reachable: session.isReachable) else { return }
        session.sendMessage(WatchHandoffRequest.message, replyHandler: { reply in
            guard let data = WatchHandoffRequest.handoff(in: reply) else { return }
            Task { @MainActor in WatchLink.shared.take(data) }
        }, errorHandler: { _ in })
    }

    fileprivate func take(_ data: Data) {
        guard let handoff = WatchHandoff.decode(data) else { return }
        refresh.received(at: Date())   // also a handoff the watch already had: it is as fresh as the iPhone's state
        WatchIconStore().take(handoff.icon)    // the complication's picture follows the iPhone's icon
        guard handoff != vault.load() else { return }
        vault.save(handoff)
        if handoff.accounts.isEmpty { WatchFaces.removeAll() } else { WatchFaces.prune(keeping: Set(handoff.accounts.map(\.id))) }
        // The chats kept for reading go with their gateway, and with its session.
        let signedIn = Set(handoff.accounts.filter(\.hasSession).map(\.id))
        Task { if signedIn.isEmpty { await WatchChatCache.shared.removeAll() } else { await WatchChatCache.shared.prune(keeping: signedIn) } }
        onHandoff?(handoff)
        askForMissingFaces(handoff)
    }

    private var faceAsk = WatchFaceAsk()
    private var faceTask: Task<Void, Never>?

    /// Some time after a handoff (the iPhone's face files follow it), the faces the roster names and the disk lacks are
    /// asked for, again a minute later while some are still missing (at most five times per handoff).
    func askForMissingFaces(_ handoff: WatchHandoff, wait: Duration = .seconds(20), again: Duration = .seconds(60)) {
        faceTask?.cancel()
        faceTask = Task { [weak self] in
            for round in 0..<5 {
                try? await Task.sleep(for: round == 0 ? wait : again)
                guard !Task.isCancelled, let self else { return }
                let missing = WatchFaceRequest.missing(in: handoff) { WatchFaces.url(ifPresent: $1, gateway: $0) != nil }
                if missing.isEmpty { return }
                self.sendFaceRequest(missing)
            }
        }
    }

    func sendFaceRequest(_ missing: [WatchFaceRequest], now: Date = Date()) {
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated, faceAsk.allows(now: now),
              let message = WatchFaceRequest.message(missing) else { return }
        if session.isReachable {
            session.sendMessage(message, replyHandler: nil, errorHandler: { _ in WCSession.default.transferUserInfo(message) })
        } else {
            session.transferUserInfo(message)
        }
    }
}

extension WatchLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        guard let data = session.receivedApplicationContext[WatchHandoff.contextKey] as? Data else { return }
        Task { @MainActor in
            WatchLink.shared.take(data)
            // Same handoff as before (so not taken again), but the faces may still be missing.
            if let handoff = WatchHandoff.decode(data) { WatchLink.shared.askForMissingFaces(handoff) }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = applicationContext[WatchHandoff.contextKey] as? Data else { return }
        Task { @MainActor in WatchLink.shared.take(data) }
    }

    /// The file is removed when this returns, so it is copied here, off the main actor.
    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        // `face` for the iPhone's current gateway (as before), `gatewayFace` for the others', `gateway` says whose.
        guard let profile = (file.metadata?["face"] ?? file.metadata?["gatewayFace"]) as? String, !profile.isEmpty else { return }
        let gateway = file.metadata?["gateway"] as? String
        WatchFaces.store(file.fileURL, profile: profile, gateway: gateway)
        let stored = WatchFaces.url(profile: profile, gateway: gateway)
        Task { @MainActor in WatchLink.shared.onFace?(stored) }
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
