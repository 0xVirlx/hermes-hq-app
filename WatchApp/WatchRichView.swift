import SwiftUI

// A message's words and cards as the watch draws them (#1149 v4). Small type, tight gaps. What the iPhone draws that
// the watch can't yet (a diagram, a file, a card of a kind the watch doesn't know) is a small "Open on iPhone" card:
// a tap advertises a Handoff activity (`WatchOpenTarget`) naming this chat and this message, which the iPhone offers
// on its Lock Screen and in its app switcher.

struct WatchRichView: View {
    let message: WatchMessage
    /// "You" or the bot's name: what VoiceOver says before the first words.
    let speaker: String
    /// The chat this message is in (its row is added per message).
    let chat: WatchOpenTarget

    @State private var link: URL?
    @State private var phoneTarget: WatchOpenTarget?
    @State private var webURL: URL?
    @Environment(\.openURL) private var openURL

    private var blocks: [WatchRichBlock] { WatchRichText.blocks(message.text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(blocks.prefix(WatchRichText.maxBlocks).enumerated()), id: \.offset) { index, block in
                blockView(block, first: index == 0)
            }
            ForEach(Array(message.cards.enumerated()), id: \.offset) { _, card in
                WatchCardView(card: card) { phoneTarget = chat.at(message: message.id) }
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            if WatchLinkTarget.openable(url) { link = url }
            return .handled
        })
        .sheet(item: $link) { url in
            WatchLinkSheet(url: url, open: { openURL(url) }, onPhone: { webURL = url; link = nil })
        }
        .sheet(isPresented: Binding(get: { phoneTarget != nil }, set: { if !$0 { phoneTarget = nil } })) {
            WatchOnPhoneSheet(web: false)
        }
        .sheet(isPresented: Binding(get: { webURL != nil }, set: { if !$0 { webURL = nil } })) {
            WatchOnPhoneSheet(web: true)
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

    @ViewBuilder private func blockView(_ block: WatchRichBlock, first: Bool) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(WatchStyle.inline(text))
                .font(level <= 1 ? .footnote.weight(.bold) : level == 2 ? .footnote.weight(.semibold) : .caption.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityLabel(label(plain(text), first))
        case .paragraph(let text):
            Text(WatchStyle.inline(text)).font(.footnote).fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(label(plain(text), first))
        case .list(let items):
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(item.marker).font(.footnote).foregroundStyle(.secondary)
                        Text(WatchStyle.inline(item.text)).font(.footnote).fixedSize(horizontal: false, vertical: true)
                    }.padding(.leading, CGFloat(item.depth) * 8)
                }
            }.accessibilityIdentifier("watch.rich.list")
        case .code(let language, let text, _):
            WatchCodeView(text: text, language: language, symbol: "chevron.left.forwardslash.chevron.right")
        case .math(let source):
            WatchCodeView(text: source, language: "Math", symbol: "function")
        case .quote(let label, let text):
            HStack(alignment: .top, spacing: 5) {
                RoundedRectangle(cornerRadius: 1).fill(Color.secondary.opacity(0.7)).frame(width: 2)
                VStack(alignment: .leading, spacing: 1) {
                    if let label { Text(label).font(.caption2.weight(.semibold)).foregroundStyle(.secondary) }
                    Text(WatchStyle.inline(text)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }.fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("watch.rich.quote")
        case .table(let table):
            WatchTableView(table: table)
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
            Button { link = url } label: {
                Label(WatchLinkTarget.label(url), systemImage: "link").font(.caption2).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.glass).buttonBorderShape(.roundedRectangle(radius: 12)).controlSize(.small)
            .accessibilityIdentifier("watch.rich.link")
        case .unsupported(let kind, let detail):
            WatchOnPhoneCard(kind: kind, detail: detail) { phoneTarget = chat.at(message: message.id) }
        }
    }

    private func plain(_ markdown: String) -> String { String(WatchInline.attributed(markdown).characters) }
    private func label(_ text: String, _ first: Bool) -> String { first ? "\(speaker): \(text)" : text }
}

extension URL: @retroactive Identifiable { public var id: String { absoluteString } }

enum WatchStyle {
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

private struct WatchCodeView: View {
    let text: String
    let language: String?
    let symbol: String
    private static let maxLines = 120

    var body: some View {
        let lines = text.components(separatedBy: "\n")
        let shown = lines.prefix(Self.maxLines).joined(separator: "\n")
        VStack(alignment: .leading, spacing: 2) {
            if let language, !language.isEmpty {
                Label(language, systemImage: symbol).font(.system(size: 9).weight(.medium)).foregroundStyle(.secondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                Text(shown).font(.system(size: 11, design: .monospaced)).fixedSize(horizontal: true, vertical: true)
            }
            if lines.count > Self.maxLines {
                Text("… \(lines.count - Self.maxLines) more lines").font(.system(size: 9)).foregroundStyle(.secondary)
            }
        }
        .padding(5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityIdentifier("watch.rich.code")
    }
}

private struct WatchTableView: View {
    let table: WatchRichTable

    var body: some View {
        switch WatchTableLayout.layout(table) {
        case .grid:
            Grid(alignment: .topLeading, horizontalSpacing: 6, verticalSpacing: 2) {
                GridRow {
                    ForEach(Array(table.header.enumerated()), id: \.offset) { index, cell in
                        Text(WatchStyle.inline(cell)).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            .gridColumnAlignment(alignment(index))
                    }
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { index, cell in
                            Text(WatchStyle.inline(cell)).font(.caption2).fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(textAlignment(index))
                        }
                    }
                }
            }
            .padding(5).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityIdentifier("watch.rich.table")
        case .cards(let cards):
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(cards.enumerated()), id: \.offset) { _, card in
                    VStack(alignment: .leading, spacing: 1) {
                        if !card.title.isEmpty { Text(WatchStyle.inline(card.title)).font(.caption.weight(.semibold)) }
                        ForEach(Array(card.fields.enumerated()), id: \.offset) { _, field in
                            (Text(field.label.isEmpty ? "" : field.label + ": ").foregroundStyle(.secondary) + Text(WatchStyle.inline(field.value)))
                                .font(.caption2).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(5).frame(maxWidth: .infinity, alignment: .leading)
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
