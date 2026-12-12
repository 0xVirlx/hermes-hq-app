import Foundation

/// The watch's first screen. There is no sign-in on the watch: a gateway only ever arrives from the iPhone.
nonisolated enum WatchAppState: String, Sendable {
    /// The iPhone hasn't handed over a gateway yet.
    case noGateway
    /// The iPhone has gateways, but only ones it reaches through its own SSH connection, which the watch can't open.
    case sshOnly
    /// The chosen gateway didn't answer.
    case unreachable
    /// The chosen gateway didn't answer, and its address is on a tailnet: only the iPhone (with Tailscale) gets there.
    case unreachableTailscale
    /// Hermes refused the session the iPhone handed over (or its Nous token ran out): the iPhone has to renew it.
    case signInExpired
    case bots

    var isUnreachable: Bool { self == .unreachable || self == .unreachableTailscale }

    /// The full-screen notice shown instead of the bots list; `nil` while the list shows.
    var notice: WatchNotice? {
        switch self {
        case .noGateway: WatchNotice(symbol: "iphone", title: "Add a gateway on iPhone",
                                    message: "Open Hermes HQ on your iPhone and add a Hermes gateway. Your bots will show up here.")
        case .sshOnly: WatchNotice(symbol: "iphone", title: "Add a gateway on iPhone",
                                  message: "This gateway connects through SSH on your iPhone, so it can't be used on Apple Watch.")
        case .unreachableTailscale:
            WatchNotice(symbol: "iphone.radiowaves.left.and.right", title: "Can't reach this gateway",
                        message: "It's only reachable through your iPhone (Tailscale). Keep your iPhone nearby.", action: .tryAgain)
        case .unreachable:
            WatchNotice(symbol: "wifi.exclamationmark", title: "Can't reach this gateway",
                        message: "Check your connection and try again.", action: .tryAgain)
        case .signInExpired:
            WatchNotice(symbol: "iphone", title: "Sign-in expired",
                        message: "Open Hermes HQ on your iPhone to refresh.")
        case .bots: nil
        }
    }

    /// The first screen for the gateways the iPhone handed over. A usable one wins: the list shows its bots.
    static func launch(gateways: [WatchGatewayRoute]) -> WatchAppState {
        if gateways.isEmpty { return .noGateway }
        return gateways.contains(.direct) ? .bots : .sshOnly
    }

    /// The screen for a gateway at `host` that didn't answer: a tailnet address gets the "keep your iPhone nearby" words.
    static func noAnswer(from host: String?) -> WatchAppState {
        guard let host, WatchTailnet.isTailnetHost(host) else { return .unreachable }
        return .unreachableTailscale
    }
}

/// While Try Again is asking the gateway again, its button waits and can't be tapped twice.
nonisolated enum WatchRetryPhase: String, Sendable { case idle, trying }

/// How a gateway saved on the iPhone is reached, as far as the watch is concerned.
nonisolated enum WatchGatewayRoute: String, Sendable {
    /// An address the watch can call itself (HTTPS, or a tailnet address while the iPhone is near).
    case direct
    /// A port on the iPhone's own loopback, forwarded over an SSH connection the iPhone opens (spec 01 §3 [ssh]).
    case sshOnPhone
}

/// A full-screen notice in place of the bots list: no navigation title; at most one button.
nonisolated struct WatchNotice: Equatable, Sendable {
    let symbol: String
    let title: String
    let message: String
    var action: WatchNoticeAction? = nil
}

nonisolated enum WatchNoticeAction: String, Sendable {
    case tryAgain
    var title: String { switch self { case .tryAgain: "Try Again" } }
}

nonisolated enum WatchChatState: String, Sendable {
    case idle, working, streaming, awaitingApproval
    var isBusy: Bool { self == .working || self == .streaming }
}

/// How much of a chat's history is in memory, for the top of the chat.
nonisolated enum WatchHistoryStatus: String, Sendable {
    /// The newest page is on its way.
    case loading
    /// Older messages are on the gateway: scrolling to the top asks for them.
    case more
    case loadingOlder
    /// Everything is shown.
    case complete
    /// The cap is reached: older messages stay on the iPhone (`WatchHistory.cappedNote`).
    case capped
}

nonisolated enum WatchScrollState: String, Sendable { case atEnd, moreBelow }

/// The bots list → chat transition. The chat is mounted outside the screen, then the tapped portrait flies into the
/// bar's centre while the transcript comes in from above and the side buttons from their sides; Back plays it in
/// reverse. `mounting` and `leaving` have the pieces outside the screen (`isPlaced` false), `entering` and `open` at
/// their place. A deep link or DEBUG screen goes straight to `open`.
nonisolated enum WatchChatEntry: String, Sendable {
    case list, mounting, entering, open, leaving

    var showsChat: Bool { self != .list }
    /// The chat's pieces are at their place (and the bots list is out of sight).
    var isPlaced: Bool { self == .entering || self == .open }
    /// The portrait is in the air, so neither the list's nor the bar's own copy is drawn.
    var isFlying: Bool { self == .mounting || self == .entering || self == .leaving }

    /// A tap on a bot's portrait.
    func opening() -> WatchChatEntry { self == .list ? .mounting : self }
    /// The chat is laid out and the bar has said where its face is.
    func placed() -> WatchChatEntry { self == .mounting ? .entering : self }
    /// Back, also while still coming in.
    func closing() -> WatchChatEntry { self == .open || self == .entering ? .leaving : self }
    /// The motion ended.
    func settled() -> WatchChatEntry {
        switch self {
        case .entering: .open
        case .leaving: .list
        default: self
        }
    }
}

nonisolated enum WatchChatPresentation: String, Sendable {
    case none, approvalSheet, approvalOptions, alwaysAllowConfirmation, phoneHint

    /// The approval sheet stays on screen while its More… and Always Allow dialogs are up.
    var isApprovalSheet: Bool { self == .approvalSheet || self == .approvalOptions || self == .alwaysAllowConfirmation }
    /// Dialogs that sit on top of the approval sheet; leaving one without a choice returns to the sheet.
    var isApprovalDialog: Bool { self == .approvalOptions || self == .alwaysAllowConfirmation }

    /// The state after `presented` was dismissed. A late dismissal of something no longer shown changes nothing.
    func dismissing(_ presented: WatchChatPresentation) -> WatchChatPresentation {
        guard self == presented else { return self }
        return presented.isApprovalDialog ? .approvalSheet : .none
    }
}

/// A decision on a command approval. Titles match the iPhone's approval card.
nonisolated enum WatchApprovalChoice: String, CaseIterable, Sendable {
    case runOnce, allowForChat, alwaysAllow, reject

    /// The wording on the iPhone (`PromptLayout` / `ApprovalDockCard`) for the button that picks this choice.
    var buttonTitle: String {
        switch self {
        case .runOnce: "Run"
        case .allowForChat: "Allow for This Chat"
        case .alwaysAllow: "Always Allow"
        case .reject: "Reject"
        }
    }
    /// The name recorded in the chat's receipt line.
    var receiptName: String {
        switch self {
        case .runOnce: "Run Once"
        case .allowForChat: "Allowed for This Chat"
        case .alwaysAllow: "Always Allowed"
        case .reject: "Rejected"
        }
    }
}
