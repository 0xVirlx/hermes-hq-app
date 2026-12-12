import SwiftUI
import WatchKit

@main struct HermesWatchApp: App {
    @State private var store = WatchStore.launch()

    var body: some Scene {
        WindowGroup {
            WatchRootView(store: store)
                // The app's dark appearance accent (ThemeTrait), without importing UIKit.
                .tint(Color(red: 107 / 255, green: 176 / 255, blue: 1))
        }
    }
}

enum WatchPalette {
    /// A deeper blue than the app accent, so white text stays readable on prominent glass.
    static let strong = Color(red: 0.10, green: 0.42, blue: 0.92)
}

private enum WatchRoute: Hashable {
    case bots
    case settings
    case chat(bot: String, conversation: String, title: String)
    case thread(bot: String, conversation: String, title: String)

    init(bot: String, conversation: String, title: String, isThread: Bool = false) {
        self = isThread ? .thread(bot: bot, conversation: conversation, title: title) : .chat(bot: bot, conversation: conversation, title: title)
    }
    var bot: String {
        switch self { case .bots, .settings: ""; case .chat(let bot, _, _), .thread(let bot, _, _): bot }
    }
    var conversation: String {
        switch self { case .bots, .settings: ""; case .chat(_, let id, _), .thread(_, let id, _): id }
    }
    var title: String {
        switch self { case .bots, .settings: ""; case .chat(_, _, let title), .thread(_, _, let title): title }
    }
    var isThread: Bool { if case .thread = self { true } else { false } }
}

/// The bot's image; the initial is only a fallback while there is no image.
private struct WatchAvatarView: View {
    let bot: WatchBot?
    let name: String
    var size: CGFloat

    var body: some View {
        Group {
            switch bot?.avatar {
            case .asset(let asset):
                Image(asset).resizable().scaledToFill()
            case .remote(let url):
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() } else { initial }
                }
            case nil:
                initial
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityLabel(name)
    }

    private var initial: some View {
        Text(bot?.initial ?? String(name.prefix(1)).uppercased())
            .font(.system(size: size * 0.45, weight: .semibold, design: .rounded))
            .frame(width: size, height: size)
            .background(Color.accentColor.opacity(0.3))
    }
}

private struct WatchBotTile: View {
    let bot: WatchBot

    var body: some View {
        VStack(spacing: 6) {
            WatchAvatarView(bot: bot, name: bot.name, size: 104)
                .overlay(alignment: .topTrailing) {
                    if bot.unread > 0 {
                        Text("\(bot.unread)").font(.caption.bold())
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .glassEffect(.regular.tint(.blue), in: .capsule)
                            .offset(x: 6, y: -2)
                            .accessibilityLabel("\(bot.unread) unread")
                    }
                }
            Text(bot.name).font(.headline)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

private struct WatchRootView: View {
    let store: WatchStore
    @State private var path: [WatchRoute] = []
    private var navigationState: WatchRoute { path.last ?? .bots }

    var body: some View {
        Group {
            if let notice = store.appState.notice {
                WatchNoticeView(notice: notice, retryPhase: store.retryPhase) { store.tryAgain() }
            } else {
                botsList
            }
        }
        .onOpenURL { url in
            guard url.scheme == "hermeshq-watch", url.host == "bots" else { return }
            if navigationState != .bots { path = [] }
        }
    }

    private var botsList: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(store.bots) { bot in
                        NavigationLink(value: WatchRoute(bot: bot.id, conversation: bot.id, title: bot.name)) {
                            WatchBotTile(bot: bot)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(bot.unread > 0 ? "\(bot.name), \(bot.unread) unread" : bot.name)
                        .accessibilityIdentifier("watch.bot.\(bot.id)")
                    }
                }
            }
            // The environment (account or gateway) sits on the clock's row, on the left.
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Text(store.environmentName).font(.footnote).foregroundStyle(Color.white.opacity(0.6))
                        .offset(y: -10)
                        .accessibilityIdentifier("watch.environment")
                }
                // Settings: a small glass button in the bottom-trailing corner.
                ToolbarItemGroup(placement: .bottomBar) {
                    Spacer()
                    Button { path.append(.settings) } label: { WatchCornerIcon(symbol: "gearshape.fill") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Settings").accessibilityIdentifier("watch.settings")
                }
            }
            .navigationDestination(for: WatchRoute.self) { route in
                if route == .settings {
                    WatchSettingsView(store: store)
                } else {
                    WatchChatView(store: store, route: route) { path.append($0) }
                }
            }
            #if DEBUG
            .onAppear {
                guard path.isEmpty, let screen = WatchDemoScreen(arguments: ProcessInfo.processInfo.arguments) else { return }
                switch screen {
                case .approval: path = [.init(bot: "nova", conversation: "nova", title: "Nova")]
                case .question: path = [.init(bot: "scout", conversation: "scout", title: "Scout")]
                case .thread: path = [.init(bot: "atlas", conversation: "atlas", title: "Atlas"), .init(bot: "atlas", conversation: "weekend-thread", title: "Atlas", isThread: true)]
                case .working, .streaming:
                    path = [.init(bot: "scout", conversation: "scout", title: "Scout")]
                    store.startReply(to: "A short plan", in: "scout")
                case .chat, .details, .history, .historyCap: path = [.init(bot: "atlas", conversation: "atlas", title: "Atlas")]
                case .settings: path = [.settings]
                case .bots, .empty, .emptySSH, .unreachable, .unreachableTailscale: break
                }
            }
            #endif
        }
    }
}

