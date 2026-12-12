import Foundation

/// The watch's first screen. There is no sign-in on the watch: a gateway only ever arrives from the iPhone.
nonisolated enum WatchAppState: String, Sendable {
    /// The iPhone hasn't handed over a gateway yet.
    case noGateway
    /// The iPhone has gateways, but only ones it reaches through its own SSH connection, which the watch can't open.
    case sshOnly
    case bots

    /// The full-screen notice shown instead of the bots list; `nil` while the list shows.
    var notice: WatchNotice? {
        switch self {
        case .noGateway: WatchNotice(symbol: "iphone", title: "Add a gateway on iPhone",
                                    message: "Open Hermes HQ on your iPhone and add a Hermes gateway. Your bots will show up here.")
        case .sshOnly: WatchNotice(symbol: "iphone", title: "Add a gateway on iPhone",
                                  message: "This gateway connects through SSH on your iPhone, so it can't be used on Apple Watch.")
        case .bots: nil
        }
    }

    /// The first screen for the gateways the iPhone handed over. A usable one wins: the list shows its bots.
    static func launch(gateways: [WatchGatewayRoute]) -> WatchAppState {
        if gateways.isEmpty { return .noGateway }
        return gateways.contains(.direct) ? .bots : .sshOnly
    }
}

/// How a gateway saved on the iPhone is reached, as far as the watch is concerned.
nonisolated enum WatchGatewayRoute: String, Sendable {
    /// An address the watch can call itself (HTTPS, or a tailnet address while the iPhone is near).
    case direct
    /// A port on the iPhone's own loopback, forwarded over an SSH connection the iPhone opens (spec 01 §3 [ssh]).
    case sshOnPhone
}

/// A full-screen notice in place of the bots list: no buttons, no navigation title.
nonisolated struct WatchNotice: Equatable, Sendable {
    let symbol: String
    let title: String
    let message: String
}

nonisolated enum WatchChatState: String, Sendable {
    case idle, working, streaming, awaitingApproval
    var isBusy: Bool { self == .working || self == .streaming }
}

nonisolated enum WatchScrollState: String, Sendable { case atEnd, moreBelow }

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
