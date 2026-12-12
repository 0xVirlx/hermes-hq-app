import Foundation

// The words inside a block, as the watch draws them (#1149 v4): the same inline Markdown the iPhone's chat reads
// (bold, italic, strike, code, links) through `AttributedString(markdown:)`, plus web addresses written bare.

nonisolated enum WatchInline {
    /// `markdown` without unfinished markers (a reply still arriving), as an attributed string with its links.
    static func attributed(_ markdown: String) -> AttributedString {
        let shown = WatchMessageFormatter.displayMarkdown(markdown)
        var text = (try? AttributedString(markdown: shown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(shown)
        linkify(&text)
        return text
    }

    /// Bare http(s) addresses become links; written links stay as they are.
    static func linkify(_ text: inout AttributedString) {
        let plain = String(text.characters)
        guard plain.contains("http"), let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return }
        let whole = NSRange(plain.startIndex..., in: plain)
        for match in detector.matches(in: plain, range: whole) {
            guard let url = match.url, WatchLinkTarget.openable(url), let range = Range(match.range, in: plain) else { continue }
            let from = text.index(text.startIndex, offsetByCharacters: plain.distance(from: plain.startIndex, to: range.lowerBound))
            let to = text.index(from, offsetByCharacters: plain.distance(from: range.lowerBound, to: range.upperBound))
            if text[from..<to].runs.contains(where: { $0.link != nil }) { continue }
            text[from..<to].link = url
        }
    }

    /// The links a string holds, in order (written or bare).
    static func links(in markdown: String) -> [URL] {
        attributed(markdown).runs.compactMap(\.link)
    }
}
