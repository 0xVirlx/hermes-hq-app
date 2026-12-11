import Foundation

nonisolated enum WatchAppState: String, Sendable { case bots, signedOut }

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
