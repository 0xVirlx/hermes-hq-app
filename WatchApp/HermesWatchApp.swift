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

private enum WatchPalette {
    /// A deeper blue than the app accent, so white text stays readable on prominent glass.
    static let strong = Color(red: 0.10, green: 0.42, blue: 0.92)
}

private enum WatchRoute: Hashable {
    case bots
    case chat(bot: String, conversation: String, title: String)
    case thread(bot: String, conversation: String, title: String)

    init(bot: String, conversation: String, title: String, isThread: Bool = false) {
        self = isThread ? .thread(bot: bot, conversation: conversation, title: title) : .chat(bot: bot, conversation: conversation, title: title)
    }
    var bot: String {
        switch self { case .bots: ""; case .chat(let bot, _, _), .thread(let bot, _, _): bot }
    }
    var conversation: String {
        switch self { case .bots: ""; case .chat(_, let id, _), .thread(_, let id, _): id }
    }
    var title: String {
        switch self { case .bots: ""; case .chat(_, _, let title), .thread(_, _, let title): title }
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
            }
            .navigationDestination(for: WatchRoute.self) { route in
                WatchChatView(store: store, route: route) { path.append($0) }
            }
            #if DEBUG
            .onAppear {
                guard path.isEmpty, let screen = WatchDemoScreen(arguments: ProcessInfo.processInfo.arguments) else { return }
                switch screen {
                case .approval: path = [.init(bot: "nova", conversation: "nova", title: "Nova")]
                case .thread: path = [.init(bot: "atlas", conversation: "atlas", title: "Atlas"), .init(bot: "atlas", conversation: "weekend-thread", title: "Atlas", isThread: true)]
                case .working, .streaming:
                    path = [.init(bot: "scout", conversation: "scout", title: "Scout")]
                    store.startReply(to: "A short plan", in: "scout")
                case .chat, .details: path = [.init(bot: "atlas", conversation: "atlas", title: "Atlas")]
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
    private var bot: WatchBot? { store.bot(route.bot) }

    /// Height of the bottom bar's buttons and the room kept clear under the last message.
    private let barButton: CGFloat = 34
    private let barClearance: CGFloat = 66

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    Text("\(route.isThread ? "Thread" : "Main chat") · \(store.environmentName)")
                        .font(.caption2).foregroundStyle(.secondary)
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
                                    TimelineView(.animation(minimumInterval: 0.1, paused: dictation.countdown.progress > 0)) { context in
                                        HStack(spacing: 3) {
                                            ForEach(0..<15) { bar in
                                                Capsule().fill(.white)
                                                    .frame(width: 4, height: 5 + 23 * dictation.level * abs(sin(Double(bar) + context.date.timeIntervalSinceReferenceDate * 5)))
                                            }
                                        }.frame(height: 32)
                                    }
                                    .accessibilityLabel(dictation.countdown.progress > 0 ? "Sending after silence" : "Listening")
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
                    Color.clear.frame(height: barClearance).id("bottom")
                }
                .padding(.horizontal, 6).padding(.bottom, 8)
            }
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .onScrollGeometryChange(for: WatchScrollState.self) { geometry -> WatchScrollState in
                let remaining = geometry.contentSize.height + geometry.contentInsets.bottom - geometry.visibleRect.maxY
                return remaining > barClearance ? WatchScrollState.moreBelow : WatchScrollState.atEnd
            } action: { _, state in scrollState = state }
            .overlay(alignment: .bottom) {
                composer { withAnimation { reader.scrollTo("bottom", anchor: .bottom) } }
                    .padding(.horizontal, 17).padding(.bottom, 9)
                    .background(alignment: .bottom) {
                        // Only as tall as the bar, so the last line of text above it stays clear.
                        LinearGradient(colors: [.clear, .black.opacity(0.92)], startPoint: .top, endPoint: .bottom)
                            .frame(height: 70).allowsHitTesting(false)
                    }
            }
            .onChange(of: scrollRequest) {
                Task { try? await Task.sleep(for: .milliseconds(150)); reader.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: store.working.contains(route.conversation)) { scrollRequest += 1 }
            // The card becomes a taller receipt: keep it clear of the bottom bar.
            .onChange(of: store.pendingApproval(in: route.conversation) == nil) { scrollRequest += 1 }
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
                if let screen = WatchDemoScreen(arguments: ProcessInfo.processInfo.arguments),
                   screen == .details || screen == .working || screen == .streaming {
                    Task {
                        try? await Task.sleep(for: .milliseconds(500))
                        reader.scrollTo(screen == .details ? "details" : "bottom", anchor: screen == .details ? .top : .bottom)
                    }
                }
                #endif
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .navigationTitle(route.title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    open(.init(bot: route.bot, conversation: "demo-\(UUID().uuidString)", title: route.title))
                } label: { Label("New Chat", systemImage: "square.and.pencil") }
                    .foregroundStyle(.black)
                    .accessibilityIdentifier("watch.newchat")
            }
        }
        .alert("Show on iPhone", isPresented: presenting(.phoneHint)) {
            Button("OK", role: .cancel) { }
        } message: { Text("Open this chat in Hermes HQ on your iPhone. This demo does not transfer content.") }
        .sheet(isPresented: Binding(
            get: { presentation.isApprovalSheet && store.pendingApproval(in: route.conversation) != nil },
            set: { if !$0 && presentation.isApprovalSheet { presentation = .none } }
        )) {
            if let message = store.pendingApproval(in: route.conversation) { approvalSheet(message) }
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
                    Button { decide(.runOnce) } label: { Text(WatchApprovalChoice.runOnce.buttonTitle).frame(maxWidth: .infinity) }
                        .buttonStyle(.glassProminent).tint(WatchPalette.strong)
                        .accessibilityIdentifier("watch.approval.run")
                    Button(role: .destructive) { decide(.reject) } label: { Text(WatchApprovalChoice.reject.buttonTitle).frame(maxWidth: .infinity) }
                        .buttonStyle(.glass).tint(.red)
                        .accessibilityIdentifier("watch.approval.reject")
                    Button { presentation = .approvalOptions } label: { Text("More…").frame(maxWidth: .infinity) }
                        .buttonStyle(.glass)
                        .accessibilityIdentifier("watch.approval.more")
                }
                .buttonBorderShape(.capsule)
                .padding(.horizontal, 4).padding(.bottom, 6)
            }
            .ignoresSafeArea(.container, edges: .bottom)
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
        } else if message.approval { approvalCard(message).padding(.trailing, 0) } else { bubble(message) }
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

    /// Keyboard (opens the system text input at once), the bot's avatar, and the microphone, as one glass group.
    private func composer(scrollToBottom: @escaping () -> Void) -> some View {
        GlassEffectContainer(spacing: 4) {
            HStack {
                if dictation.phase.showsComposer {
                    TextFieldLink(prompt: Text("Message")) {
                        Image(systemName: "keyboard").frame(width: barButton, height: barButton)
                    } onSubmit: { text in
                        store.send(text, in: route.conversation)
                        scrollRequest += 1
                    }
                    .buttonStyle(.glass).buttonBorderShape(.circle).disabled(inputDisabled)
                    .accessibilityLabel("Write").accessibilityIdentifier("watch.write")
                } else {
                    Button { dictation.cancel() } label: { Image(systemName: "xmark").frame(width: barButton, height: barButton) }
                        .buttonStyle(.glass).buttonBorderShape(.circle)
                        .accessibilityLabel("Cancel dictation").accessibilityIdentifier("watch.dictation.cancel")
                }
                Spacer(minLength: 4)
                if scrollState == .moreBelow && dictation.phase.showsComposer {
                    // In the bar's free centre slot, so it never covers text or buttons.
                    Button(action: scrollToBottom) { Image(systemName: "arrow.down").font(.body.bold()).frame(width: barButton, height: barButton) }
                        .buttonStyle(.glass).buttonBorderShape(.circle)
                        .accessibilityLabel("Scroll to bottom").accessibilityIdentifier("watch.jump")
                } else {
                    WatchAvatarView(bot: bot, name: route.title, size: barButton + 8)
                        .accessibilityIdentifier("watch.chat.avatar")
                }
                Spacer(minLength: 4)
                if dictation.phase.showsComposer {
                    Button {
                        dictation.start { text in
                            store.send(text, in: route.conversation)
                            scrollRequest += 1
                        }
                    } label: { Image(systemName: "mic.fill").frame(width: barButton, height: barButton) }
                        .buttonStyle(.glass).buttonBorderShape(.circle).disabled(inputDisabled)
                        .accessibilityLabel("Dictate message").accessibilityIdentifier("watch.dictate")
                } else {
                    Button { dictation.finish() } label: {
                        Image(systemName: "arrow.up").font(.body.bold()).frame(width: barButton, height: barButton)
                    }
                    .buttonStyle(.glassProminent).buttonBorderShape(.circle).tint(WatchPalette.strong)
                    .overlay {
                        Circle().trim(from: 0, to: dictation.phase == .countingDown ? dictation.countdown.progress : 0)
                            .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90)).padding(-3)
                    }
                    .accessibilityLabel("Send dictation")
                    .accessibilityValue("Silence countdown \(Int(dictation.countdown.progress * 100)) percent")
                    .accessibilityIdentifier("watch.dictation.send")
                    .disabled(dictation.phase == .transcribing)
                }
            }
        }
    }
    private var inputDisabled: Bool { store.state(in: route.conversation) != .idle }
}
