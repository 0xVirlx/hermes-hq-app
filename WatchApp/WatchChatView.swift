import SwiftUI
import WatchKit

/// The chat bar's place: a row at the bottom edge, buttons close to the face.
enum WatchBarMetrics {
    static let gap: CGFloat = 8
    static let bottomInset: CGFloat = 4
}

/// The screen, in points, for places that sit just outside it.
enum WatchScreen {
    static var bounds: CGRect { WKInterfaceDevice.current().screenBounds }
}

/// The pieces of the bots-list → chat transition that the chat view animates, and what it reports back.
struct WatchChatStage {
    /// The chat's pieces are at their place (false: waiting outside the screen, or on their way back out).
    var placed = true
    /// Something is pushed over the chat (a thread): it is not in front and leaves the crown alone.
    var covered = false
    /// The flying portrait stands in for the face in the bar's centre, so the bar's own face stays invisible.
    var holdsFace = false
    /// Where the bar's face is, in screen coordinates: the flying portrait's landing place.
    var landing: (WatchBarPart, CGRect) -> Void = { _, _ in }
    /// Back to the bots list. Nil in a thread: the system's Back pops it.
    var back: (() -> Void)?
    /// The swipe to the right (`WatchBackSwipe.Drag`): the finger moved, and it lifted (the root answers whether the
    /// chat goes). Nil in a thread.
    var swipeMoved: ((CGSize) -> Void)?
    /// How far the swipe has moved the chat right (the toolbar's Back follows it on its own).
    var swipeOffset: CGFloat = 0
    var swipeEnded: ((CGSize, CGSize) -> Bool)?
    /// What the bots list's keyboard or microphone asked for, once the chat has come in.
    var launch: WatchChatLaunch?
    var consumeLaunch: () -> Void = {}
}

extension View {
    /// Tells the stage where this bar part sits (before any offset), so the flight can land on it. `lift`: how far
    /// the bar is slid out under it (the global frame includes it); the stage gets the bar's place in view, so the
    /// carousel's buttons and portrait size and Back's flight never take the place of a bar slid out (v8).
    func barPart(_ part: WatchBarPart, _ stage: WatchChatStage, lift: CGFloat = 0) -> some View {
        onGeometryChange(for: CGRect.self) { proxy in
            let frame = proxy.frame(in: .global)
            return CGRect(x: frame.minX, y: WatchChromeVisibility.restingY(frame.minY, lift: lift), width: frame.width, height: frame.height)
        } action: { stage.landing(part, $0) }
    }
}

struct WatchChatView: View {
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
    /// What the messages open over the chat, once for all of them (a bubble only reports the tap: `WatchRichHost`).
    @State private var richHost = WatchRichHost()
    @State private var richModels = WatchRichModels()
    @State private var richSheet: WatchRichSheet?
    @State private var phoneTarget: WatchOpenTarget?
    @State private var webURL: URL?
    @State private var scrollState: WatchScrollState = .atEnd
    @State private var scrollRequest = 0
    /// A chat opens at its end, the newest message, as on the iPhone. Jumps go by edge, never to a marker.
    @State private var position = ScrollPosition(idType: String.self, edge: .bottom)
    /// The chat has been placed at its end once: reaching the top after that is the person's own scrolling.
    @State private var settled = false
    /// The visible part reaches the top of the transcript (so an older page is due when the status turns `.more`).
    @State private var nearTop = false
    /// While an older page is on its way, what is on screen stays put (not observed: it changes every frame).
    @State private var olderPage = OlderPageHold()
    /// The controls (bottom bar, Back) slide out while the person reads toward older messages (see `WatchChromeVisibility`).
    @State private var chrome = WatchChromeVisibility()
    @State private var chromeTask: Task<Void, Never>?
    /// Scroll direction bookkeeping: changes every frame, so not observed.
    @State private var tracker = ScrollTracker()
    /// Where the bar's parts rest, told to the root once their slides have stopped (`WatchLandingReports`).
    @State private var landing = WatchLandingReports()
    /// Whether the touch in progress is a swipe to the right (decided by its first movement: `WatchBackSwipe.Intent`).
    @State private var swipeIntent = SwipeIntentBox()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The bot menu, opened by a tap on the bot's face in the bar (`WatchBotMenuView`).
    @State private var botMenu = false
    /// The transcript holds the Digital Crown; `crownKeeper` makes a new transcript when something else took it.
    @FocusState private var transcriptFocused: Bool
    @State private var crownKeeper = WatchCrownKeeper()
    #if DEBUG
    /// `-WatchFocusThief`: a tap on a message puts a tiny scroll view under the transcript, and a scroll view that
    /// appears takes the crown (the way the chat takes it from the carousel, or a scroll view in a bubble would). The
    /// chat has to get it back by itself. `-WatchCrownKeeperOff` switches the keeper off to see the crown stay lost.
    @FocusState private var thiefFocused: Bool
    @State private var thiefShown = false
    private var thief: Bool { ProcessInfo.processInfo.arguments.contains("-WatchFocusThief") }
    #endif
    private var bot: WatchBot? { store.bot(route.bot) }
    #if DEBUG
    private var focusName: String { route.isThread ? "thread" : "chat" }
    private func focusSet(_ focused: Bool) { WatchFocusLog.set(focusName, focused) }
    private func focusNote(_ event: String) { WatchFocusLog.note(focusName + " " + event + " (transcript " + String(transcriptFocused) + ")") }
    #endif