/// Full screen in place of the bots list when there is no gateway the watch can use, or it didn't answer. Not a
/// sheet and no title. Its one button (Try Again) sits in the bottom toolbar, in the space the rounded corners leave.
/// If symbol, title and sentence don't fit above it (a long sentence on the smallest watch), the symbol goes first;
/// only a large text size falls back to a scrolling column.
private struct WatchNoticeView: View {
    let notice: WatchNotice
    var retryPhase: WatchRetryPhase = .idle
    var act: () -> Void = {}

    var body: some View {
        NavigationStack {
            ViewThatFits(in: .vertical) {
                content(showsSymbol: true)
                content(showsSymbol: false)
                ScrollView { content(showsSymbol: true) }
            }
            .toolbar {
                if let action = notice.action {
                    ToolbarItem(placement: .bottomBar) {
                        Button(action: act) {
                            if retryPhase == .trying { ProgressView() } else { Text(action.title) }
                        }
                        .buttonStyle(.glass)
                        .disabled(retryPhase == .trying)
                        .accessibilityLabel(action.title)
                        .accessibilityIdentifier("watch.notice.action")
                    }
                }
            }
        }
    }

    private func content(showsSymbol: Bool) -> some View {
        VStack(spacing: 4) {
            if showsSymbol {
                Image(systemName: notice.symbol).font(.title3).foregroundStyle(.tint)
                    .accessibilityHidden(true)
            }
            Text(notice.title).font(.headline).multilineTextAlignment(.center)
                .accessibilityIdentifier("watch.notice.title")
            Text(notice.message).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .accessibilityIdentifier("watch.notice.message")
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
    }
}

private struct WatchChatView: View {
    let store: WatchStore
    let route: WatchRoute
    let open: (WatchRoute) -> Void
    @State private var presentation: WatchChatPresentation = .none
    private var phoneHint: Bool {
        get { presentation == .phoneHint }
        nonmutating set { presentation = newValue ? .phoneHint : .none }
    }
    private func presenting(_ value: WatchChatPresentation) -> Binding<Bool> {
        Binding(get: { presentation == value }, set: { showing in
            if showing { presentation = value }
            else { presentation = presentation.dismissing(value) }
        })
    }
    @State private var dictation = WatchDictation()
    @State private var scrollState: WatchScrollState = .atEnd
    @State private var scrollRequest = 0
    /// A chat opens at its end, the newest message, as on the iPhone. Jumps go by edge, never to a marker.
    @State private var position = ScrollPosition(idType: String.self, edge: .bottom)
    /// The chat has been placed at its end once: reaching the top after that is the person's own scrolling.
    @State private var settled = false
    /// While an older page is on its way, what is on screen stays put (not observed: it changes every frame).
    @State private var olderPage = OlderPageHold()
    private var bot: WatchBot? { store.bot(route.bot) }

