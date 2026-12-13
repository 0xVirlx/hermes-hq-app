import SwiftUI

// A message's words and cards as the watch draws them (#1149 v4, v5). Small type, tight gaps. What the iPhone draws that
// the watch can't yet (a diagram, a file, a card of a kind the watch doesn't know) is a small "Open on iPhone" card:
// a tap advertises a Handoff activity (`WatchOpenTarget`) naming this chat and this message, which the iPhone offers
// on its Lock Screen and in its app switcher.
//
// v5: the Markdown is parsed once per message text (`WatchRichCache`), never in the body; a long message shows its
// first blocks and "Show more"; tables and code are still previews (no scrolling inside a bubble, so the Digital
// Crown stays with the chat) that open in a sheet. The view is Equatable: the chat's own state (the bar sliding away,
// the down arrow) doesn't redraw it.

struct WatchRichView: View, Equatable {
    let message: WatchMessage
    /// "You" or the bot's name: what VoiceOver says before the first words.
    let speaker: String
    /// The chat this message is in (its row is added per message).
    let chat: WatchOpenTarget

    @State private var parsed: WatchRichDocument?
    @State private var sheet: WatchRichSheet?
    @State private var phoneTarget: WatchOpenTarget?
    @State private var webURL: URL?
    @Environment(\.openURL) private var openURL

    nonisolated static func == (lhs: WatchRichView, rhs: WatchRichView) -> Bool {
        lhs.message.id == rhs.message.id && lhs.message.text == rhs.message.text && lhs.message.cards == rhs.message.cards
            && lhs.speaker == rhs.speaker && lhs.chat == rhs.chat
    }

    var body: some View {
        let _ = WatchPerf.count(.richBody)
        // The cache's copy for this text; a long message not parsed yet shows its last parse (a reply still arriving)
        // or plain words until the parse off the main thread is done.
        let document = WatchRichCache.shared.document(id: message.id, text: message.text) ?? parsed
        VStack(alignment: .leading, spacing: 5) {
            if let document {
                ForEach(0..<document.shown, id: \.self) { index in
                    blockView(document.blocks[index], first: index == 0)
                }
                if document.hasMore {
                    WatchShowMore { sheet = .message }
                }
            } else {
                Text(String(message.text.prefix(400))).font(.footnote).foregroundStyle(.secondary).lineLimit(8)
                    .accessibilityLabel("\(speaker): \(message.text.prefix(400))")
            }
            ForEach(Array(message.cards.enumerated()), id: \.offset) { _, card in
                WatchCardView(card: card) { phoneTarget = chat.at(message: message.id) }
            }
        }
        .task(id: message.text) {
            guard WatchRichCache.shared.cached(id: message.id, text: message.text) == nil,
                  message.text.utf8.count > WatchRichCache.inlineLimit else { return }
            let document = await WatchRichCache.shared.parse(id: message.id, text: message.text)
            if !Task.isCancelled { parsed = document }
        }
        .environment(\.openURL, OpenURLAction { url in
            if WatchLinkTarget.openable(url) { sheet = .link(url) }
            return .handled
        })
        .sheet(item: $sheet) { presented in
            Group {
                switch presented {
                case .link(let url):
                    WatchLinkSheet(url: url, open: { openURL(url) }, onPhone: { webURL = url; sheet = nil })
                case .table(let table):
                    WatchTableSheet(table: table)
                case .code(let language, let text, let symbol):
                    WatchCodeSheet(text: text, language: language, symbol: symbol)
                case .message:
                    if let document { wholeMessage(document) }
                }
            }
            .crownSheet()
        }
        .sheet(isPresented: Binding(get: { phoneTarget != nil }, set: { if !$0 { phoneTarget = nil } })) {
            WatchOnPhoneSheet(web: false).crownSheet()
        }
        .sheet(isPresented: Binding(get: { webURL != nil }, set: { if !$0 { webURL = nil } })) {
            WatchOnPhoneSheet(web: true).crownSheet()
        }
        .userActivity(WatchOpenTarget.activityType, isActive: phoneTarget != nil) { activity in
            guard let target = phoneTarget else { return }
            activity.title = WatchOpenTarget.title
            activity.isEligibleForHandoff = true
            activity.addUserInfoEntries(from: target.userInfo)
            activity.requiredUserInfoKeys = Set(target.userInfo.keys)
        }
        .userActivity(NSUserActivityTypeBrowsingWeb, isActive: webURL != nil) { activity in
            activity.isEligibleForHandoff = true
            activity.webpageURL = webURL
        }
    }