    /// The bot's face in the bottom bar's centre, and the down arrow that takes its place: as small as the corner
    /// buttons beside them.
    private var face: CGFloat { WatchCornerIcon.side }
    /// The glass ring around the portrait in the bar.
    private static let facePadding: CGFloat = 3
    /// How far from the end still counts as "at the end" (the bar's own room is the scroll view's safe area).
    private let endSlack: CGFloat = 24

    var body: some View {
        let _ = WatchPerf.count(.chatBody)
        lifecycle(
            transcript
                // Comes in from above the screen with the portrait's flight (and goes back the same way).
                .offset(y: stage.placed ? 0 : -WatchScreen.bounds.height)
                // The system bottom bar: toolbar-sized buttons in the display's corners, kept inside its rounded edge,
                // and the transcript ends above it.
                .toolbar {
                    if let back = stage.back {
                        ToolbarItem(placement: .topBarLeading) {
                            Button { goBack() } label: { corner("chevron.left") }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Back").accessibilityIdentifier("watch.back")
                                // A toolbar item does not move with the chat's offset: it follows a swipe itself.
                                .offset(x: (stage.placed ? 0 : -80) + stage.swipeOffset, y: backOut && !reduceMotion ? -90 : 0)
                                .opacity(backOut && reduceMotion ? 0 : 1)
                                .allowsHitTesting(!backOut)
                        }
                    }
                }
        )
        // A clearly horizontal swipe to the right, anywhere in a chat opened from the list, is Back. (The chat is the
        // stack's root content with its own flight, so the system's swipe-back has nothing to pop; a thread, which is
        // pushed, keeps the system's.) Vertical scrolling and taps never reach it: see `WatchBackSwipe`.
        // In screen coordinates: the chat itself moves with the finger, so its own space would chase it.
        .simultaneousGesture(DragGesture(minimumDistance: 24, coordinateSpace: .global)
            .onChanged { drag in
                #if DEBUG
                WatchPerfMonitor.scroll("drag dx=\(Int(drag.translation.width)) dy=\(Int(drag.translation.height))")
                #endif
                guard stage.back != nil, presentation == .none, !reduceMotion else { return }
                // Only a touch that began clearly horizontal is a swipe; the scroll view's own drag is never one.
                guard swipeIntent.value.feed(width: Double(drag.translation.width), height: Double(drag.translation.height),
                                             scrolling: tracker.interacting) else { return }
                stage.swipeMoved?(drag.translation)
            }
            .onEnded { drag in
                let isSwipe = swipeIntent.value.verdict == .back
                swipeIntent.value.reset()
                guard isSwipe, stage.back != nil, presentation == .none else { return }
                if reduceMotion {
                    // Reduce Motion: the Back button's fade, no following.
                    if WatchBackSwipe.isBack(width: drag.translation.width, height: drag.translation.height) { goBack() }
                } else if stage.swipeEnded?(drag.translation, drag.predictedEndTranslation) == true {
                    WKInterfaceDevice.current().play(.click)
                    dictation.cancel()
                }
            })
        // No navigation title: a bot's name can be long and the bar keeps only Back. The name stays for VoiceOver
        // (the portrait in the bar and the header line below).
        // The bar: keyboard, the bot's face and microphone in one row at the bottom edge, close together and centred,
        // as low as the display's rounded corners allow. Our own overlay, because the system's bottom bar puts its
        // items far out in the corners.
        .overlay {
            HStack(spacing: WatchBarMetrics.gap) { composer }
                // One transform for all three controls: a TextFieldLink and a Button must not take separate
                // hide/show paths. Use a whole display's height, including the bottom safe area and glass halo.
                .offset(y: barLift)
                .opacity(barFade)
                .allowsHitTesting(stage.placed && !barsOut)
                .padding(.bottom, WatchBarMetrics.bottomInset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .ignoresSafeArea()
        }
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
            WatchApprovalMoreSheet(decide: decide, message: store.pendingApproval(in: route.conversation))
        }
        .sheet(isPresented: Binding(
            get: { presentation.isApprovalSheet && store.pendingApproval(in: route.conversation) != nil },
            set: { if !$0 && presentation.isApprovalSheet { presentation = .none } }
        )) {
            if let message = store.pendingApproval(in: route.conversation) { approvalSheet(message) }
        }
        .sheet(isPresented: $botMenu) {
            WatchBotMenuView(store: store, bot: route.bot, name: route.title) { WatchAvatarView(bot: bot, name: route.title, size: 32) }
        }
        // The messages' own sheets: a link, a table, some code, \"Show more\", \"Open on iPhone\" (and its Handoff activity).
        .sheet(item: $richSheet) { presented in WatchRichSheetView(sheet: presented, host: richHost) }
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

    /// The transcript: its scroll view and what reads its scrolling (the controls, older pages, the end).
    private var transcript: some View {
        ScrollView {
            // Not lazy: at most 200 messages, and exact heights keep the end and an older page from jumping.
            VStack(alignment: .leading, spacing: 7) {
                historyRow
                let messages = store.messages(in: route.conversation)
                let _ = richModels.keep(messages.lazy.map(\.id))
                ForEach(messages) { message in
                    messageView(message)
                        .id(message.id)
                        #if DEBUG
                        .onAppear { WatchPerfMonitor.contentShown() }
                        #endif
                }
                if dictation.phase.hasBubble {
                    HStack {
                        Spacer(minLength: 20)
                        // Reads the microphone's levels and the countdown itself (ten times a second): the chat does not.
                        WatchDictationBubble(dictation: dictation, autoSend: store.local.autoSend, reduceMotion: reduceMotion)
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
            .onTapGesture {
                // The controls came back by a tap: the next scroll up (the same direction as the last) hides them again.
                tracker.detector.reset()
                chromeEvent { $0.tapped() }
                #if DEBUG
                focusNote("content tapped")
                if thief { thiefShown = true }
                #endif
                // Nothing under a message may keep the crown: if something took it, the transcript gets it back.
                keepCrown(after: .milliseconds(150))
            }
        }
        .scrollPosition($position)
        // A link in a message's words opens the link sheet (one action for the whole chat).
        .environment(\.openURL, richHost.openLink)
        .id(crownKeeper.identity)
        .focused($transcriptFocused)
        .onChange(of: transcriptFocused) { _, focused in
            crownKeeper.focusChanged(focused)
            #if DEBUG
            focusSet(focused)
            #endif
            if !focused { keepCrown(after: .milliseconds(450)) }
        }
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
            // `scrollTo(y:)` counts from the content's top edge as it rests under the top inset (0 = at the top), while
            // `visibleRect.minY` is negative there: add the inset back.
            WatchScrollSpot(height: geometry.contentSize.height, offset: geometry.visibleRect.minY + geometry.contentInsets.top,
                            fits: geometry.containerSize.height > 0 && geometry.contentSize.height <= geometry.containerSize.height)
        } action: { (old: WatchScrollSpot, new: WatchScrollSpot) in
            holdOlderPage(old, new)
        }
        // The first page arrived (a live chat opens empty): start at its end.
        .onChange(of: store.history(in: route.conversation) == .loading) { (_: Bool, loading: Bool) in
            if !loading { followEnd() }
        }
        // The status turned `.more` with the top reached before it was (the first page came in): ask by itself. A page
        // that has just arrived over a top still in view asks for nothing more (`WatchOlderPaging`).
        .onChange(of: store.history(in: route.conversation)) { _, status in
            if olderPage.paging.statusChanged(more: status == .more, settled: settled, waiting: olderPage.waiting) { loadOlderNow() }
        }
        // Which way the person scrolls (hysteresis in the detector) and whether the very end is reached.
        .onScrollGeometryChange(for: WatchScrollSample.self) { (geometry: ScrollGeometry) -> WatchScrollSample in
            WatchScrollSample(
                y: geometry.visibleRect.minY,
                remaining: geometry.contentSize.height + geometry.contentInsets.bottom - geometry.visibleRect.maxY,
                contentHeight: geometry.contentSize.height,
                viewport: geometry.visibleRect.height)
        } action: { (old: WatchScrollSample, new: WatchScrollSample) in
            scrolled(old, new)
        }
        .onScrollPhaseChange { _, phase in
            #if DEBUG
            WatchPerfMonitor.scroll("phase \(phase) follow=\(tracker.followEnd)")
            #endif
            tracker.programmatic = phase == .animating
            // A finger on the scroll view (down, dragging, or the coasting after it) ends the ask for the end at once and
            // holds up what changes the rows' heights; nothing here scrolls against it.
            let touching = phase == .tracking || phase == .interacting || phase == .decelerating
            tracker.interacting = phase == .interacting
            tracker.touching = touching
            tracker.follow.touch(touching)
            WatchScrollGate.shared.setBusy(touching)
        }
        .onScrollGeometryChange(for: WatchScrollState.self) { geometry -> WatchScrollState in
            let remaining = geometry.contentSize.height + geometry.contentInsets.bottom - geometry.visibleRect.maxY
            return remaining > endSlack ? WatchScrollState.moreBelow : WatchScrollState.atEnd
        } action: { _, state in scrollState = state }
        #if DEBUG
        .background {
            if thiefShown {
                ScrollView { Color.clear.frame(width: 2, height: 40) }
                    .frame(width: 2, height: 2)
                    .focused($thiefFocused)
                    .onChange(of: thiefFocused) { _, focused in WatchFocusLog.set("thief", focused) }
                    .accessibilityHidden(true)
            }
        }
        #endif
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
    }

    /// What the chat does as it appears, changes and goes away.
    private func lifecycle(_ content: some View) -> some View {
        content
        // Asked for by the bots list's keyboard (the words) or microphone. The list hands it over only once the chat's
        // flight is over (`entry == .open`), so there is nothing left to wait for: the microphone starts at once.
        .task(id: stage.launch) {
            guard let launch = stage.launch else { return }
            stage.consumeLaunch()
            switch launch {
            case .send(let text): store.send(text, in: route.conversation); requestEnd(explicit: true)
            case .dictate: startDictation()
            }
        }
        .onChange(of: chromeLocked) { _, locked in chromeEvent { $0.setLocked(locked) } }
        .onChange(of: scrollRequest) { followEnd() }
        .onChange(of: store.working.contains(route.conversation)) { scrollRequest += 1 }
        // The card becomes a taller receipt: keep it clear of the bottom bar.
        .onChange(of: store.pendingApproval(in: route.conversation) == nil) { scrollRequest += 1 }
        .onChange(of: store.pendingQuestion(in: route.conversation) == nil) { scrollRequest += 1 }
        .onChange(of: store.messages(in: route.conversation).last?.text) {
            // Follow a reply while it is being written.
            if store.working.contains(route.conversation) { scrollRequest += 1 }
        }
        .onChange(of: dictation.phase) { _, phase in
            #if DEBUG
            WatchPerfMonitor.mark("dictation \(phase.rawValue)")   // the counters at the take's start and end
            #endif
            if phase.hasBubble { requestEnd(explicit: true) }
        }
        .onDisappear {
            chromeTask?.cancel()
            dictation.cancel(); store.close(route.conversation)
            WatchScrollGate.shared.setBusy(false)
            #if DEBUG
            focusSet(false); focusNote("left the tree")
            #endif
        }
        // In front again (a sheet closed, a thread popped, the chat landed): the crown should be the transcript's.
        .onChange(of: crownOwns) { _, owns in if owns { keepCrown(after: .milliseconds(450)) } }
        #if DEBUG
        // `-WatchDictateDemo`: the chat starts a take (the demo engine: words, then quiet) once it has settled.
        .task {
            guard ProcessInfo.processInfo.arguments.contains("-WatchDictateDemo") else { return }
            try? await Task.sleep(for: .milliseconds(1200))
            if dictation.phase.showsComposer { startDictation() }
        }
        // `-WatchSendDemo <text>`: the chat sends this once it has settled (the stream measurements, no dictation needed).
        .task {
            let arguments = ProcessInfo.processInfo.arguments
            guard let flag = arguments.firstIndex(of: "-WatchSendDemo"), arguments.indices.contains(flag + 1) else { return }
            try? await Task.sleep(for: .milliseconds(1500))
            store.send(arguments[flag + 1], in: route.conversation)
        }
        #endif
        .onAppear {
            richHost.present = { richSheet = $0 }
            richHost.onPhone = { phoneTarget = $0 }
            richHost.web = { webURL = $0 }
            store.open(route.conversation)
            store.markRead(route.conversation)
            #if DEBUG
            focusNote("appeared")
            #endif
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

    private static let chromeSpring = Animation.spring(duration: 0.3, bounce: 0)

    /// Runs one event of the controls' state machine inside the slide animation (a fade with Reduce Motion), and
    /// schedules the end of a slide: the next step waits for it, so bar and arrow are never on screen together.
    private func chromeEvent(_ event: (inout WatchChromeVisibility) -> Void) {
        var next = chrome
        event(&next)
        // A geometry callback may report the same direction/end repeatedly. Do not write @State or restart a
        // spring/task for a no-op: that invalidates the transcript while the native scroll view tracks the finger.
        guard next != chrome else { return }
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : Self.chromeSpring) { chrome = next }
        chromeTask?.cancel()
        guard chrome.needsSettling else { return }
        chromeTask = Task {
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 220 : 320))
            guard !Task.isCancelled else { return }
            chromeEvent { $0.settled(atBottom: tracker.atBottom) }
        }
    }

    /// Dictation in progress, the approval sheet or an alert: the controls stay where they are.
    private var chromeLocked: Bool { !dictation.phase.showsComposer || presentation != .none || dictation.failure != nil }

    private func scrolled(_ old: WatchScrollSample, _ new: WatchScrollSample) {
        #if DEBUG
        WatchPerfMonitor.scroll("sample y=\(String(format: "%.1f", new.y)) content=\(String(format: "%.1f", new.contentHeight)) viewport=\(String(format: "%.1f", new.viewport)) remaining=\(String(format: "%.1f", new.remaining)) follow=\(tracker.followEnd) prog=\(tracker.programmatic) person=\(new.isPersonScroll(since: old))")
        #endif
        let atBottom = WatchEndFollow.isAtEnd(new)
        switch tracker.follow.step(old: old, new: new, hasMessages: !store.messages(in: route.conversation).isEmpty,
                                   olderPageWaiting: olderPage.waiting, animating: tracker.programmatic) {
        case .done: settle()
        // The view was resized (the bars coming in) or its content changed before the end was reached.
        case .scrollAgain:
            #if DEBUG
            WatchPerfMonitor.scroll("scrollTo end (follow again)")
            #endif
            position.scrollTo(edge: .bottom)
        case .wait: break
        }
        if atBottom != tracker.atBottom {
            tracker.atBottom = atBottom
            if atBottom { tracker.away = false; chromeEvent { $0.reachedBottom() } }
        }
        // Only the person's movement counts: not the chat being placed, an older page arriving, our own scrollTo,
        // nor the content growing under a reply.
        guard stage.placed, settled, !tracker.programmatic, !olderPage.waiting,
              new.isPersonScroll(since: old) else { tracker.detector.reset(); return }
        // A rubber-band bounce past the end is not a scroll back.
        let y = new.y + min(0, new.remaining)
        switch tracker.detector.feed(y) {
        case .up: tracker.followEnd = false; tracker.away = true; chromeEvent { $0.scrolledUp() }
        case .down: if !atBottom { chromeEvent { $0.scrolledDown() } }
        case nil: break
        }
    }

    /// Only the person's own scrolling reads older pages, never the first layout before the chat is at its end.
    private func nearTopChanged(_ nearTop: Bool) {
        self.nearTop = nearTop
        if olderPage.paging.topChanged(nearTop, settled: settled, more: store.history(in: route.conversation) == .more,
                                       waiting: olderPage.waiting) { loadOlderNow() }
    }

    /// The end is asked for: go there now, and again whenever the layout changes (the rows get their real heights, a
    /// reply grows) until the view is at the end (`scrolled`). Replaces fixed waits of 150 and 300 ms.
    /// The finger wins: not while a finger is on the scroll view, and not for what the chat does by itself (a reply
    /// growing, a card turning into a receipt) once the person has scrolled away from the end to read.
    private func followEnd() {
        tracker.followEnd = true
        guard tracker.followEnd, !tracker.away else {
            #if DEBUG
            WatchPerfMonitor.scroll("followEnd refused touching=\(tracker.touching) away=\(tracker.away)")
            #endif
            return
        }
        position.scrollTo(edge: .bottom)
    }

    /// Asks for the end. `explicit`: the person did it (a message sent, a dictation started), which brings them back.
    private func requestEnd(explicit: Bool = false) {
        if explicit { tracker.away = false }
        scrollRequest += 1
    }

    /// The chat is at its end with its messages in: reaching the top after this is the person's own scrolling.
    private func settle() {
        guard !settled else { return }
        settled = true
        askIfShort()
    }

    /// Content shorter than the screen can't be scrolled to its top: the next page is read by itself, until it fills it.
    private func askIfShort() {
        let paging = olderPage.paging
        if olderPage.paging.layoutChanged(fits: paging.fits, settled: settled, more: store.history(in: route.conversation) == .more,
                                          waiting: olderPage.waiting) { loadOlderNow() }
    }

    /// The next older page (by reaching the top, or the Load earlier / Try Again button): what is on screen stays put.
    private func loadOlderNow() {
        olderPage.paging.requested()
        olderPage.waiting = true
        olderPage.firstID = store.messages(in: route.conversation).first?.id
        store.loadOlder(in: route.conversation)
    }

    /// Back to the bots list: the Back button and a swipe to the right (same flight, same click).
    /// The stage the bar's parts report to: while the chat is in its place their frames are told once their slides stop.
    private var reporting: WatchChatStage {
        var staged = stage
        let direct = stage.placed && !stage.holdsFace ? false : true
        staged.landing = { part, rect in
            // Once placed, the resting face has not moved: only its decorative hide/show transform has.
            // Nothing in the carousel needs these animation frames, even debounced. Keeping the last flight
            // measurement avoids scheduling/cancelling geometry-report tasks during a finger drag.
            guard direct else { return }
            landing.direct(part, rect, send: stage.landing)
        }
        return staged
    }

    private func goBack() {
        guard let back = stage.back else { return }
        WKInterfaceDevice.current().play(.click)
        // The controls are back in place first (they may be slid out after reading older messages): the portrait
        // flies from the bar's face and the carousel shows its buttons where the bar's are.
        chromeEvent { $0.leaving() }
        dictation.cancel(); back()
    }

    /// The chat is in front and should hold the crown (`WatchCrownKeeper.chatOwns`): its own sheets (an approval, a
    /// question, the bot menu) count with the ones its messages open.
    private var crownOwns: Bool {
        let own = presentation == .none && !botMenu ? 0 : 1
        return WatchCrownKeeper.chatOwns(placed: stage.placed, covered: stage.covered, sheets: WatchCrownSheets.shared.open + own)
    }

    /// Gets the crown back for the transcript if something took it while the chat is in front: a new transcript (the
    /// only thing that gets it back on watchOS, see `WatchCrownKeeper`), at the place the old one was.
    private func keepCrown(after delay: Duration) {
        #if DEBUG
        if WatchFocusLog.keeperOff { return }
        #endif
        Task {
            try? await Task.sleep(for: delay)
            let offset = tracker.offset, atEnd = scrollState == .atEnd
            guard crownKeeper.renewIfLost(owns: crownOwns) else { return }
            if !atEnd, let offset { position.scrollTo(y: offset) }
            #if DEBUG
            focusNote("renewed → identity \(crownKeeper.identity), at \(atEnd ? "end" : String(Int(offset ?? -1)))")
            #endif
        }
    }

    private func holdOlderPage(_ old: WatchScrollSpot, _ new: WatchScrollSpot) {
        tracker.offset = new.offset
        // The end was asked for and the layout changed since (rows got their heights): the end again.
        if tracker.followEnd, !olderPage.waiting, new.height != old.height {
            #if DEBUG
            WatchPerfMonitor.scroll("scrollTo end (height \(Int(old.height))→\(Int(new.height)))")
            #endif
            position.scrollTo(edge: .bottom)
        }
        guard olderPage.waiting else {
            // A long message's parsed text replaced its placeholder while the person is away from the end: what is on
            // screen stays where it is (`WatchSwapHold`).
            if new.height != old.height,
               let target = WatchSwapHold.target(oldOffset: old.offset, newOffset: new.offset, oldHeight: old.height, newHeight: new.height,
                                                 sinceSwap: WatchScrollGate.shared.takeSwap(),
                                                 atEnd: tracker.atBottom, following: tracker.followEnd, touching: tracker.touching,
                                                 olderPageWaiting: false) {
                #if DEBUG
                WatchPerfMonitor.scroll("hold swap \(Int(old.offset))→\(Int(target)) (height \(Int(old.height))→\(Int(new.height)))")
                #endif
                position.scrollTo(y: target)
            }
            guard new.height != old.height || new.fits != old.fits else { return }
            if olderPage.paging.layoutChanged(fits: new.fits, settled: settled, more: store.history(in: route.conversation) == .more,
                                              waiting: false) { loadOlderNow() }
            return
        }
        olderPage.paging.fits = new.fits
        // Only an older page arriving is held; the spinner or the error replacing one another at the top are meant to be seen.
        if new.height != old.height, store.messages(in: route.conversation).first?.id != olderPage.firstID {
            let target = old.offset + (new.height - old.height)
            if abs(new.offset - target) > 1 { position.scrollTo(y: target) }
        }
        if store.history(in: route.conversation) != .loadingOlder {
            olderPage.waiting = false
            olderPage.paging.pageEnded()
            askIfShort()
        }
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
        case .historyStart:
            return false   // scrolled by hand (axe swipes): the person's own scrolling reads the older page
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
        case .historyLoading, .historyError:
            // The top of the transcript as the person's own scrolling reaches it: the chat asks for an older page itself.
            Task {
                try? await Task.sleep(for: .milliseconds(800))
                settled = true
                position.scrollTo(edge: .top)
            }
            return true
        case .botMenu, .thinkingGauge:
            botMenu = true
            return false
        case .liveQuestionSheet, .liveApprovalSheet:
            // Once the plugin's answer is in and the card is on screen: the request full screen, as a tap opens it.
            Task {
                try? await Task.sleep(for: .milliseconds(1500))
                presentation = screen == .liveQuestionSheet ? .questionSheet : .approvalSheet
            }
            return false
        case .rich, .richScrolled, .richTable, .richWide, .richCards, .richUnsupported:
            guard let target = screen.richTarget else { return false }
            Task {
                try? await Task.sleep(for: .milliseconds(700))
                position.scrollTo(id: target.id, anchor: target.anchor)
            }
            return true
        default:
            return false
        }
    }
    #endif

    /// Above the oldest message shown (`WatchHistoryTopView`).
    private var historyRow: some View {
        WatchHistoryTopView(
            status: store.history(in: route.conversation),
            hasMessages: !store.messages(in: route.conversation).isEmpty,
            chat: store.openTarget(bot: route.bot, conversation: route.conversation, isThread: route.isThread),
            loadEarlier: loadOlderNow)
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
                    if message.askID == nil {
                        Text("Demo approval · nothing will run").font(.caption2).foregroundStyle(.secondary)
                    } else if !message.offers(.runOnce) {
                        Text(WatchApprovalWords.tooLong).font(.caption2).foregroundStyle(.secondary)
                    }
                    // Small screen, small controls: compact glass capsules, not the system's full-height buttons.
                    if message.offers(.runOnce) {
                        WatchSheetButton(title: WatchApprovalChoice.runOnce.buttonTitle, tint: WatchPalette.strong) { decide(.runOnce) }
                            .accessibilityIdentifier("watch.approval.run")
                    }
                    WatchSheetButton(title: WatchApprovalChoice.reject.buttonTitle, tint: .red.opacity(0.6)) { decide(.reject) }
                        .accessibilityIdentifier("watch.approval.reject")
                    if message.offersMore {
                        WatchSheetButton(title: "More…") { presentation = .approvalOptions }
                            .accessibilityIdentifier("watch.approval.more")
                    }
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
            if message.offers(.allowForChat) {
                Button(WatchApprovalChoice.allowForChat.buttonTitle) { decide(.allowForChat) }
            }
            if message.offers(.alwaysAllow) {
                Button("Always Allow…") {
                    Task {
                        try? await Task.sleep(for: .milliseconds(500))
                        if presentation.isApprovalSheet { presentation = .alwaysAllowConfirmation }
                    }
                }
            }
            Button("Cancel", role: .cancel) { }
        }
        .confirmationDialog("Always Allow This Command?", isPresented: presenting(.alwaysAllowConfirmation), titleVisibility: .visible) {
            Button(WatchApprovalChoice.alwaysAllow.buttonTitle, role: .destructive) { decide(.alwaysAllow) }
            Button("Cancel", role: .cancel) { }
        } message: { Text(message.askID == nil ? "Demo only. No permission is saved and nothing is run." : WatchApprovalWords.always) }
    }

