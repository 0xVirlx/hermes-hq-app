// [watch] "Open on iPhone" on the Apple Watch (#1149): the watch advertises a Handoff activity (`WatchOpenTarget`); the
// iPhone shows its icon on the Lock Screen and in the app switcher, and opening it lands here. The chat opens the way a
// tapped alert's does (`NotificationHub`, on the right gateway), and a message's row is brought on screen
// (`ChatViewController.revealsRow`).

import UIKit

@MainActor enum WatchOpenRouting {
    /// True when the activity is the watch's (handled here, whether or not it could open anything).
    @discardableResult
    static func handle(_ activity: NSUserActivity, model: AppModel?) -> Bool {
        guard activity.activityType == WatchOpenTarget.activityType else { return false }
        guard let target = WatchOpenTarget(userInfo: activity.userInfo) else {
            AppLog.note("watch", "handoff refused: unreadable")
            return true
        }
        open(target, model: model)
        return true
    }

    /// The chat's stored id: the one the watch named (checked like an alert's), else the bot's Bot Chat.
    static func stored(for target: WatchOpenTarget, bots: [Bot]) -> String? {
        if let session = target.session, NotificationRules.valid(session) { return session }
        return bots.first { $0.id == target.profile }?.canonicalSessionId.flatMap { NotificationRules.valid($0) ? $0 : nil }
    }

    static func open(_ target: WatchOpenTarget, model: AppModel?) {
        guard let stored = stored(for: target, bots: model?.bots ?? []) else {
            AppLog.note("watch", "handoff: no chat to open")
            return
        }
        AppLog.note("watch", "handoff opens a chat" + (target.row == nil ? "" : " at a message"))
        if let row = target.row { ChatViewController.revealsRow = (stored, row, CACurrentMediaTime()) }
        if let gateway = target.gateway, !gateway.isEmpty {
            NotificationHub.shared.openScoped(accountId: gateway, stored: stored, profile: target.profile)
        } else {
            NotificationHub.shared.queueOpen(stored, profile: target.profile)
        }
    }
}
