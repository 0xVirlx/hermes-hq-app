import Foundation

// "Open on iPhone" (#1149 v4): where on the iPhone a watch element leads, and the Handoff activity that carries it.
//
// The watch advertises an `NSUserActivity` of `activityType` while its "Open on iPhone" card is on screen. The iPhone
// offers it as the Hermes HQ icon at the bottom of the Lock Screen and in the app switcher; opening it from there
// goes through `AppDelegate.scene(_:continue:)`, which reads this target back and opens the right chat on the right
// gateway, scrolled to the message when the iPhone has it. Foundation only: compiled into the watch and the iPhone.

nonisolated struct WatchOpenTarget: Equatable, Sendable {
    /// Listed in the iPhone's `NSUserActivityTypes` (App/Info.plist).
    static let activityType = "ai.hermes.hq.watch.open-chat"
    static let version = 1

    /// `StoredAccount.key` of the gateway the watch is on; nil: whichever the iPhone is on.
    var gateway: String?
    /// The bot's profile name.
    var profile: String
    /// The stored id of the chat (a bot's Bot Chat, or a thread).
    var session: String?
    /// The stored row of the message, from the watch's `row-<id>`.
    var row: Int?

    private enum Key {
        static let version = "v", gateway = "gateway", profile = "profile", session = "session", row = "row"
    }

    var userInfo: [String: Any] {
        var info: [String: Any] = [Key.version: Self.version, Key.profile: profile]
        if let gateway { info[Key.gateway] = gateway }
        if let session { info[Key.session] = session }
        if let row { info[Key.row] = row }
        return info
    }

    /// nil for an activity another build wrote (an unknown version) or one without a bot.
    init?(userInfo: [AnyHashable: Any]?) {
        guard let info = userInfo, (info[Key.version] as? Int) == Self.version,
              let profile = info[Key.profile] as? String, !profile.isEmpty, profile.count <= 160 else { return nil }
        self.profile = profile
        self.gateway = (info[Key.gateway] as? String).flatMap { $0.isEmpty ? nil : $0 }
        self.session = (info[Key.session] as? String).flatMap { $0.isEmpty ? nil : $0 }
        self.row = (info[Key.row] as? Int).flatMap { $0 >= 0 ? $0 : nil }
    }

    init(gateway: String?, profile: String, session: String?, row: Int?) {
        self.gateway = gateway
        self.profile = profile
        self.session = session
        self.row = row
    }

    /// The stored row a watch message id names: "row-42" and "row-42-card0" are row 42; a demo or local id is none.
    static func row(ofMessage id: String) -> Int? {
        guard id.hasPrefix("row-") else { return nil }
        return Int(id.dropFirst(4).prefix { $0.isNumber })
    }

    /// The same chat, scrolled to a message.
    func at(message id: String) -> WatchOpenTarget {
        var copy = self
        copy.row = Self.row(ofMessage: id)
        return copy
    }

    /// What the system shows beside the Handoff icon and in the activity's title.
    static let title = "Hermes HQ"
}

/// A web address the watch shows: opened on the watch (a page it can load) or handed to the iPhone's browser.
nonisolated enum WatchLinkTarget {
    /// Only http and https go anywhere: a `tel:`, `file:` or app scheme in a bot's text is shown and goes nowhere.
    static func openable(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host?.isEmpty == false else { return false }
        return url.user == nil && url.password == nil
    }

    /// The host as a small label ("example.com"), without "www.".
    static func label(_ url: URL) -> String {
        let host = url.host ?? url.absoluteString
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
