// [watch] "Open on iPhone" from the Apple Watch names a message by its stored row (the watch's `row-<id>`). The chat that
// opens on the iPhone finds the message that holds that row and scrolls to it (docs/watch-live.md).

import Foundation

nonisolated enum WatchRowAnchor {
    enum Place: Equatable, Sendable {
        /// The id of the message that holds the row.
        case found(String)
        /// The chat doesn't hold the row yet (older than what is loaded, or newer than a cached page): wait for more.
        case pending
    }

    /// The message a stored row belongs to. A turn folds its tool rows into the message of its first row, so a row with no
    /// message of its own belongs to the last message before it, once a later message shows that the row is in between.
    static func place(ofRow row: Int, in messages: [ChatMessage]) -> Place {
        var before: ChatMessage?
        for message in messages {
            guard let id = message.rowId else { continue }
            if id == row { return .found(message.id) }
            if id < row {
                if before == nil || id > (before?.rowId ?? -1) { before = message }
            } else if let before {
                return .found(before.id)
            }
        }
        return .pending
    }
}