    private func decide(_ choice: WatchApprovalChoice) {
        presentation = .none
        WKInterfaceDevice.current().play(.click)
        store.approve(choice, in: route.conversation)
    }

    @ViewBuilder private func messageView(_ message: WatchMessage) -> some View {
        if message.note {
            // The watch's own line (not sent, not changed): a little brighter than the transcript's grey, with a mark.
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: "exclamationmark.circle").font(.system(size: 10)).accessibilityHidden(true)
                Text(message.text).multilineTextAlignment(.leading)
            }
            .font(.caption2).foregroundStyle(.primary.opacity(0.8))
            .padding(.horizontal, 8).padding(.vertical, 5)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12))
            .frame(maxWidth: .infinity, alignment: .center)
            .accessibilityElement(children: .combine)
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
        WatchStableBubble(message: message, speaker: route.title,
                          chat: store.openTarget(bot: route.bot, conversation: route.conversation, isThread: route.isThread),
                          host: richHost) {
            bubbleContent(message)
        }.equatable()
    }

    private func bubbleContent(_ message: WatchMessage) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            // No author line: the bubble's side and tint say who wrote it; VoiceOver hears the name.
            // Markdown, tables, code and cards as the watch draws them (WatchRichView); what it can't is "Open on iPhone".
            WatchRichView(model: richModels.model(for: message, speaker: message.isUser ? "You" : route.title,
                                                  chat: store.openTarget(bot: route.bot, conversation: route.conversation, isThread: route.isThread)),
                          host: richHost)
                .equatable()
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
                requestEnd(explicit: true)
            }
            .buttonStyle(.plain).disabled(inputDisabled)
            .offset(side(-1)).allowsHitTesting(!barsOut)
            .accessibilityLabel("Write").accessibilityIdentifier("watch.write")
        } else {
            Button { dictation.cancel() } label: { corner("xmark") }
                .buttonStyle(.plain)
                .offset(side(-1)).allowsHitTesting(!barsOut)
                .accessibilityLabel("Cancel dictation").accessibilityIdentifier("watch.dictation.cancel")
        }
        Button { botMenu = true } label: {
            // The portrait sits inside a glass circle as big as the side buttons (Liquid Glass, like theirs). The flight
            // lands on the portrait; the glass comes up after it, so nothing flies with a ring it hasn't earned yet.
            ZStack {
                Color.clear.frame(width: face, height: face)
                    .glassEffect(.regular.interactive(), in: Circle())
                    .opacity(stage.holdsFace ? 0 : 1)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: stage.holdsFace)
                    .accessibilityHidden(true)
                WatchAvatarView(bot: bot, name: route.title, size: face - 2 * Self.facePadding)
                    .barPart(.face, reporting, lift: barLift)
                    .opacity(stage.holdsFace ? 0 : 1)
                    .transaction(value: stage.holdsFace) { $0.animation = nil }
            }
            .frame(width: face, height: face)
            .contentShape(Circle().inset(by: -6))
        }
            .buttonStyle(.plain)
            .allowsHitTesting(!barsOut)
            .accessibilityLabel("\(route.title) menu").accessibilityIdentifier("watch.chat.avatar")
        if dictation.phase.showsComposer && store.dictation == .device {
            // Apple Watch dictation: the system's text input, which offers the microphone.
            TextFieldLink(prompt: Text("Dictate")) {
                corner("mic.fill")
            } onSubmit: { text in
                store.send(text, in: route.conversation)
                requestEnd(explicit: true)
            }
            .buttonStyle(.plain).disabled(inputDisabled)
            .offset(side(1)).allowsHitTesting(!barsOut)
            .accessibilityLabel("Dictate message").accessibilityIdentifier("watch.dictate")
        } else if dictation.phase.showsComposer {
            // Hermes dictation: the watch records, Hermes transcribes, the words go as a message.
            Button { startDictation() } label: { corner("mic.fill") }
                .buttonStyle(.plain).disabled(inputDisabled)
                .offset(side(1)).allowsHitTesting(!barsOut)
                .accessibilityLabel("Dictate message").accessibilityIdentifier("watch.dictate")
        } else {
            Button { dictation.finish() } label: { corner("arrow.up", prominent: true) }
                .buttonStyle(.plain)
                .offset(side(1)).allowsHitTesting(!barsOut)
                .overlay { WatchSilenceRing(dictation: dictation, autoSend: store.local.autoSend) }
                .accessibilityLabel("Send dictation")
                .modifier(WatchSilenceValue(dictation: dictation, autoSend: store.local.autoSend))
                .accessibilityIdentifier("watch.dictation.send")
                .disabled(dictation.phase == .transcribing)
        }
    }

    /// Where a corner button waits while the chat is not placed: outside the screen on its own side (-1 left, 1 right).
    private func side(_ direction: CGFloat) -> CGSize {
        CGSize(width: stage.placed ? 0 : direction * (WatchScreen.bounds.width + face), height: 0)
    }
    private var barsOut: Bool { !chrome.barsVisible }
    /// How far the bar slides down while out (none with Reduce Motion: it fades).
    private var barLift: CGFloat { barsOut && !reduceMotion ? WatchScreen.bounds.height + face : 0 }
    /// Back goes out and returns with the bar (one flag in `WatchChromeVisibility`).
    private var backOut: Bool { !chrome.backVisible }
    /// With Reduce Motion the controls fade instead of sliding.
    private var barFade: Double { barsOut && reduceMotion ? 0 : 1 }

    private func startDictation() {
        dictation.start(engine: store.dictationEngine(for: route.conversation, autoSend: store.local.autoSend),
                        autoSend: store.local.autoSend) { text in
            store.send(text, in: route.conversation)
            requestEnd(explicit: true)
        }
    }

    private func corner(_ symbol: String, prominent: Bool = false) -> some View {
        WatchCornerIcon(symbol: symbol, prominent: prominent)
    }
    private var inputDisabled: Bool { store.state(in: route.conversation) != .idle }
}

