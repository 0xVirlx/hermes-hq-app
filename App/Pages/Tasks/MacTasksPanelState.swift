import Foundation

/// The main Mac Tasks window's panel. Kept separate from list navigation: opening a bot never chooses a Tasks view.
/// The controller owns the existing query, filters and rows; only its wide-renderer scroll position needs a bookmark.
nonisolated struct MacTasksPanelState: Equatable {
    enum Content: Equatable { case task(String), bot(String), other }
    struct Bookmark: Equatable {
        var view: String
        var offset: CGPoint
    }
    private(set) var content: Content?
    private(set) var bookmark: Bookmark?
    var isWide: Bool { content == nil }

    mutating func open(_ content: Content, from bookmark: Bookmark) {
        if self.content == nil { self.bookmark = bookmark }
        self.content = content
    }

    /// An explicit navigation/filter change owns its new scroll position, not the old overview's position.
    mutating func contextChanged() { bookmark = nil }

    @discardableResult
    mutating func close() -> Bookmark? {
        let saved = bookmark
        content = nil
        bookmark = nil
        return saved
    }

    static func keepsPanel(_ content: Content?, visibleTaskIDs: [String]) -> Bool {
        guard case .task(let id) = content else { return true }
        return visibleTaskIDs.contains(id)
    }

    /// Reserve the lists sidebar plus a usable compact list before spending room on detail. Never hide a column.
    static func panelWidth(in width: CGFloat, scale: CGFloat = 1) -> CGFloat {
        let desired = min(560 * scale, max(390 * scale, width * 0.44))
        let listMinimum = 220 * scale + 280 * scale
        return min(desired, max(300 * scale, width - listMinimum))
    }
}
