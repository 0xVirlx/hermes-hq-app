import Foundation

/// How a request in the chat is shown.
nonisolated enum WatchEntryStyle: String, Sendable {
    /// A compact card; tapping it opens the request full screen (the default).
    case card
    /// The request in full with its buttons or answers right under it.
    case inline
}

/// How the bots are listed: the carousel (default) or a plain scrolling list with the start of each last message.
nonisolated enum WatchBotsView: String, Codable, CaseIterable, Sendable {
    case carousel, list

    var title: String { self == .carousel ? "Carousel" : "List" }
    static let settingTitle = "Bots View"
}

/// The watch's own Settings: Inline Approvals, Inline Questions (both off by default: card and full screen) and
/// Auto-Send After Silence (on by default). Kept on the watch only; the iPhone doesn't send them.
nonisolated struct WatchLocalSettings: Codable, Equatable, Sendable {
    var approvals = false
    var questions = false
    var autoSend = true
    var botsView = WatchBotsView.carousel
    /// Settings › Group By (bots list only): nil until the person picks one here, then the iPhone's no longer decides.
    var groupBy: WatchGroupBy? = nil

    init() {}

    /// Keys missing from an older save keep their defaults.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        approvals = try values.decodeIfPresent(Bool.self, forKey: .approvals) ?? false
        questions = try values.decodeIfPresent(Bool.self, forKey: .questions) ?? false
        autoSend = try values.decodeIfPresent(Bool.self, forKey: .autoSend) ?? true
        // A save from before the setting, or a value a later build wrote that this one lacks: the carousel.
        botsView = (try? values.decodeIfPresent(WatchBotsView.self, forKey: .botsView)) ?? .carousel
        groupBy = (try? values.decodeIfPresent(WatchGroupBy.self, forKey: .groupBy)) ?? nil
    }

    var approvalStyle: WatchEntryStyle { approvals ? .inline : .card }
    var questionStyle: WatchEntryStyle { questions ? .inline : .card }

    static let defaultsKey = "watch.settings"

    static func load(_ defaults: UserDefaults) -> WatchLocalSettings {
        defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(WatchLocalSettings.self, from: $0) } ?? WatchLocalSettings()
    }

    func save(_ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
    }
}