/// Freeze the complete bubble, not only its Markdown child, across chrome updates. The glass, attachment and
/// thread layout otherwise rebuilds when the chat's bar animates. Message equality includes attachments/replies;
/// the chat address and speaker fence gateway/route changes. Actions capture the chat's stable State locations.
struct WatchStableBubble<Content: View>: View, Equatable {
    let message: WatchMessage
    let speaker: String
    let chat: WatchOpenTarget
    let host: WatchRichHost
    @ViewBuilder var content: () -> Content

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.message == rhs.message && lhs.speaker == rhs.speaker && lhs.chat == rhs.chat && lhs.host === rhs.host
    }

    var body: some View { content() }
}

/// The transcript's height and how far it is scrolled, for keeping an older page from moving what is on screen.
struct WatchScrollSpot: Equatable {
    var height: CGFloat
    var offset: CGFloat
    /// The content is shorter than the screen.
    var fits = false
}

/// What the scroll view reports for the controls: where it is, how far from the end, how tall the content is.
struct WatchScrollSample: Equatable {
    var y: CGFloat
    var remaining: CGFloat
    var contentHeight: CGFloat
    /// The height of what is in view. The bars sliding in as the chat lands resize it for about half a second, and
    /// `y` moves with it (the end stays where it was).
    var viewport: CGFloat = 0

