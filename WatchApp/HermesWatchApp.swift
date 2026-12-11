import SwiftUI
import WatchKit

@main struct HermesWatchApp: App {
    @State private var store = WatchStore()

    var body: some Scene {
        WindowGroup {
            WatchRootView(store: store)
                // The app's dark appearance accent (ThemeTrait), without importing UIKit.
                .tint(Color(red: 107 / 255, green: 176 / 255, blue: 1))
        }
    }
}

private enum WatchRoute: Hashable {
    case bots
    case chat(conversation: String, title: String)
    case thread(conversation: String, title: String)

    init(conversation: String, title: String, isThread: Bool = false) {
        self = isThread ? .thread(conversation: conversation, title: title) : .chat(conversation: conversation, title: title)
    }
    var conversation: String {
        switch self { case .bots: ""; case .chat(let id, _), .thread(let id, _): id }
    }
    var title: String {
        switch self { case .bots: "Bots"; case .chat(_, let title), .thread(_, let title): title }
    }
    var isThread: Bool { if case .thread = self { true } else { false } }
}

private struct WatchRootView: View {
    let store: WatchStore
    @State private var path: [WatchRoute] = []
    private var navigationState: WatchRoute { path.last ?? .bots }
    @State private var appState: WatchAppState = .bots
    private var signedOut: Binding<Bool> {
        Binding(get: { appState == .signedOut }, set: { appState = $0 ? .signedOut : .bots })
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    ForEach(store.bots) { bot in
                        NavigationLink(value: WatchRoute(conversation: bot.id, title: bot.name)) {
                            HStack(spacing: 8) {
                                Text(String(bot.name.prefix(1)))
                                    .font(.headline).foregroundStyle(.tint)
                                    .frame(width: 30, height: 30)
                                    .background(Color.accentColor.opacity(0.18), in: Circle())
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text(bot.name).font(.headline)
                                        Spacer(minLength: 2)
                                        if bot.unread > 0 {
                                            Text("\(bot.unread)").font(.caption2.bold())
                                                .padding(.horizontal, 6).padding(.vertical, 2)
                                                .background(.tint, in: Capsule()).foregroundStyle(.black)
                                        }
                                    }
                                    Text(bot.preview).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                        }
                        .accessibilityIdentifier("watch.bot.\(bot.id)")
                    }
                } header: { Text("Demo · offline") }
                Button("Sign-in preview") { appState = .signedOut }
                    .accessibilityIdentifier("watch.signin")
            }
            .navigationTitle("Bots")
            .navigationDestination(for: WatchRoute.self) { route in
                WatchChatView(store: store, route: route) { path.append($0) }
            }
            .sheet(isPresented: signedOut) { WatchSignInView() }
            .onOpenURL { url in
                guard url.scheme == "hermeshq-watch", url.host == "bots" else { return }
                appState = .bots
                if navigationState != .bots { path = [] }
            }
            #if DEBUG
            .onAppear {
                let arguments = ProcessInfo.processInfo.arguments
                guard let flag = arguments.firstIndex(of: "-WatchDemoScreen"), arguments.indices.contains(flag + 1), path.isEmpty else { return }
                switch arguments[flag + 1] {
                case "signin": appState = .signedOut
                case "approval": path = [.init(conversation: "nova", title: "Nova")]
                case "thread": path = [.init(conversation: "atlas", title: "Atlas"), .init(conversation: "weekend-thread", title: "Atlas", isThread: true)]
                case "working":
                    path = [.init(conversation: "scout", title: "Scout")]
                    store.startReply(to: "A short plan", in: "scout")
                case "chat", "details": path = [.init(conversation: "atlas", title: "Atlas")]
                default: break
                }
            }
            #endif
        }
    }
}

private struct WatchSignInView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Image(systemName: "iphone.and.arrow.forward").font(.largeTitle).foregroundStyle(.tint)
                Text("Sign in on iPhone").font(.headline)
                Text("Open Hermes HQ on your iPhone to sign in.")
                    .multilineTextAlignment(.center)
                Text("Account transfer is not available in this demo.")
                    .font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Done") { dismiss() }
            }.padding(.horizontal, 8)
        }.navigationTitle("Sign In")
    }
}