    /// "Show more": the whole message, scrolled with the Digital Crown. Tables and code are drawn in full here.
    private func wholeMessage(_ document: WatchRichDocument) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(0..<document.blocks.count, id: \.self) { index in
                    switch document.blocks[index] {
                    case .table(let table, _): WatchTableView(table: table)
                    case .code(let language, let text, let symbol): WatchCodeFull(text: text, language: language, symbol: symbol)
                    case let other: blockView(other, first: index == 0)
                    }
                }
            }
            .padding(.horizontal, 4)
        }
        .accessibilityIdentifier("watch.rich.message.sheet")
    }

    @ViewBuilder private func blockView(_ block: WatchRichDocument.Block, first: Bool) -> some View {
        switch block {
        case .heading(let level, let text, let plain):
            Text(text)
                .font(level <= 1 ? .footnote.weight(.bold) : level == 2 ? .footnote.weight(.semibold) : .caption.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityLabel(label(plain, first))
        case .paragraph(let text, let plain):
            Text(text).font(.footnote).fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(label(plain, first))
        case .list(let items):
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(item.marker).font(.footnote).foregroundStyle(.secondary)
                        Text(item.text).font(.footnote).fixedSize(horizontal: false, vertical: true)
                    }.padding(.leading, CGFloat(item.depth) * 8)
                }
            }.accessibilityIdentifier("watch.rich.list")
        case .code(let language, let text, let symbol):
            WatchCodePreview(text: text, language: language, symbol: symbol) { sheet = .code(language: language, text: text, symbol: symbol) }
        case .quote(let label, let text):
            HStack(alignment: .top, spacing: 5) {
                RoundedRectangle(cornerRadius: 1).fill(Color.secondary.opacity(0.7)).frame(width: 2)
                VStack(alignment: .leading, spacing: 1) {
                    if let label { Text(label).font(.caption2.weight(.semibold)).foregroundStyle(.secondary) }
                    Text(text).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }.fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("watch.rich.quote")
        case .table(let table, let preview):
            WatchTablePreview(table: table, cells: preview) { sheet = .table(table) }
        case .rule:
            Rectangle().fill(Color.secondary.opacity(0.35)).frame(height: 0.5).padding(.vertical, 2)
        case .image(let alt, let url):
            if let url {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image): image.resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 10))
                    case .failure: WatchOnPhoneCard(kind: "Image", detail: alt) { phoneTarget = chat.at(message: message.id) }
                    default: ProgressView().frame(maxWidth: .infinity, minHeight: 40)
                    }
                }.accessibilityLabel(alt.isEmpty ? "Image" : alt)
            } else {
                WatchOnPhoneCard(kind: "Image", detail: alt) { phoneTarget = chat.at(message: message.id) }
            }
        case .link(let url):
            Button { sheet = .link(url) } label: {
                Label(WatchLinkTarget.label(url), systemImage: "link").font(.caption2).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.glass).buttonBorderShape(.roundedRectangle(radius: 12)).controlSize(.small)
            .accessibilityIdentifier("watch.rich.link")
        case .unsupported(let kind, let detail):
            WatchOnPhoneCard(kind: kind, detail: detail) { phoneTarget = chat.at(message: message.id) }
        }
    }

    private func label(_ text: String, _ first: Bool) -> String { first ? "\(speaker): \(text)" : text }
}