    /// The bot's face in the bottom bar's centre, and the down arrow that takes its place: as small as the corner
    /// buttons beside them.
    private var face: CGFloat { WatchCornerIcon.side }
    /// How far from the end still counts as "at the end" (the bar's own room is the scroll view's safe area).
    private let endSlack: CGFloat = 24

    var body: some View {
        Group {
            ScrollView {
                // Not lazy: at most 200 messages, and exact heights keep the end and an older page from jumping.
                VStack(alignment: .leading, spacing: 12) {
                    Text("\(route.isThread ? "Thread" : "Main chat") · \(store.environmentName)")
                        .font(.caption2).foregroundStyle(.secondary)
                    historyRow
                    ForEach(store.messages(in: route.conversation)) { message in
                        messageView(message)
                            .id(message.id)
                    }
                    if dictation.phase.hasBubble {
                        HStack {
                            Spacer(minLength: 20)
                            Group {
                                if dictation.phase == .transcribing {
                                    Text("Transcribing…").font(.body)
                                } else {
                                    // What the microphone heard, newest on the right; still while the countdown runs.
                                    HStack(spacing: 3) {
                                        ForEach(Array(dictation.levels.enumerated()), id: \.offset) { _, level in
                                            Capsule().fill(.white).frame(width: 4, height: 5 + 23 * level)
                                        }
                                    }
                                    .frame(height: 32)
                                    .animation(.linear(duration: 0.1), value: dictation.levels)
                                    .accessibilityLabel(store.local.autoSend && dictation.countdown.progress > 0 ? "Sending after silence" : "Listening")
                                }
                            }
                            .padding(12)
                            .glassEffect(.regular.tint(WatchPalette.strong), in: RoundedRectangle(cornerRadius: 16))
                        }.accessibilityIdentifier("watch.dictation.bubble")
                    }
                    if store.working.contains(route.conversation) {
                        Text("Working…").font(.caption).foregroundStyle(.secondary)
                            .accessibilityIdentifier("watch.working")
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 6)
            }
            .scrollPosition($position)
            .alert(dictation.failure?.title ?? "", isPresented: Binding(
                get: { dictation.failure != nil },
                set: { if !$0 { dictation.dismissFailure() } }
            )) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(dictation.failure?.message ?? "")
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            // A reply growing at the end and an older page arriving at the top both keep what is on screen in place.
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            // The person scrolled up to the top: the next older page (never on its own, never past the cap).
            .onScrollGeometryChange(for: Bool.self) { (geometry: ScrollGeometry) -> Bool in
                geometry.visibleRect.minY < 60 && geometry.contentSize.height > geometry.containerSize.height
            } action: { (_: Bool, nearTop: Bool) in
                nearTopChanged(nearTop)
            }
            // Rows added above (the spinner, then the older page) push the offset down by their height, so the
            // messages on screen don't move.
            .onScrollGeometryChange(for: WatchScrollSpot.self) { (geometry: ScrollGeometry) -> WatchScrollSpot in
                WatchScrollSpot(height: geometry.contentSize.height, offset: geometry.contentOffset.y)
            } action: { (old: WatchScrollSpot, new: WatchScrollSpot) in
                holdOlderPage(old, new)
            }
            // The first page arrived (a live chat opens empty): start at its end.
            .onChange(of: store.history(in: route.conversation) == .loading) { (_: Bool, loading: Bool) in
                if !loading { position.scrollTo(edge: .bottom) }
            }
            .onScrollGeometryChange(for: WatchScrollState.self) { geometry -> WatchScrollState in
                let remaining = geometry.contentSize.height + geometry.contentInsets.bottom - geometry.visibleRect.maxY
                return remaining > endSlack ? WatchScrollState.moreBelow : WatchScrollState.atEnd
            } action: { _, state in scrollState = state }
            // Text passing under the bar fades out instead of showing through its buttons; only as tall as the bar.
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.clear, .black.opacity(0.92)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 56).ignoresSafeArea(edges: .bottom).allowsHitTesting(false)
            }
            // The system bottom bar: toolbar-sized buttons in the display's corners, kept inside its rounded edge,
            // and the transcript ends above it.
            .toolbar {
                ToolbarItemGroup(placement: .bottomBar) {
                    composer { withAnimation { position.scrollTo(edge: .bottom) } }
                }
            }
            .onChange(of: scrollRequest) {
                Task {
                    try? await Task.sleep(for: .milliseconds(150))
                    position.scrollTo(edge: .bottom)
                    try? await Task.sleep(for: .milliseconds(300))
                    settled = true
                }
            }
            .onChange(of: store.working.contains(route.conversation)) { scrollRequest += 1 }
            // The card becomes a taller receipt: keep it clear of the bottom bar.
            .onChange(of: store.pendingApproval(in: route.conversation) == nil) { scrollRequest += 1 }
            .onChange(of: store.pendingQuestion(in: route.conversation) == nil) { scrollRequest += 1 }
            .onChange(of: store.messages(in: route.conversation).last?.text) {
                // Follow a reply while it is being written.
                if store.working.contains(route.conversation) { scrollRequest += 1 }
            }
            .onChange(of: dictation.phase) { _, phase in
                if phase.hasBubble { scrollRequest += 1 }
            }
            .onDisappear { dictation.cancel(); store.close(route.conversation) }
            .onAppear {
                store.open(route.conversation)
                store.markRead(route.conversation)
                #if DEBUG
                if demoScroll() { return }
                #endif
                // Once the rows have their real heights: the end, as on the iPhone.
                scrollRequest += 1
            }
            // A new message at the end (a refresh, a reply): followed while the person is at the end.
            .onChange(of: store.messages(in: route.conversation).last?.id) {
                if scrollState == .atEnd { scrollRequest += 1 }
            }
        }
        .navigationTitle(route.title)
        .alert("Show on iPhone", isPresented: presenting(.phoneHint)) {
            Button("OK", role: .cancel) { }
        } message: { Text("Open this chat in Hermes HQ on your iPhone. This demo does not transfer content.") }
        .watchQuestionSheet($presentation, question: store.latestQuestion(in: route.conversation)) {
            store.answer($0, toQuestion: store.latestQuestion(in: route.conversation)?.id ?? "", in: route.conversation)
        }
        .sheet(isPresented: Binding(
            get: { presentation == .approvalMore && store.pendingApproval(in: route.conversation) != nil },
            set: { if !$0 && presentation == .approvalMore { presentation = .none } }
        )) {
            WatchApprovalMoreSheet(decide: decide)
        }
        .sheet(isPresented: Binding(
            get: { presentation.isApprovalSheet && store.pendingApproval(in: route.conversation) != nil },
            set: { if !$0 && presentation.isApprovalSheet { presentation = .none } }
        )) {
            if let message = store.pendingApproval(in: route.conversation) { approvalSheet(message) }
        }
    }