    /// Whether `y` moved because the person scrolled, not because the content grew or the view was resized: the
    /// latter read as scrolling back and slid the controls out (and in again) right after the chat opened.
    func isPersonScroll(since old: WatchScrollSample) -> Bool {
        contentHeight == old.contentHeight && viewport == old.viewport
    }
}

/// Direction detection and its flags. A plain class: it changes every frame and must not redraw the chat.
final class ScrollTracker {
    var detector = WatchScrollDirectionDetector(threshold: 8)
    var atBottom = true
    /// A scroll we started (the arrow, the end after a send): not the person's.
    var programmatic = false
    /// A finger is down, dragging, or the content is coasting after it (`ScrollPhase`); `interacting`: dragging.
    var touching = false
    var interacting = false
    /// The person scrolled up to read: what the chat does by itself does not take them back to the end.
    var away = false
    /// Where the transcript is scrolled to (`ScrollPosition.scrollTo(y:)`): a new transcript starts there.
    var offset: CGFloat?
    /// The end was asked for and is not reached yet: layout changes scroll to it again (`WatchEndFollow`).
    var follow = WatchEndFollow()
    var followEnd: Bool {
        get { follow.asked }
        set { if newValue { follow.ask() } else { follow.drop() } }
    }
}

/// Set while an older page is on its way. A plain class: changing it must not redraw the chat.
final class OlderPageHold {
    var waiting = false
    /// The oldest message when the read began: while it is still the first, only the top row changed (spinner, error).
    var firstID: String?
    /// When the next page is asked for (`WatchOlderPaging`).
    var paging = WatchOlderPaging()
}

