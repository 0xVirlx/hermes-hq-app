import Foundation

nonisolated enum WatchAppState: String, Sendable { case bots, signedOut }

nonisolated enum WatchChatState: String, Sendable {
    case idle, working, streaming, awaitingApproval
    var isBusy: Bool { self == .working || self == .streaming }
}

nonisolated enum WatchScrollState: String, Sendable { case atEnd, moreBelow }

nonisolated enum WatchChatPresentation: String, Sendable {
    case none, write, chatMenu, approvalOptions, alwaysAllowConfirmation, phoneHint
}
