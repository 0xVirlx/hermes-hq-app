// [viewing] Tells the add-on which chat this device has in front of its person (HermesKit/Push/ViewingRules.swift),
// so a reply being read here alerts no other device. Only the chat's id and its bot's name leave the device.

import UIKit
#if targetEnvironment(macCatalyst)
import CoreGraphics
#endif

@MainActor final class ViewingBeat {
    /// The chat on screen right now (nil on a list).
    var target: () -> ChatReadReporter.Target? = { nil }
    private let reporter = ChatReadReporter()
    private var timer: Timer?
    private var sending = false
    private var again = false
    private var resetPending = false

    /// Something changed (a chat came or went, the app came to the front or left it): say so now.
    func poke() {
        watchFront()
        let desiredInterval: TimeInterval = PowerState.shared.saving ? min(ViewingRules.ttl - 10, ViewingRules.beat * 1.75) : ViewingRules.beat
        if let existing = timer, abs(existing.timeInterval - desiredInterval) > 0.5 {
            existing.invalidate()
            timer = nil
        }
        if timer == nil, Self.inFront, !AppVisibility.shared.isOccludedOrAway {
            let timer = Timer(timeInterval: desiredInterval, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
            timer.tolerance = 5
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        tick()
    }

    /// Signed out, or another gateway: what was reported belonged to the old one.
    func reset() {
        timer?.invalidate()
        timer = nil
        // Keep the captured old endpoint until tick can clear it. A focus switch
        // must never clear the new gateway on behalf of the previous chat.
        resetPending = true
        tick()
    }

    /// The app is in front. On the Mac UIKit's own state stays "active" while another app is in front and this one's
    /// window shows behind it (measured 2026-11-19), so AppKit is asked.
    static var inFront: Bool {
        #if targetEnvironment(macCatalyst)
        if let app = (NSClassFromString("NSApplication") as? NSObject.Type)?.value(forKey: "sharedApplication") as? NSObject,
           let active = app.value(forKey: "isActive") as? Bool {
            return active
        }
        #endif
        return UIApplication.shared.applicationState == .active
    }

    private var watching = false
    private var frontObservers: [NSObjectProtocol] = []

    isolated deinit {
        timer?.invalidate()
        for observer in frontObservers { NotificationCenter.default.removeObserver(observer) }
    }

    /// Stops/re-arms the heartbeat across visibility (iOS background / Mac occlusion) and power-state transitions.
    private func watchFront() {
        guard !watching else { return }
        watching = true
        for name in [AppVisibility.didChange, PowerState.changed] {
            frontObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.poke() }
            })
        }
    }

    private var idle: TimeInterval? {
        #if targetEnvironment(macCatalyst)
        // Any key, click or pointer move on this Mac, in any app.
        guard let any = CGEventType(rawValue: ~0) else { return nil }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
        #else
        return nil
        #endif
    }

    private func tick() {
        guard !sending else { again = true; return }
        let candidate = resetPending ? nil : target()
        resetPending = false
        let shown = ViewingRules.shown(active: Self.inFront, chat: candidate?.chat,
                                       mac: DeviceWord.isMac, idle: idle)
        guard shown != nil || reporter.reported != nil else {
            if candidate == nil || !Self.inFront || AppVisibility.shared.isOccludedOrAway {
                timer?.invalidate()
                timer = nil
            }
            return
        }
        sending = true
        Task { [weak self, reporter] in
            await reporter.update(shown == nil ? nil : candidate)
            guard let self else { return }
            self.sending = false
            if self.again { self.again = false; self.tick() }
        }
    }
}

extension PushRegistrar {
    /// PUT /viewing/<device>. False when the add-on has no such route (older than 0.9.66: asked again in an hour) or
    /// can't be reached. Works whether or not this device takes alerts itself.
    func reportViewing(_ chat: ViewingRules.Chat) async -> Bool {
        guard let call, let owner, Date() >= viewingAbsentUntil else { return false }
        let body: [String: Any] = ["session": chat.session, "profile": chat.profile, "ttl": ViewingRules.ttl]
        let result = await sendViewing(call, account: owner, "PUT", body)
        if result == 404 || result == 405 { viewingAbsentUntil = Date().addingTimeInterval(3600) }
        return result == 200
    }

    func clearViewing() async {
        guard let call, let owner, Date() >= viewingAbsentUntil else { return }
        _ = await sendViewing(call, account: owner, "DELETE", nil)
    }
}