private struct WatchChatView: View {
    let store: WatchStore
    let route: WatchRoute
    let open: (WatchRoute) -> Void
    @State private var draft = ""
    @State private var presentation: WatchChatPresentation = .none
    private var writing: Bool {
        get { presentation == .write }
        nonmutating set { presentation = newValue ? .write : .none }
    }
    private var phoneHint: Bool {
        get { presentation == .phoneHint }
        nonmutating set { presentation = newValue ? .phoneHint : .none }
    }
    private var confirmAlways: Bool {
        get { presentation == .alwaysAllowConfirmation }
        nonmutating set { presentation = newValue ? .alwaysAllowConfirmation : .none }
    }
    private var chatActions: Bool {
        get { presentation == .chatMenu }
        nonmutating set { presentation = newValue ? .chatMenu : .none }
    }
    private var moreApproval: Bool {
        get { presentation == .approvalOptions }
        nonmutating set { presentation = newValue ? .approvalOptions : .none }
    }
    private func presenting(_ value: WatchChatPresentation) -> Binding<Bool> {
        Binding(get: { presentation == value }, set: { showing in
            if showing { presentation = value }
            else if presentation == value { presentation = .none }
        })
    }
    @State private var dictation = WatchDictation()
    @State private var scrollState: WatchScrollState = .atEnd
    @State private var scrollRequest = 0

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    Text(route.isThread ? "Thread · Demo" : "Main chat · Demo")
                        .font(.caption2).foregroundStyle(.secondary)
                    ForEach(store.messages(in: route.conversation)) { message in
                        messageView(message)
                            .id(message.id)
                    }
                    if dictation.phase.hasBubble {
                        HStack {
                            Spacer(minLength: 20)
                            VStack(alignment: .leading, spacing: 8) {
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
                                    .accessibilityLabel("Simulated voice waveform")
                                    Text(dictation.countdown.progress > 0 ? "Sending after silence…" : "Listening…")
                                        .font(.caption2)
                                }
                                Text("Demo · no audio").font(.caption2).foregroundStyle(.white.opacity(0.85))
                            }
                            .padding(10).background(Color.blue, in: RoundedRectangle(cornerRadius: 14))
                        }.accessibilityIdentifier("watch.dictation.bubble")
                    }
                    if store.working.contains(route.conversation) {
                        Text("Working…").font(.caption).foregroundStyle(.secondary)
                            .accessibilityIdentifier("watch.working")
                    }
                    Color.clear.frame(height: 74).id("bottom")
                }
                .padding(.horizontal, 6).padding(.bottom, 8)
            }
            .onScrollGeometryChange(for: WatchScrollState.self) { geometry -> WatchScrollState in
                let remaining = geometry.contentSize.height - geometry.contentOffset.y - geometry.containerSize.height
                return remaining > 70 ? WatchScrollState.moreBelow : WatchScrollState.atEnd
            } action: { _, state in scrollState = state }
            .overlay(alignment: .bottom) {
                VStack(spacing: 5) {
                    if scrollState == .moreBelow && dictation.phase.showsComposer {
                        HStack {
                            Spacer()
                            Button { withAnimation { reader.scrollTo("bottom", anchor: .bottom) } } label: {
                                Image(systemName: "arrow.down").font(.body.bold()).frame(width: 34, height: 34)
                            }
                            .buttonStyle(.plain).background(Color.blue, in: Circle())
                            .accessibilityLabel("Scroll to bottom").accessibilityIdentifier("watch.jump")
                        }
                    }
                    composer
                }
                .padding(.horizontal, 12).padding(.bottom, 10)
                .background(alignment: .bottom) {
                    LinearGradient(colors: [.clear, .black.opacity(0.9), .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: 64).offset(y: 10).allowsHitTesting(false)
                }
            }
            .onChange(of: scrollRequest) {
                Task { try? await Task.sleep(for: .milliseconds(150)); reader.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: dictation.phase) { _, phase in
                if phase.hasBubble { scrollRequest += 1 }
            }
            .onDisappear { dictation.cancel() }
            .onAppear {
                store.markRead(route.conversation)
                #if DEBUG
                let arguments = ProcessInfo.processInfo.arguments
                if let flag = arguments.firstIndex(of: "-WatchDemoScreen"), arguments.indices.contains(flag + 1) {
                    let screen = arguments[flag + 1]
                    if screen == "details" || screen == "working" {
                        Task {
                            try? await Task.sleep(for: .milliseconds(500))
                            reader.scrollTo(screen == "details" ? "details" : "bottom", anchor: screen == "details" ? .top : .bottom)
                        }
                    }
                }
                #endif
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .navigationTitle(route.title)
        .sheet(isPresented: presenting(.write)) {
            VStack {
                TextField("Message", text: $draft, axis: .vertical)
                    .accessibilityIdentifier("watch.draft")
                Button("Done") { sendDraft() }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancel", role: .cancel) { writing = false }
            }.padding(.horizontal, 6).navigationTitle("Write")
        }
        .alert("Show on iPhone", isPresented: presenting(.phoneHint)) {
            Button("OK", role: .cancel) { }
        } message: { Text("Open this chat in Hermes HQ on your iPhone. This demo does not transfer content.") }
        .confirmationDialog("Chat", isPresented: presenting(.chatMenu), titleVisibility: .visible) {
            Button("New Chat") {
                open(.init(conversation: "demo-\(UUID().uuidString)", title: route.title))
            }
            Button("Simulate reply") { store.send("A short plan, please.", in: route.conversation) }
            Button("Cancel", role: .cancel) { }
        }
        .confirmationDialog("More…", isPresented: presenting(.approvalOptions), titleVisibility: .visible) {
            Button("Allow for This Chat") { store.approve("Allowed for This Chat", in: route.conversation) }
            Button("Always Allow…") {
                Task {
                    try? await Task.sleep(for: .milliseconds(500))
                    confirmAlways = true
                }
            }
            Button("Cancel", role: .cancel) { }
        }
        .confirmationDialog("Always Allow This Command?", isPresented: presenting(.alwaysAllowConfirmation), titleVisibility: .visible) {
            Button("Always Allow", role: .destructive) { store.approve("Always Allowed", in: route.conversation) }
            Button("Cancel", role: .cancel) { }
        } message: { Text("Demo only. No permission is saved and nothing is run.") }
    }

    private func messageView(_ message: WatchMessage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message.isUser ? "You" : route.title).font(.caption2.bold()).foregroundStyle(.secondary)
            ForEach(Array(WatchMessageFormatter.blocks(message.text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .text(let text):
                    Text((try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text))
                        .font(.body).fixedSize(horizontal: false, vertical: true)
                case .onPhone(let kind):
                    Button { phoneHint = true } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Label(kind, systemImage: kind == "Code" ? "chevron.left.forwardslash.chevron.right" : "tablecells")
                                .font(.caption)
                            Text("Show on iPhone").font(.caption2)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.bordered)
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
                    open(.init(conversation: thread, title: route.title, isThread: true))
                } label: {
                    Text("Thread · \(message.replies) replies").font(.caption)
                }.accessibilityIdentifier("watch.thread")
            }
            if message.approval {
                Text("printf 'Demo ready\\n'").font(.caption.monospaced()).fixedSize(horizontal: false, vertical: true)
                Text("Demo approval · nothing will run").font(.caption2).foregroundStyle(.secondary)
                Button("Run") { store.approve("Run Once", in: route.conversation) }
                Button("More…") { moreApproval = true }
                Button("Reject", role: .destructive) { store.approve("Rejected", in: route.conversation) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(message.isUser ? Color.blue : Color(white: 0.12), in: RoundedRectangle(cornerRadius: 14))
        .padding(message.isUser ? .leading : .trailing, message.approval ? 0 : 14)
    }

    private func sendDraft() {
        store.send(draft, in: route.conversation)
        draft = ""
        writing = false
        scrollRequest += 1
    }

    private var composer: some View {
        HStack {
            if dictation.phase.showsComposer {
                Button { writing = true } label: { Image(systemName: "keyboard").frame(width: 44, height: 44) }
                    .accessibilityLabel("Write").accessibilityIdentifier("watch.write")
            } else {
                Button { dictation.cancel() } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                    .accessibilityLabel("Cancel dictation").accessibilityIdentifier("watch.dictation.cancel")
            }
            Spacer(minLength: 4)
            Button { chatActions = true } label: {
                Text(String(route.title.prefix(1))).font(.caption.bold()).foregroundStyle(.tint)
                    .frame(width: 30, height: 30).background(Color.accentColor.opacity(0.2), in: Circle())
            }.accessibilityLabel("Chat menu").accessibilityIdentifier("watch.chat.menu")
            Spacer(minLength: 4)
            if dictation.phase.showsComposer {
                Button {
                    dictation.start { text in
                        store.send(text, in: route.conversation)
                        scrollRequest += 1
                    }
                } label: { Image(systemName: "mic.fill").frame(width: 44, height: 44) }
                    .accessibilityLabel("Dictate message").accessibilityIdentifier("watch.dictate")
            } else {
                Button { dictation.finish() } label: {
                    Image(systemName: "arrow.up").frame(width: 44, height: 44)
                        .background(Color.blue, in: Circle())
                        .overlay {
                            Circle().trim(from: 0, to: dictation.phase == .countingDown ? dictation.countdown.progress : 0)
                                .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                .rotationEffect(.degrees(-90)).padding(-2)
                        }
                }
                .accessibilityLabel("Send dictation")
                .accessibilityValue("Silence countdown \(Int(dictation.countdown.progress * 100)) percent")
                .accessibilityIdentifier("watch.dictation.send")
                .disabled(dictation.phase == .transcribing)
            }
        }
        .buttonStyle(.plain)
        .background {
            HStack {
                Circle().fill(Color(white: 0.18)).frame(width: 44, height: 44)
                Spacer()
                Circle().fill(Color(white: 0.18)).frame(width: 44, height: 44)
            }
        }
        .disabled(dictation.phase.showsComposer && store.state(in: route.conversation) != .idle)
    }
}