    /// Only the person's own scrolling reads older pages, never the first layout before the chat is at its end.
    private func nearTopChanged(_ nearTop: Bool) {
        guard nearTop, settled, store.history(in: route.conversation) == .more else { return }
        olderPage.waiting = true
        store.loadOlder(in: route.conversation)
    }

    private func holdOlderPage(_ old: WatchScrollSpot, _ new: WatchScrollSpot) {
        guard olderPage.waiting else { return }
        if new.height != old.height {
            let target = old.offset + (new.height - old.height)
            if abs(new.offset - target) > 1 { position.scrollTo(y: target) }
        }
        if store.history(in: route.conversation) != .loadingOlder { olderPage.waiting = false }
    }

    #if DEBUG
    /// DEBUG screens that start somewhere other than the end of the chat. True when the screen placed the chat itself.
    private func demoScroll() -> Bool {
        guard let screen = WatchDemoScreen(arguments: ProcessInfo.processInfo.arguments) else { return false }
        switch screen {
        case .details:
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                position.scrollTo(id: "details", anchor: .top)
            }
            return true
        case .historyCap:
            // Read older pages as scrolling to the top would, until the cap, then show the top.
            Task {
                for _ in 0..<100 {
                    let status = store.history(in: route.conversation)
                    if status == .capped || status == .complete { break }
                    if status == .more { store.loadOlder(in: route.conversation) }
                    try? await Task.sleep(for: .milliseconds(100))
                }
                try? await Task.sleep(for: .milliseconds(300))
                position.scrollTo(edge: .top)
            }
            return true
        default:
            return false
        }
    }
    #endif

    /// Above the oldest message shown: the first page or an older one on its way, or the note that the cap is reached.
    @ViewBuilder private var historyRow: some View {
        switch store.history(in: route.conversation) {
        case .loading, .loadingOlder:
            ProgressView().frame(maxWidth: .infinity).accessibilityIdentifier("watch.history.loading")
        case .capped:
            Text(WatchHistory.cappedNote)
                .font(.caption2).foregroundStyle(.secondary)
                .accessibilityIdentifier("watch.history.capped")
        case .more, .complete:
            EmptyView()
        }
    }

    /// A compact request: tapping it opens the approval sheet. It carries no decision buttons.
    private func approvalCard(_ message: WatchMessage) -> some View {
        Button { presentation = .approvalSheet } label: {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.shield.fill").font(.body).foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Approval needed").font(.footnote.bold()).lineLimit(1).minimumScaleFactor(0.8)
                    Text(message.commandSummary).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .contentShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 18))
        .accessibilityLabel("Approval needed")
        .accessibilityHint("Opens the request")
        .accessibilityIdentifier("watch.approval.card")
    }

    /// Full-screen request: the whole command, then the decisions. No chat bar here, so nothing is covered.
    private func approvalSheet(_ message: WatchMessage) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Approval needed", systemImage: "exclamationmark.shield.fill")
                        .font(.headline).foregroundStyle(.orange)
                    Text(message.text).font(.footnote)
                    Text(message.command ?? "").font(.caption.monospaced())
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14))
                    Text("Demo approval · nothing will run").font(.caption2).foregroundStyle(.secondary)
                    // Small screen, small controls: compact glass capsules, not the system's full-height buttons.
                    WatchSheetButton(title: WatchApprovalChoice.runOnce.buttonTitle, tint: WatchPalette.strong) { decide(.runOnce) }
                        .accessibilityIdentifier("watch.approval.run")
                    WatchSheetButton(title: WatchApprovalChoice.reject.buttonTitle, tint: .red.opacity(0.6)) { decide(.reject) }
                        .accessibilityIdentifier("watch.approval.reject")
                    WatchSheetButton(title: "More…") { presentation = .approvalOptions }
                        .accessibilityIdentifier("watch.approval.more")
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, 6)
            }
            // The sheet's scroll view has uneven side insets (more on the trailing side, most on the 49 mm watch),
            // which pushed the full-width buttons off centre: ignore them and set even margins on both sides.
            .contentMargins(.horizontal, 10, for: .scrollContent)
            .ignoresSafeArea(.container, edges: [.bottom, .horizontal])
        }
        .confirmationDialog("More…", isPresented: presenting(.approvalOptions), titleVisibility: .visible) {
            Button(WatchApprovalChoice.allowForChat.buttonTitle) { decide(.allowForChat) }
            Button("Always Allow…") {
                Task {
                    try? await Task.sleep(for: .milliseconds(500))
                    if presentation.isApprovalSheet { presentation = .alwaysAllowConfirmation }
                }
            }
            Button("Cancel", role: .cancel) { }
        }
        .confirmationDialog("Always Allow This Command?", isPresented: presenting(.alwaysAllowConfirmation), titleVisibility: .visible) {
            Button(WatchApprovalChoice.alwaysAllow.buttonTitle, role: .destructive) { decide(.alwaysAllow) }
            Button("Cancel", role: .cancel) { }
        } message: { Text("Demo only. No permission is saved and nothing is run.") }
    }

    private func decide(_ choice: WatchApprovalChoice) {
        presentation = .none
        store.approve(choice, in: route.conversation)
    }

    @ViewBuilder private func messageView(_ message: WatchMessage) -> some View {
        if message.note {
            Text(message.text).font(.caption2).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center).multilineTextAlignment(.center)
                .accessibilityIdentifier("watch.note")
        } else if message.approval {
            switch store.local.approvalStyle {
            case .card: approvalCard(message)
            case .inline:
                WatchInlineApproval(message: message, decide: decide, more: { presentation = .approvalMore })
            }
        } else if message.question != nil {
            WatchQuestionEntry(message: message, style: store.local.questionStyle, open: { presentation = .questionSheet },
                               answer: { store.answer($0, toQuestion: message.id, in: route.conversation) },
                               settled: { scrollRequest += 1 })
        } else { bubble(message) }
    }

    private func bubble(_ message: WatchMessage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if message.isUser {
                Text("You").font(.caption2.bold()).foregroundStyle(.secondary)
            } else {
                HStack(spacing: 5) {
                    WatchAvatarView(bot: bot, name: route.title, size: 18)
                    Text(route.title).font(.caption2.bold()).foregroundStyle(.secondary)
                }
            }
            ForEach(Array(WatchMessageFormatter.blocks(message.text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .text(let text):
                    let shown = WatchMessageFormatter.displayMarkdown(text)
                    Text((try? AttributedString(markdown: shown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(shown))
                        .font(.body).fixedSize(horizontal: false, vertical: true)
                case .onPhone(let kind):
                    Button { phoneHint = true } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Label(kind, systemImage: kind == "Code" ? "chevron.left.forwardslash.chevron.right" : "tablecells")
                                .font(.caption)
                            Text("Show on iPhone").font(.caption2)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.glass).buttonBorderShape(.roundedRectangle(radius: 14))
                }
            }
            ForEach(message.attachments, id: \.self) { attachment in
                switch attachment {
                case .image(let name):
                    Button { phoneHint = true } label: {
                        Image("TrailPreview").resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 10))
                    }.buttonStyle(.plain).accessibilityLabel(name)
                case .file(let name):
                    Label(name, systemImage: "doc").font(.caption2).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let thread = message.threadID {
                Button {
                    open(.init(bot: route.bot, conversation: thread, title: route.title, isThread: true))
                } label: {
                    Text("Thread · \(message.replies) replies").font(.caption).frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass).buttonBorderShape(.capsule)
                .accessibilityIdentifier("watch.thread")
            }
        }
        .buttonBorderShape(.capsule)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .glassEffect(message.isUser ? .regular.tint(WatchPalette.strong.opacity(0.8)) : .regular, in: RoundedRectangle(cornerRadius: 18))
        .padding(message.isUser ? .leading : .trailing, 14)
    }

    /// Keyboard (opens the system text input at once) in the leading corner, the bot's face in the centre, the
    /// microphone in the trailing corner. The system bottom bar places them inside the display's rounded corners.
    @ViewBuilder private func composer(scrollToBottom: @escaping () -> Void) -> some View {
        if dictation.phase.showsComposer {
            TextFieldLink(prompt: Text("Message")) {
                corner("keyboard")
            } onSubmit: { text in
                store.send(text, in: route.conversation)
                scrollRequest += 1
            }
            .buttonStyle(.plain).disabled(inputDisabled)
            .accessibilityLabel("Write").accessibilityIdentifier("watch.write")
        } else {
            Button { dictation.cancel() } label: { corner("xmark") }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancel dictation").accessibilityIdentifier("watch.dictation.cancel")
        }
        Spacer()
        if scrollState == .moreBelow && dictation.phase.showsComposer {
            // In the bar's centre, where the face was, so it never covers text or buttons.
            Button(action: scrollToBottom) {
                Image(systemName: "arrow.down").font(.footnote.bold())
                    .frame(width: face, height: face)
                    .glassEffect(.regular.interactive(), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Scroll to bottom").accessibilityIdentifier("watch.jump")
        } else {
            WatchAvatarView(bot: bot, name: route.title, size: face)
                .accessibilityIdentifier("watch.chat.avatar")
        }
        Spacer()
        if dictation.phase.showsComposer && store.dictation == .device {
            // Apple Watch dictation: the system's text input, which offers the microphone.
            TextFieldLink(prompt: Text("Dictate")) {
                corner("mic.fill")
            } onSubmit: { text in
                store.send(text, in: route.conversation)
                scrollRequest += 1
            }
            .buttonStyle(.plain).disabled(inputDisabled)
            .accessibilityLabel("Dictate message").accessibilityIdentifier("watch.dictate")
        } else if dictation.phase.showsComposer {
            // Hermes dictation: the watch records, Hermes transcribes, the words go as a message.
            Button {
                dictation.start(engine: store.dictationEngine(for: route.conversation, autoSend: store.local.autoSend),
                                autoSend: store.local.autoSend) { text in
                    store.send(text, in: route.conversation)
                    scrollRequest += 1
                }
            } label: { corner("mic.fill") }
                .buttonStyle(.plain).disabled(inputDisabled)
                .accessibilityLabel("Dictate message").accessibilityIdentifier("watch.dictate")
        } else {
            Button { dictation.finish() } label: { corner("arrow.up", prominent: true) }
                .buttonStyle(.plain)
                .overlay {
                    // Drawn from the clock, every frame: the ring fills evenly (not a step per microphone reading)
                    // and runs back to empty when speech returns. Not at all with Auto-Send After Silence off.
                    if store.local.autoSend {
                        TimelineView(.animation(paused: !dictation.phase.isCapturing)) { timeline in
                            Circle().trim(from: 0, to: dictation.countdown.progress(at: timeline.date))
                                .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                .rotationEffect(.degrees(-90)).padding(-2)
                        }
                    }
                }
                .accessibilityLabel("Send dictation")
                .accessibilityValue(store.local.autoSend ? "Silence countdown \(Int(dictation.countdown.progress * 100)) percent" : "")
                .accessibilityIdentifier("watch.dictation.send")
                .disabled(dictation.phase == .transcribing)
        }
    }

    private func corner(_ symbol: String, prominent: Bool = false) -> some View {
        WatchCornerIcon(symbol: symbol, prominent: prominent)
    }
    private var inputDisabled: Bool { store.state(in: route.conversation) != .idle }
}

/// The transcript's height and how far it is scrolled, for keeping an older page from moving what is on screen.
private struct WatchScrollSpot: Equatable {
    var height: CGFloat
    var offset: CGFloat
}

/// Set while an older page is on its way. A plain class: changing it must not redraw the chat.
private final class OlderPageHold {
    var waiting = false
}

/// A corner button of a bottom bar, as big as the system's toolbar buttons (Back): 34 pt, 30 pt on the narrowest
/// watches. Glass, white symbol; the dictation send button is tinted.
private struct WatchCornerIcon: View {
    let symbol: String
    var prominent = false
    static var side: CGFloat { WKInterfaceDevice.current().screenBounds.width < 180 ? 30 : 34 }
    private var size: CGFloat { Self.side }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.46, weight: prominent ? .bold : .medium))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .glassEffect(prominent ? .regular.tint(WatchPalette.strong).interactive() : .regular.interactive(), in: Circle())
            .contentShape(Circle().inset(by: -6))
    }
}