/// A corner button of a bottom bar, as big as the system's toolbar buttons (Back): 34 pt, 30 pt on the narrowest
/// watches. Glass, white symbol; the dictation send button is tinted.
struct WatchCornerIcon: View {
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

/// The bubble of a take in progress: the waveform (or "Transcribing…"). It reads the dictation's levels and countdown,
/// which change ten times a second, in its own body, so the chat view is not drawn again for each reading.
struct WatchDictationBubble: View {
    let dictation: WatchDictation
    let autoSend: Bool
    let reduceMotion: Bool

    var body: some View {
        Group {
            if dictation.phase == .transcribing {
                Text("Transcribing…").font(.footnote)
            } else {
                // What the microphone heard, newest on the right; still while the countdown runs.
                WatchWaveform(levels: dictation.levels, reduceMotion: reduceMotion)
                    .frame(height: 32)
                    .accessibilityLabel(autoSend && dictation.countdown.progress > 0 ? "Sending after silence" : "Listening")
            }
        }
        .padding(12)
        .glassEffect(.regular.tint(WatchPalette.strong), in: RoundedRectangle(cornerRadius: 16))
    }
}

/// The Send button's ring. Drawn from the clock, every frame: it fills evenly (not a step per microphone reading) and
/// runs back to empty when speech returns. Not at all with Auto-Send After Silence off. Its own view, so the countdown
/// (it changes with every reading) is read here and not in the chat.
struct WatchSilenceRing: View {
    let dictation: WatchDictation
    let autoSend: Bool

