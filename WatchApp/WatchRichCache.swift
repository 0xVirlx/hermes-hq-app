import SwiftUI

// A message's Markdown, parsed once (#1149 v5). Splitting a long answer into blocks and running each block's words
// through `AttributedString(markdown:)` used to happen in the bubble's body, again on every redraw of the chat: a
// chat of a few very long answers stalled the watch when it opened and while it scrolled. Now a message is parsed
// once per text, off the main thread when it is long, and kept in a small cache that the chat empties when it closes.

/// A message's blocks with their words already styled, and how many of them its bubble shows.
nonisolated struct WatchRichDocument: Sendable {
    struct Item: Sendable {
        var depth: Int
        var marker: String
        var text: AttributedString
    }

    enum Block: Sendable {
        case heading(level: Int, text: AttributedString, plain: String)
        case paragraph(AttributedString, plain: String)
        case list([Item])
        /// Code or a display formula (`symbol` tells them apart), shown in the bubble as a still preview.
        case code(language: String?, text: String, symbol: String)
        case quote(label: String?, text: AttributedString)
        /// The table, and the styled cells of its preview (header first).
        case table(WatchRichTable, preview: [[AttributedString]])
        case rule
        case image(alt: String, url: URL?)
        case link(URL)
        case unsupported(kind: String, detail: String)
    }

    let blocks: [Block]
    /// The first `shown` blocks are the bubble's; the rest are behind "Show more".
    let shown: Int
    var hasMore: Bool { shown < blocks.count }

    init(markdown: String) {
        let parsed = Array(WatchRichText.blocks(markdown).prefix(WatchRichText.maxSheetBlocks))
        shown = WatchRichPreview.shownCount(parsed)
        blocks = parsed.map(Self.block)
    }

    private static func block(_ block: WatchRichBlock) -> Block {
        switch block {
        case .heading(let level, let text): .heading(level: level, text: WatchStyle.inline(text), plain: Self.plain(text))
        case .paragraph(let text): .paragraph(WatchStyle.inline(text), plain: Self.plain(text))
        case .list(let items): .list(items.map { Item(depth: $0.depth, marker: $0.marker, text: WatchStyle.inline($0.text)) })
        case .code(let language, let text, _): .code(language: language, text: text, symbol: "chevron.left.forwardslash.chevron.right")
        case .math(let source): .code(language: "Math", text: source, symbol: "function")
        case .quote(let label, let text): .quote(label: label, text: WatchStyle.inline(text))
        case .table(let table): .table(table, preview: WatchRichPreview.tableCells(table).map { $0.map(WatchStyle.inline) })
        case .rule: .rule
        case .image(let alt, let url): .image(alt: alt, url: url)
        case .link(let url): .link(url)
        case .unsupported(let kind, let detail): .unsupported(kind: kind, detail: detail)
        }
    }

    /// The words without Markdown, for VoiceOver: cheap, no second parse.
    private static func plain(_ markdown: String) -> String {
        markdown.replacingOccurrences(of: #"[*_~`#]"#, with: "", options: .regularExpression)
    }
}

/// Parsed messages by id and text: the same message is parsed once, an edited or growing one again. Bounded by count
/// and by characters; the chat empties it when it closes (only the chat on screen keeps its messages).
@MainActor final class WatchRichCache {
    static let shared = WatchRichCache()

    /// Shorter messages are parsed at once in the body (no placeholder flash); longer ones off the main thread.
    static let inlineLimit = 2_000

    struct Key: Hashable { var id: String; var text: String }

    private var entries: [Key: WatchRichDocument] = [:]
    private var order: [Key] = []
    private(set) var characters = 0
    let maxEntries: Int
    let maxCharacters: Int
    /// Parses done for this cache (a hit adds none): what the tests and `-WatchPerfLog` read.
    private(set) var parses = 0

    init(maxEntries: Int = 120, maxCharacters: Int = 600_000) {
        self.maxEntries = maxEntries
        self.maxCharacters = maxCharacters
    }

    var count: Int { entries.count }

    func cached(id: String, text: String) -> WatchRichDocument? {
        let key = Key(id: id, text: text)
        guard let found = entries[key] else { return nil }
        if order.last != key, let index = order.firstIndex(of: key) { order.remove(at: index); order.append(key) }
        return found
    }

    /// The parsed message: from the cache, or parsed now when it is short (`inlineLimit`). Nil: parse it with `parse`.
    func document(id: String, text: String) -> WatchRichDocument? {
        if let found = cached(id: id, text: text) { return found }
        guard text.utf8.count <= Self.inlineLimit else { return nil }
        let document = WatchRichDocument(markdown: text)
        parses += 1
        insert(document, id: id, text: text)
        return document
    }

    /// Parses a long message off the main thread and keeps it.
    func parse(id: String, text: String) async -> WatchRichDocument {
        if let found = cached(id: id, text: text) { return found }
        let document = await Task.detached(priority: .userInitiated) { WatchRichDocument(markdown: text) }.value
        parses += 1
        insert(document, id: id, text: text)
        return document
    }

    func insert(_ document: WatchRichDocument, id: String, text: String) {
        let key = Key(id: id, text: text)
        if entries.updateValue(document, forKey: key) == nil {
            order.append(key)
            characters += text.utf8.count
        }
        // An older text of the same message (a reply still arriving) is no use any more.
        if let stale = order.firstIndex(where: { $0.id == id && $0 != key }) { drop(at: stale) }
        while order.count > maxEntries || (characters > maxCharacters && order.count > 1) { drop(at: 0) }
    }

    func removeAll() {
        entries = [:]
        order = []
        characters = 0
    }

    private func drop(at index: Int) {
        let key = order.remove(at: index)
        entries[key] = nil
        characters -= key.text.utf8.count
    }
}