/// What a bubble opens on top of the chat.
enum WatchRichSheet: Identifiable {
    case link(URL)
    case table(WatchRichTable)
    case code(language: String?, text: String, symbol: String)
    /// The whole message ("Show more").
    case message

    var id: String {
        switch self {
        case .link(let url): "link:" + url.absoluteString
        case .table: "table"
        case .code: "code"
        case .message: "message"
        }
    }
}

extension URL: @retroactive Identifiable { public var id: String { absoluteString } }

nonisolated enum WatchStyle {
    /// Inline Markdown with code spans in monospace and links tinted and underlined.
    static func inline(_ markdown: String) -> AttributedString {
        var text = WatchInline.attributed(markdown)
        for run in text.runs {
            if run.inlinePresentationIntent?.contains(.code) == true {
                text[run.range].font = .system(size: 12, design: .monospaced)
            }
            if run.link != nil {
                text[run.range].foregroundColor = .cyan
                text[run.range].underlineStyle = .single
            }
        }
        return text
    }
}

/// The small mark in a preview's corner that says a tap opens it bigger.
private struct WatchExpandMark: View {
    var body: some View {
        Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(.system(size: 8, weight: .semibold)).foregroundStyle(.secondary)
            .padding(3)
            .background(Color.white.opacity(0.12), in: Circle())
            .accessibilityHidden(true)
    }
}

/// "Show more" under a long message's first blocks.
private struct WatchShowMore: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text("Show more").font(.caption2.weight(.semibold))
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
            }
            .foregroundStyle(.tint)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Color.white.opacity(0.1), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("watch.rich.more")
    }
}

/// A code block (or a formula) in a bubble: its first lines, cut short, still. A tap opens all of it.
private struct WatchCodePreview: View {
    let text: String
    let language: String?
    let symbol: String
    let open: () -> Void

    var body: some View {
        let preview = WatchRichPreview.codeLines(text)
        Button(action: open) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if let language, !language.isEmpty {
                        Label(language, systemImage: symbol).font(.system(size: 9).weight(.medium)).foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    WatchExpandMark()
                }
                Text(preview.lines.joined(separator: "\n")).font(.system(size: 10, design: .monospaced))
                    .lineLimit(WatchRichPreview.codeLineCount).frame(maxWidth: .infinity, alignment: .leading)
                if preview.more > 0 {
                    Text("\(preview.more) more lines").font(.system(size: 9)).foregroundStyle(.secondary)
                }
            }
            .padding(5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(language.map { "\($0) code" } ?? "Code")
        .accessibilityHint("Opens the whole code")
        .accessibilityIdentifier("watch.rich.code")
    }
}