    var body: some View {
        if autoSend {
            TimelineView(.animation(paused: !dictation.phase.isCapturing)) { timeline in
                Circle().trim(from: 0, to: dictation.countdown.progress(at: timeline.date))
                    .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90)).padding(-2)
            }
        }
    }
}

/// VoiceOver's value of the Send button (the countdown's percent), read in the modifier's own body for the same reason.
struct WatchSilenceValue: ViewModifier {
    let dictation: WatchDictation
    let autoSend: Bool

    func body(content: Content) -> some View {
        content.accessibilityValue(autoSend ? "Silence countdown \(Int(dictation.countdown.progress * 100)) percent" : "")
    }
}

/// The recording bubble's bars: they react to the microphone's level while there is speech and keep a calm, slow
/// swell travelling across them in quiet (phase from the clock, so it lives the whole take). Reduce Motion: in quiet
/// the bars rest, small and still.
struct WatchWaveform: View {
    let levels: [Double]
    let reduceMotion: Bool

    /// Idle height (0…1) of bar `index` at `time`: low, with a gentle wave drifting across.
    static func idle(index: Int, time: TimeInterval, reduceMotion: Bool) -> Double {
        guard !reduceMotion else { return 0.1 }
        return 0.14 + 0.1 * sin(time * 2.4 - Double(index) * 0.55)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 3) {
                ForEach(Array(levels.enumerated()), id: \.offset) { index, level in
                    let height = max(level, Self.idle(index: index, time: time, reduceMotion: reduceMotion))
                    Capsule().fill(.white).frame(width: 4, height: 5 + 23 * height)
                }
            }
            .animation(.linear(duration: 0.1), value: levels)
        }
        .accessibilityIdentifier("watch.dictation.wave")
    }
}

/// The back swipe's verdict for the touch in progress. A plain class: it changes with every sample of the drag.
final class SwipeIntentBox {
    var value = WatchBackSwipe.Intent()
}