/// The watch's own settings: inline requests, auto-send after silence, who turns speech into words.
private struct WatchSettingsView: View {
    let store: WatchStore

    var body: some View {
        List {
            Section {
                Toggle("Inline Approvals", isOn: Binding(get: { store.local.approvals }, set: store.setInlineApprovals))
                    .accessibilityIdentifier("watch.settings.inlineApprovals")
                Toggle("Inline Questions", isOn: Binding(get: { store.local.questions }, set: store.setInlineQuestions))
                    .accessibilityIdentifier("watch.settings.inlineQuestions")
            } footer: {
                Text("Off: a card that opens the request full screen.")
            }
            Section {
                Toggle("Auto-Send After Silence", isOn: Binding(get: { store.local.autoSend }, set: store.setAutoSend))
                    .accessibilityIdentifier("watch.settings.autoSend")
            } footer: {
                Text("Off: a dictation is sent only with Send; X throws it away.")
            }
            Section {
                Picker("Dictation", selection: Binding(get: { store.dictation }, set: { store.chooseDictation($0) })) {
                    ForEach(WatchDictationSource.allCases, id: \.self) { source in
                        Text(source.title).tag(source)
                    }
                }
                .pickerStyle(.navigationLink)
                .accessibilityIdentifier("watch.settings.dictation")
            } footer: {
                Text(store.dictationChoice.origin)
                    .accessibilityIdentifier("watch.settings.origin")
            }
        }
        .navigationTitle("Settings")
    }
}