/// A table in a bubble: the header and first rows of its first columns, one line each, still. A tap opens all of it.
private struct WatchTablePreview: View {
    let table: WatchRichTable
    let cells: [[AttributedString]]
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 3) {
                Grid(alignment: .topLeading, horizontalSpacing: 5, verticalSpacing: 2) {
                    ForEach(Array(cells.enumerated()), id: \.offset) { row, line in
                        GridRow {
                            ForEach(Array(line.enumerated()), id: \.offset) { _, cell in
                                Text(cell).font(row == 0 ? .system(size: 10, weight: .semibold) : .system(size: 10))
                                    .foregroundStyle(row == 0 ? .secondary : .primary)
                                    .lineLimit(1)
                            }
                        }
                        if row == 0 { Divider().gridCellUnsizedAxes(.horizontal) }
                    }
                }
                // The expand mark sits in its own line under the grid, never over a header.
                HStack(spacing: 4) {
                    if let summary = WatchRichPreview.tableSummary(table) {
                        Text(summary).font(.system(size: 9)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    WatchExpandMark()
                }
            }
            .padding(5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipped()
            .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Table, \(table.columns) columns, \(table.rows.count) rows")
        .accessibilityHint("Opens the whole table")
        .accessibilityIdentifier("watch.rich.table")
    }
}

/// The whole table on top of the chat, scrolled with the Digital Crown: a grid up to three columns, else one card per
/// row (the first cell its title, the others "Header: value"). The system's X closes it.
private struct WatchTableSheet: View {
    let table: WatchRichTable
    var body: some View {
        ScrollView {
            WatchTableView(table: table, large: true).padding(.horizontal, 2)
        }
        .accessibilityIdentifier("watch.rich.table.sheet")
    }
}

/// The whole code on top of the chat: monospace, lines wrapped, scrolled with the Digital Crown. "Wrap" off keeps the
/// lines whole and lets them scroll sideways.
private struct WatchCodeSheet: View {
    let text: String
    let language: String?
    let symbol: String
    @State private var wrap = true

    var body: some View {
        ScrollView(wrap ? .vertical : [.vertical, .horizontal]) {
            VStack(alignment: .leading, spacing: 6) {
                Button { wrap.toggle() } label: {
                    Label(wrap ? "Wrap: On" : "Wrap: Off", systemImage: "text.alignleft").font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.white.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("watch.rich.code.wrap")
                WatchCodeFull(text: text, language: language, symbol: symbol, wrap: wrap)
            }
            .padding(.horizontal, 2)
        }
        .accessibilityIdentifier("watch.rich.code.sheet")
    }
}

/// All of a code block's lines (up to a cap), monospace, wrapped unless asked not to.
private struct WatchCodeFull: View {
    let text: String
    let language: String?
    let symbol: String
    var wrap = true
    private static let maxLines = 500

    var body: some View {
        let lines = text.components(separatedBy: "\n")
        VStack(alignment: .leading, spacing: 2) {
            if let language, !language.isEmpty {
                Label(language, systemImage: symbol).font(.system(size: 9).weight(.medium)).foregroundStyle(.secondary)
            }
            Text(lines.prefix(Self.maxLines).joined(separator: "\n")).font(.system(size: 11, design: .monospaced))
                .fixedSize(horizontal: !wrap, vertical: true)
            if lines.count > Self.maxLines {
                Text("… \(lines.count - Self.maxLines) more lines").font(.system(size: 9)).foregroundStyle(.secondary)
            }
        }
        .padding(5)
        .frame(maxWidth: wrap ? .infinity : nil, alignment: .leading)
        .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// A table drawn in full (the sheets): a grid up to three columns, else one card per row.
private struct WatchTableView: View {
    let table: WatchRichTable
    var large = false

    var body: some View {
        switch WatchTableLayout.layout(table) {
        case .grid:
            Grid(alignment: .topLeading, horizontalSpacing: 6, verticalSpacing: 3) {
                GridRow {
                    ForEach(Array(table.header.enumerated()), id: \.offset) { index, cell in
                        Text(WatchStyle.inline(cell)).font((large ? Font.caption : .caption2).weight(.semibold)).foregroundStyle(.secondary)
                            .gridColumnAlignment(alignment(index))
                    }
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { index, cell in
                            Text(WatchStyle.inline(cell)).font(large ? .footnote : .caption2).fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(textAlignment(index))
                        }
                    }
                }
            }
            .padding(5).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityIdentifier("watch.rich.table.grid")
        case .cards(let cards):
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(Array(cards.enumerated()), id: \.offset) { _, card in
                    VStack(alignment: .leading, spacing: 1) {
                        if !card.title.isEmpty { Text(WatchStyle.inline(card.title)).font((large ? Font.footnote : .caption).weight(.semibold)) }
                        ForEach(Array(card.fields.enumerated()), id: \.offset) { _, field in
                            (Text(field.label.isEmpty ? "" : field.label + ": ").foregroundStyle(.secondary) + Text(WatchStyle.inline(field.value)))
                                .font(large ? .caption : .caption2).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(6).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
                }
            }.accessibilityIdentifier("watch.rich.tablecards")
        }
    }

    private func alignment(_ column: Int) -> HorizontalAlignment {
        switch table.alignments.indices.contains(column) ? table.alignments[column] : .leading {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    private func textAlignment(_ column: Int) -> TextAlignment {
        switch table.alignments.indices.contains(column) ? table.alignments[column] : .leading {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }
}

/// A card of the bot's tool call (an alert, a draft, a product, a flight, a hotel) or one the watch can't draw.
struct WatchCardView: View {
    let card: WatchCard
    let onPhone: () -> Void

    var body: some View {
        if card.kind == .unsupported {
            WatchOnPhoneCard(kind: card.title, detail: "", action: onPhone)
        } else {
            HStack(alignment: .top, spacing: 5) {
                if let image = card.image {
                    AsyncImage(url: image) { $0.resizable().scaledToFill() } placeholder: { Color.gray.opacity(0.3) }
                        .frame(width: 30, height: 30).clipShape(RoundedRectangle(cornerRadius: 6))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Label(card.label, systemImage: card.symbol).font(.system(size: 9).weight(.medium)).foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(card.title).font(.caption.weight(.semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    if !card.subtitle.isEmpty { Text(card.subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                    if !card.detail.isEmpty {
                        Text(card.detail).font(.caption2).lineLimit(card.kind == .alert || card.kind == .draft ? 4 : 2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !card.trailing.isEmpty { Text(card.trailing).font(.caption2.weight(.semibold)).foregroundStyle(.tint) }
                }
            }
            .padding(6).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("watch.rich.card")
        }
    }
}

/// "Open on iPhone": the small card for what the watch doesn't draw.
struct WatchOnPhoneCard: View {
    let kind: String
    let detail: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "iphone").font(.caption2)
                VStack(alignment: .leading, spacing: 0) {
                    Text(kind).font(.caption2.weight(.semibold)).lineLimit(1)
                    Text(detail.isEmpty ? "Open on iPhone" : "\(detail) · Open on iPhone").font(.system(size: 9)).foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.glass).buttonBorderShape(.roundedRectangle(radius: 12)).controlSize(.small)
        .accessibilityIdentifier("watch.rich.onphone")
        .accessibilityLabel("\(kind). Open on iPhone")
    }
}

/// A web address: open it here, or on the iPhone's browser.
private struct WatchLinkSheet: View {
    let url: URL
    let open: () -> Void
    let onPhone: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Label(WatchLinkTarget.label(url), systemImage: "link").font(.footnote.weight(.semibold)).lineLimit(1)
                Text(url.absoluteString).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(4)
                Button(action: onPhone) { Label("Open on iPhone", systemImage: "iphone").frame(maxWidth: .infinity) }
                    .buttonStyle(.glassProminent).controlSize(.small).accessibilityIdentifier("watch.link.iphone")
                Button(action: open) { Label("Open here", systemImage: "applewatch").frame(maxWidth: .infinity) }
                    .buttonStyle(.glass).controlSize(.small).accessibilityIdentifier("watch.link.here")
            }
        }
    }
}

/// What to do on the iPhone for Handoff to show: shown while the activity is on offer.
struct WatchOnPhoneSheet: View {
    let web: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                Image(systemName: "iphone.gen3.radiowaves.left.and.right").font(.title3)
                Text("On your iPhone").font(.footnote.weight(.semibold))
                Text(web ? "Wake it and swipe up from the Safari icon at the bottom of the Lock Screen, or tap it in the app switcher."
                         : "Wake it and swipe up from the Hermes HQ icon at the bottom of the Lock Screen, or tap it in the app switcher.")
                    .font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Text("Needs Handoff on, and both devices nearby.").font(.system(size: 9)).foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }.frame(maxWidth: .infinity)
        }.accessibilityIdentifier("watch.onphone.sheet")
    }
}
