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

/// The chat bar's place: a row at the bottom edge, buttons close to the face.
private enum WatchBarMetrics {
    static let gap: CGFloat = 8
    static let bottomInset: CGFloat = 4
}

/// The screen, in points, for places that sit just outside it.
private enum WatchScreen {
    static var bounds: CGRect { WKInterfaceDevice.current().screenBounds }
}

/// The pieces of the bots-list → chat transition that the chat view animates, and what it reports back.
private struct WatchChatStage {
    /// The chat's pieces are at their place (false: waiting outside the screen, or on their way back out).
    var placed = true
    /// The flying portrait stands in for the face in the bar's centre, so the bar's own face stays invisible.
    var holdsFace = false
    /// Where the bar's face is, in screen coordinates: the flying portrait's landing place.
    var landing: (CGRect) -> Void = { _ in }
    /// Back to the bots list. Nil in a thread: the system's Back pops it.
    var back: (() -> Void)?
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
    /// The portrait is flying (or has flown) into the chat: this one stays invisible so it is not drawn twice.
    var portraitHidden = false
    var onPortraitFrame: (CGRect) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 6) {
            WatchAvatarView(bot: bot, name: bot.name, size: 104)
                .opacity(portraitHidden ? 0 : 1)
                // Gone at once: the flying copy takes over from the first frame, a fading original would show twice.
                .transaction(value: portraitHidden) { $0.animation = nil }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onPortraitFrame($0) }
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
    /// Bots list → chat. The chat is the stack's root content, not a pushed route, so the bot's portrait can fly
    /// into the bar (a system push cannot carry one view across two screens). Threads and Settings still push.
    @State private var entry: WatchChatEntry = .list
    @State private var openRoute: WatchRoute?
    @State private var tileFrames: [String: CGRect] = [:]
    @State private var fromFrame: CGRect = .zero
    @State private var landing: CGRect?
    @State private var epoch = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var navigationState: WatchRoute { path.last ?? openRoute ?? .bots }
    /// About 0.4 s, no overshoot worth seeing: the same curve for every piece, in and out.
    private static var motion: Animation {
        let spring = Animation.spring(duration: 0.42, bounce: 0.08)
        #if DEBUG
        // -WatchSlowMotion: four times slower, to look at the frames.
        if ProcessInfo.processInfo.arguments.contains("-WatchSlowMotion") { return spring.speed(0.25) }
        #endif
        return spring
    }

    var body: some View {
        Group {
            if let notice = store.appState.notice {
                WatchNoticeView(notice: notice, retryPhase: store.retryPhase) { store.tryAgain() }
            } else {
                botsList
                    .overlay { flyingPortrait }
            }
        }
        .onOpenURL { url in
            guard url.scheme == "hermeshq-watch", url.host == "bots" else { return }
            if navigationState != .bots { path = []; openRoute = nil; entry = .list }
        }
    }

    /// The bar face's place; before the bar has reported it, a guess at the bottom centre.
    private var landingFrame: CGRect {
        if let landing { return landing }
        let side = WatchCornerIcon.side, screen = WatchScreen.bounds
        return CGRect(x: screen.midX - side / 2, y: screen.maxY - side - 4, width: side, height: side)
    }

    /// The tapped portrait on its way: the same image, resized and moved in one motion, in screen coordinates.
    @ViewBuilder private var flyingPortrait: some View {
        if entry.isFlying, !reduceMotion, let route = openRoute {
            let rect = entry.isPlaced ? landingFrame : (tileFrames[route.bot] ?? fromFrame)
            GeometryReader { proxy in
                let origin = proxy.frame(in: .global).origin
                WatchAvatarView(bot: store.bot(route.bot), name: route.title, size: rect.width)
                    .position(x: rect.midX - origin.x, y: rect.midY - origin.y)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func openChat(_ bot: WatchBot) {
        guard entry == .list else { return }
        epoch += 1
        fromFrame = tileFrames[bot.id] ?? .zero
        landing = nil
        openRoute = WatchRoute(bot: bot.id, conversation: bot.id, title: bot.name)
        if reduceMotion {
            withAnimation(.easeInOut(duration: 0.25)) { entry = .open }
        } else {
            entry = entry.opening()
        }
    }

    /// Mounted outside the screen; once the bar has said where its face is, everything moves in together.
    private func place() async {
        guard entry == .mounting else { return }
        for _ in 0..<20 where landing == nil { try? await Task.sleep(for: .milliseconds(15)) }
        try? await Task.sleep(for: .milliseconds(30))
        guard entry == .mounting else { return }
        let mine = epoch
        withAnimation(Self.motion, completionCriteria: .logicallyComplete) {
            entry = entry.placed()
        } completion: {
            if mine == epoch { entry = entry.settled() }
        }
    }

    private func closeChat() {
        guard entry == .open || entry == .entering else { return }
        epoch += 1
        let mine = epoch
        if reduceMotion {
            withAnimation(.easeInOut(duration: 0.25)) { entry = .list; openRoute = nil }
        } else {
            withAnimation(Self.motion, completionCriteria: .logicallyComplete) {
                entry = entry.closing()
            } completion: {
                if mine == epoch { entry = entry.settled(); openRoute = nil }
            }
        }
    }

    #if DEBUG
    /// A DEBUG screen or a launcher URL: the chat stands there at once, no flight.
    private func present(_ route: WatchRoute) { openRoute = route; entry = .open }
    #endif

    private var botsList: some View {
        NavigationStack(path: $path) {
            ZStack {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(store.bots) { bot in
                            Button { openChat(bot) } label: {
                                WatchBotTile(
                                    bot: bot,
                                    portraitHidden: entry.showsChat && openRoute?.bot == bot.id
                                ) { tileFrames[bot.id] = $0 }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(bot.unread > 0 ? "\(bot.name), \(bot.unread) unread" : bot.name)
                            .accessibilityIdentifier("watch.bot.\(bot.id)")
                        }
                    }
                }
                .opacity(entry.isPlaced ? 0 : 1)
                .allowsHitTesting(entry == .list)
                .accessibilityHidden(entry != .list)
                if let route = openRoute, entry.showsChat {
                    WatchChatView(store: store, route: route, open: { path.append($0) }, stage: WatchChatStage(
                        placed: entry.isPlaced,
                        holdsFace: entry.isFlying,
                        landing: { landing = $0 },
                        back: closeChat
                    ))
                    .transition(.opacity)
                }
            }
            .task(id: entry) { await place() }
            // The environment (account or gateway) sits on the clock's row, on the left.
            .toolbar {
                if entry == .list {
                    ToolbarItem(placement: .topBarLeading) {
                        Text(store.environmentName).font(.footnote).foregroundStyle(Color.white.opacity(0.6))
                            .offset(y: -10)
                            .accessibilityIdentifier("watch.environment")
                    }
                    // Settings: a small gear at the top right, next to the clock.
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { path.append(.settings) } label: {
                            Image(systemName: "gearshape.fill").font(.system(size: 13))
                                .foregroundStyle(.white.opacity(0.85))
                                .frame(width: 30, height: 30)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Settings").accessibilityIdentifier("watch.settings")
                    }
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
                guard path.isEmpty, entry == .list, let screen = WatchDemoScreen(arguments: ProcessInfo.processInfo.arguments) else { return }
                switch screen {
                case .approval: present(.init(bot: "nova", conversation: "nova", title: "Nova"))
                case .thread:
                    present(.init(bot: "atlas", conversation: "atlas", title: "Atlas"))
                    path = [.init(bot: "atlas", conversation: "weekend-thread", title: "Atlas", isThread: true)]
                case .working, .streaming:
                    present(.init(bot: "scout", conversation: "scout", title: "Scout"))
                    store.startReply(to: "A short plan", in: "scout")
                case .chat, .details, .history, .historyCap: present(.init(bot: "atlas", conversation: "atlas", title: "Atlas"))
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
    /// How the chat comes in from the bots list (a thread, pushed by the system, keeps the defaults).
    var stage = WatchChatStage()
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
    /// The controls (bottom bar, Back) slide out while the person reads toward older messages (see `WatchChromeVisibility`).
    @State private var chrome = WatchChromeVisibility()
    @State private var chromeTask: Task<Void, Never>?
    /// Scroll direction bookkeeping: changes every frame, so not observed.
    @State private var tracker = ScrollTracker()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
                VStack(alignment: .leading, spacing: 7) {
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
                                    Text("Transcribing…").font(.footnote)
                                } else {
                                    // What the microphone heard, newest on the right; still while the countdown runs.
                                    HStack(spacing: 3) {
                                        ForEach(Array(dictation.levels.enumerated()), id: \.offset) { _, level in
                                            Capsule().fill(.white).frame(width: 4, height: 5 + 23 * level)
                                        }
                                    }
                                    .frame(height: 32)
                                    .animation(.linear(duration: 0.1), value: dictation.levels)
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
                }
                .scrollTargetLayout()
                .padding(.horizontal, 6)
                // A tap on text or empty space brings the arrow (or takes it away). Buttons, cards and thread links
                // take their own taps first, so those never reach this.
                .contentShape(Rectangle())
                .onTapGesture { chromeEvent { $0.tapped() } }
            }
            .scrollPosition($position)
            // The last message ends above the bar, not under its buttons.
            .contentMargins(.bottom, face + WatchBarMetrics.bottomInset + 10, for: .scrollContent)
            .ignoresSafeArea(.container, edges: .bottom)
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
            // Which way the person scrolls (hysteresis in the detector) and whether the very end is reached.
            .onScrollGeometryChange(for: WatchScrollSample.self) { (geometry: ScrollGeometry) -> WatchScrollSample in
                WatchScrollSample(
                    y: geometry.visibleRect.minY,
                    remaining: geometry.contentSize.height + geometry.contentInsets.bottom - geometry.visibleRect.maxY,
                    contentHeight: geometry.contentSize.height)
            } action: { (old: WatchScrollSample, new: WatchScrollSample) in
                scrolled(old, new)
            }
            .onScrollPhaseChange { _, phase in tracker.programmatic = phase == .animating }
            .onScrollGeometryChange(for: WatchScrollState.self) { geometry -> WatchScrollState in
                let remaining = geometry.contentSize.height + geometry.contentInsets.bottom - geometry.visibleRect.maxY
                return remaining > endSlack ? WatchScrollState.moreBelow : WatchScrollState.atEnd
            } action: { _, state in scrollState = state }
            // The down-arrow: small, alone at the bottom edge, only while the bar is out (never together with it).
            .overlay(alignment: .bottom) {
                if chrome.arrowVisible {
                    Button { withAnimation { position.scrollTo(edge: .bottom) } } label: {
                        Image(systemName: "arrow.down").font(.footnote.bold())
                            .frame(width: face, height: face)
                            .glassEffect(.regular.interactive(), in: Circle())
                            .contentShape(Circle().inset(by: -6))
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, WatchBarMetrics.bottomInset)
                    .ignoresSafeArea(edges: .bottom)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom))
                    .accessibilityLabel("Scroll to bottom").accessibilityIdentifier("watch.jump")
                }
            }
            // Comes in from above the screen with the portrait's flight (and goes back the same way).
            .offset(y: stage.placed ? 0 : -WatchScreen.bounds.height)
            // The system bottom bar: toolbar-sized buttons in the display's corners, kept inside its rounded edge,
            // and the transcript ends above it.
            .toolbar {
                if let back = stage.back {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { dictation.cancel(); back() } label: { corner("chevron.left") }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Back").accessibilityIdentifier("watch.back")
                            .offset(x: stage.placed ? 0 : -80, y: barsOut && !reduceMotion ? -90 : 0)
                            .opacity(barsOut && reduceMotion ? 0 : 1)
                            .allowsHitTesting(!barsOut)
                    }
                }
            }
            .onChange(of: chromeLocked) { _, locked in chromeEvent { $0.setLocked(locked) } }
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
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
            guard let back = stage.back, drag.startLocation.x < 30, drag.translation.width > 50,
                  abs(drag.translation.height) < 40 else { return }
            dictation.cancel(); back()
        })
        // No navigation title: a bot's name can be long and the bar keeps only Back. The name stays for VoiceOver
        // (the portrait in the bar and the header line below).
        // The bar: keyboard, the bot's face and microphone in one row at the bottom edge, close together and centred,
        // as low as the display's rounded corners allow. Our own overlay, because the system's bottom bar puts its
        // items far out in the corners.
        .overlay {
            HStack(spacing: WatchBarMetrics.gap) { composer }
                .padding(.bottom, WatchBarMetrics.bottomInset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .ignoresSafeArea()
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

    private static let chromeSpring = Animation.spring(duration: 0.3, bounce: 0)

    /// Runs one event of the controls' state machine inside the slide animation (a fade with Reduce Motion), and
    /// schedules the end of a slide: the next step waits for it, so bar and arrow are never on screen together.
    private func chromeEvent(_ event: (inout WatchChromeVisibility) -> Void) {
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : Self.chromeSpring) { event(&chrome) }
        guard chrome.needsSettling else { return }
        chromeTask?.cancel()
        chromeTask = Task {
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 220 : 320))
            guard !Task.isCancelled else { return }
            chromeEvent { $0.settled(atBottom: tracker.atBottom) }
        }
    }

    /// Dictation in progress, the approval sheet or an alert: the controls stay where they are.
    private var chromeLocked: Bool { !dictation.phase.showsComposer || presentation != .none || dictation.failure != nil }

    private func scrolled(_ old: WatchScrollSample, _ new: WatchScrollSample) {
        let atBottom = new.remaining < 4
        if atBottom != tracker.atBottom {
            tracker.atBottom = atBottom
            if atBottom { chromeEvent { $0.reachedBottom() } }
        }
        // Only the person's movement counts: not the chat being placed, an older page arriving, our own scrollTo,
        // nor the content growing under a reply.
        guard stage.placed, settled, !tracker.programmatic, !olderPage.waiting,
              new.contentHeight == old.contentHeight else { tracker.detector.reset(); return }
        // A rubber-band bounce past the end is not a scroll back.
        let y = new.y + min(0, new.remaining)
        switch tracker.detector.feed(y) {
        case .up: chromeEvent { $0.scrolledUp() }
        case .down: if !atBottom { chromeEvent { $0.scrolledDown() } }
        case nil: break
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
        VStack(alignment: .leading, spacing: 5) {
            // No author line: the bubble's side and tint say who wrote it; VoiceOver hears the name.
            ForEach(Array(WatchMessageFormatter.blocks(message.text).enumerated()), id: \.offset) { index, block in
                switch block {
                case .text(let text):
                    let shown = WatchMessageFormatter.displayMarkdown(text)
                    Text((try? AttributedString(markdown: shown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(shown))
                        .font(.footnote).fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(index == 0 ? "\(message.isUser ? "You" : route.title): \(shown)" : shown)
                case .onPhone(let kind):
                    Button { phoneHint = true } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Label(kind, systemImage: kind == "Code" ? "chevron.left.forwardslash.chevron.right" : "tablecells")
                                .font(.caption2)
                            Text("Show on iPhone").font(.system(.caption2).weight(.regular)).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.glass).buttonBorderShape(.roundedRectangle(radius: 12)).controlSize(.small)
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
                    Text("Thread · \(message.replies) replies").font(.caption2).frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass).buttonBorderShape(.capsule).controlSize(.small)
                .accessibilityIdentifier("watch.thread")
            }
        }
        .buttonBorderShape(.capsule)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .glassEffect(message.isUser ? .regular.tint(WatchPalette.strong.opacity(0.8)) : .regular, in: RoundedRectangle(cornerRadius: 14))
        .padding(message.isUser ? .leading : .trailing, 12)
    }

    /// Keyboard (opens the system text input at once) in the leading corner, the bot's face in the centre, the
    /// microphone in the trailing corner. The system bottom bar places them inside the display's rounded corners.
    @ViewBuilder private var composer: some View {
        if dictation.phase.showsComposer {
            TextFieldLink(prompt: Text("Message")) {
                corner("keyboard")
            } onSubmit: { text in
                store.send(text, in: route.conversation)
                scrollRequest += 1
            }
            .buttonStyle(.plain).disabled(inputDisabled)
            .offset(side(-1)).opacity(barFade).allowsHitTesting(!barsOut)
            .accessibilityLabel("Write").accessibilityIdentifier("watch.write")
        } else {
            Button { dictation.cancel() } label: { corner("xmark") }
                .buttonStyle(.plain)
                .offset(side(-1)).opacity(barFade).allowsHitTesting(!barsOut)
                .accessibilityLabel("Cancel dictation").accessibilityIdentifier("watch.dictation.cancel")
        }
        WatchAvatarView(bot: bot, name: route.title, size: face)
            .opacity(stage.holdsFace ? 0 : barFade)
            .offset(y: barsOut && !reduceMotion ? 90 : 0)
            .allowsHitTesting(!barsOut)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { stage.landing($0) }
            .accessibilityIdentifier("watch.chat.avatar")
        if dictation.phase.showsComposer && store.dictation == .device {
            // Apple Watch dictation: the system's text input, which offers the microphone.
            TextFieldLink(prompt: Text("Dictate")) {
                corner("mic.fill")
            } onSubmit: { text in
                store.send(text, in: route.conversation)
                scrollRequest += 1
            }
            .buttonStyle(.plain).disabled(inputDisabled)
            .offset(side(1)).opacity(barFade).allowsHitTesting(!barsOut)
            .accessibilityLabel("Dictate message").accessibilityIdentifier("watch.dictate")
        } else if dictation.phase.showsComposer {
            // Hermes dictation: the watch records, Hermes transcribes, the words go as a message.
            Button {
                dictation.start(engine: store.dictationEngine(for: route.conversation)) { text in
                    store.send(text, in: route.conversation)
                    scrollRequest += 1
                }
            } label: { corner("mic.fill") }
                .buttonStyle(.plain).disabled(inputDisabled)
                .offset(side(1)).opacity(barFade).allowsHitTesting(!barsOut)
                .accessibilityLabel("Dictate message").accessibilityIdentifier("watch.dictate")
        } else {
            Button { dictation.finish() } label: { corner("arrow.up", prominent: true) }
                .buttonStyle(.plain)
                .offset(side(1)).opacity(barFade).allowsHitTesting(!barsOut)
                .overlay {
                    Circle().trim(from: 0, to: dictation.phase == .countingDown ? dictation.countdown.progress : 0)
                        .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90)).padding(-2)
                }
                .accessibilityLabel("Send dictation")
                .accessibilityValue("Silence countdown \(Int(dictation.countdown.progress * 100)) percent")
                .accessibilityIdentifier("watch.dictation.send")
                .disabled(dictation.phase == .transcribing)
        }
    }

    /// Where a corner button waits while the chat is not placed: outside the screen on its own side (-1 left, 1 right).
    private func side(_ direction: CGFloat) -> CGSize {
        CGSize(width: stage.placed ? 0 : direction * 150, height: barsOut && !reduceMotion ? 90 : 0)
    }
    private var barsOut: Bool { !chrome.barsVisible }
    /// With Reduce Motion the controls fade instead of sliding.
    private var barFade: Double { barsOut && reduceMotion ? 0 : 1 }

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

/// What the scroll view reports for the controls: where it is, how far from the end, how tall the content is.
private struct WatchScrollSample: Equatable {
    var y: CGFloat
    var remaining: CGFloat
    var contentHeight: CGFloat
}

/// Direction detection and its flags. A plain class: it changes every frame and must not redraw the chat.
private final class ScrollTracker {
    var detector = WatchScrollDirectionDetector(threshold: 8)
    var atBottom = true
    /// A scroll we started (the arrow, the end after a send): not the person's.
    var programmatic = false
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

/// The watch's own settings. One for now: who turns speech into words.
private struct WatchSettingsView: View {
    let store: WatchStore

    var body: some View {
        List {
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
