import SwiftUI
import WatchKit

enum WatchRoute: Hashable {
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

/// What the chat should do once it has come in: the bots list's keyboard and microphone start something.
enum WatchChatLaunch: Equatable {
    case dictate
    case send(String)
}

/// Which of the bar's three places.
enum WatchBarPart: Hashable { case keyboard, face, microphone }

struct WatchRootView: View {
    let store: WatchStore
    @State private var path: [WatchRoute] = []
    @Environment(\.scenePhase) private var scenePhase
    /// Bots list → chat. The chat is the stack's root content, not a pushed route, so the bot's portrait can fly
    /// into the bar (a system push cannot carry one view across two screens). Threads and Settings still push.
    @State private var entry: WatchChatEntry = .list
    @State private var openRoute: WatchRoute?
    /// The carousel row of the open chat (its id differs from the chat's own in All Gateways Together).
    @State private var openCarouselID: String?
    @State private var carousel = WatchCarousel()
    @State private var carouselPosition = ScrollPosition(idType: String.self)
    @State private var listPosition = ScrollPosition(idType: String.self)
    /// The Digital Crown belongs to the carousel's scroll view; it has to be asked for again once a chat, Settings or
    /// the gateway list has been up (focus stays where it last was, on the chat's transcript).
    @FocusState private var carouselFocused: Bool
    /// The carousel's (or the list's) scroll view identity: a new one gets the crown back after a chat (`WatchCrownKeeper`).
    @State private var crownKeeper = WatchCrownKeeper()
    /// The chat following a swipe to the right, the bots list showing behind it (`WatchBackSwipe.Drag`).
    @State private var backDrag = WatchBackSwipe.Drag()
    @State private var tracker = CarouselTracker()
    /// Where the centred portrait rests, on screen: where a flight starts and ends.
    @State private var restRect: CGRect = .zero
    @State private var barFrames: [WatchBarPart: CGRect] = [:]
    /// The bar's face as the chat last measured it: the carousel's buttons wait at the bar's places before any chat opened this run.
    @State private var lastFace: CGRect?
    @State private var launch: WatchChatLaunch?
    /// Set when the mounting chat has reported where the bar's face is (`place()` waits for it).
    @State private var faceMeasured = WatchSignal()
    /// The carousel keeps the order it first showed (opening a bot moves it to the top of `store.bots`, which would
    /// shift the rows under the flying portrait); bots that appear later are added at the end.
    @State private var carouselOrder: [String] = []
    @State private var epoch = 0
    @State private var settleTask: Task<Void, Never>?
    /// The carousel's touch bookkeeping (`WatchRowTouch`): a tap that only stopped the deceleration is still a tap.
    @State private var rowTouch = WatchRowTouch()
    @GestureState private var catchingTouch = false
    @State private var pendingFlick: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// A plain fade instead of the portrait's flight: Reduce Motion, and the list (its tiles scroll, so a flight has no fixed start).
    private var simpleTransition: Bool { reduceMotion || store.local.botsView == .list }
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
    /// A short, calm spring without overshoot: the portrait grows and shrinks in about 0.3 s.
    private static let restSpring = Animation.spring(duration: 0.3, bounce: 0)
    /// Growing and shrinking at rest; Reduce Motion: a short plain ease.
    private var restAnimation: Animation { reduceMotion ? .easeInOut(duration: 0.2) : Self.restSpring }

    private var side: CGFloat { WatchCornerIcon.side }
    private var portraitSize: CGFloat {
        CGFloat(WatchCarousel.portraitSize(screenWidth: Double(WatchScreen.bounds.width), button: Double(side)))
    }
    private var pitch: CGFloat { portraitSize + (store.isAllGateways ? 36 : 26) }
    /// Room under the portrait for the bot's name (and, in All Gateways Together, its gateway's).
    /// The name is a footnote line, so it grows with the text size (and the gateway's small line under it does not).
    @ScaledMetric(relativeTo: .footnote) private var nameLine: CGFloat = 18
    private var nameHeight: CGFloat { (nameLine + (store.isAllGateways ? 12 : 0)).rounded(.up) }
    /// Where the header ends on the screen, as the system laid it out on this very watch (a real one has a different
    /// bar from the simulator): the bottom of the gateway's line where the toolbar put it, less the raise the line is
    /// drawn with (an offset is not part of the frame that is measured).
    @State private var headerMaxY: CGFloat = 0
    /// The gateways' sheet is the header's, but the tap strip over the header opens it too (`WatchGatewayStrip`).
    @State private var gatewaysShown = false
    private var headerBottom: CGFloat { headerMaxY > 0 ? headerMaxY - WatchGatewayButton.headerRaise : 0 }
    /// The resting portrait: big, above the bar's button row, the same on every screen size.
    private var settledPortrait: (diameter: CGFloat, centerY: CGFloat) {
        let screen = WatchScreen.bounds
        let p = WatchCarousel.settledPortrait(screenWidth: Double(screen.width), screenHeight: Double(screen.height),
                                              headerBottom: Double(headerBottom), buttonRowTop: Double(barFrame(.face).midY - side / 2), nameHeight: Double(nameHeight))
        return (CGFloat(p.diameter), CGFloat(p.centerY))
    }
    /// The Settings element at rest: centred between the header and the screen's bottom (no button row under it).
    private var settledSettings: (diameter: CGFloat, centerY: CGFloat) {
        let screen = WatchScreen.bounds
        let p = WatchCarousel.settledSettings(screenWidth: Double(screen.width), screenHeight: Double(screen.height),
                                              headerBottom: Double(headerBottom), bottomInset: Double(WatchBarMetrics.bottomInset),
                                              nameHeight: Double(nameHeight),
                                              limit: Double(settledPortrait.diameter) * WatchCarousel.settingsShare)
        return (CGFloat(p.diameter), CGFloat(p.centerY))
    }
    private var settledRect: CGRect {
        let p = settledPortrait, screen = WatchScreen.bounds
        return CGRect(x: screen.midX - p.diameter / 2, y: p.centerY - p.diameter / 2, width: p.diameter, height: p.diameter)
    }
    private func centeredBot(in bots: [WatchBot]) -> WatchBot? { carousel.centered.flatMap { id in bots.first { $0.id == id } } }

    var body: some View {
        let _ = WatchPerf.count(.rootBody)
        Group {
            if let notice = store.appState.notice {
                WatchNoticeView(notice: notice, retryPhase: store.retryPhase, store: store) { store.tryAgain() }
            } else {
                // The store keeps the order still while the carousel moves or a chat is open (`WatchStore.bots`); it is
                // read once here and handed down (it sorts on every read).
                let bots = store.bots
                botsList(bots)
                    .overlay { flyingLayer(bots) }
                    .overlay(alignment: .topLeading) {
                        // Above the system bar: the whole left of the clock's row opens the gateways.
                        if entry == .list, path.isEmpty, store.showsGatewaySwitcher {
                            WatchGatewayStrip(presented: $gatewaysShown).ignoresSafeArea()
                        }
                    }
            }
        }
        .onOpenURL { url in
            guard url.scheme == "hermeshq-watch", url.host == "bots" else { return }
            if navigationState != .bots { path = []; openRoute = nil; entry = .list }
        }
        // A stale handoff is asked for again when the app comes to the front or shows the bots (`WatchHandoffRefresh`).
        .onAppear { WatchLink.shared.askForHandoff() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { WatchLink.shared.askForHandoff() } }
        .onChange(of: entry) { _, now in if now == .list { WatchLink.shared.askForHandoff() } }
    }

    // MARK: flying pieces

    /// The bar face's place; before the bar has reported it, a guess at the bottom centre.
    private var landingFrame: CGRect { barFrame(.face) }

    private func barFrame(_ part: WatchBarPart) -> CGRect {
        // The corner buttons report their place with the slide-in offset still on them, so only the face (which has
        // none) is trusted; the buttons sit beside it.
        if let face = barFrames[.face] ?? lastFace {
            switch part {
            case .face: return face
            case .keyboard: return face.offsetBy(dx: -(side + WatchBarMetrics.gap), dy: 0)
            case .microphone: return face.offsetBy(dx: side + WatchBarMetrics.gap, dy: 0)
            }
        }
        let screen = WatchScreen.bounds
        let x: CGFloat = switch part {
        case .keyboard: screen.midX - side - WatchBarMetrics.gap - side / 2
        case .face: screen.midX - side / 2
        case .microphone: screen.midX + side / 2 + WatchBarMetrics.gap
        }
        return CGRect(x: x, y: screen.maxY - side - WatchBarMetrics.bottomInset, width: side, height: side)
    }

    /// The carousel's buttons wait exactly where the chat's bar has its own, in the bar's lower row.
    private func carouselFrame(_ part: WatchBarPart) -> CGRect { barFrame(part) }

    /// The tapped portrait and the two side buttons: each one view, moved and resized in one motion, in screen
    /// coordinates, above everything else.
    @ViewBuilder private func flyingLayer(_ bots: [WatchBot]) -> some View {
        GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            ZStack {
                if entry.isFlying, !reduceMotion, let route = openRoute {
                    let rect = entry.isPlaced ? landingFrame : restRect
                    WatchAvatarView(bot: store.bot(route.bot), name: route.title, size: rect.width)
                        .position(x: rect.midX - origin.x, y: rect.midY - origin.y)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                // Bots view List has no buttons; at the Settings item they stay out (waiting at the first bot's place).
                if entry != .open || backDrag.revealsList, store.local.botsView == .carousel,
                   let bot = centeredBot(in: bots) ?? openRoute.flatMap({ store.bot($0.bot) }) ?? bots.first {
                    ForEach([WatchBarPart.keyboard, .microphone], id: \.self) { part in
                        let rect = entry.isPlaced && !backDrag.revealsList ? barFrame(part) : carouselFrame(part)
                        // Settings is pushed over the list: the carousel's buttons are not drawn above it.
                        let away = entry == .list && (!carousel.showsSideButtons || !path.isEmpty)
                        sideButton(part, bot: bot)
                            .frame(width: side, height: side)
                            .position(x: rect.midX - origin.x, y: rect.midY - origin.y)
                            .offset(x: away ? (part == .keyboard ? -170 : 170) : 0)
                            .opacity(reduceMotion && away ? 0 : 1)
                            .allowsHitTesting(entry == .list && carousel.showsSideButtons && path.isEmpty)
                            // While a swipe slides the chat away, only the part the chat has uncovered (left of it).
                            .mask(alignment: .leading) {
                                Rectangle().frame(width: backDrag.revealsList ? max(0, backDrag.offset - origin.x) : proxy.size.width)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea()
    }

    /// The carousel's keyboard and microphone. The keyboard opens the system's text input (it cannot be opened from
    /// code), and the chat opens once the words are in; the microphone opens the chat and starts dictating.
    @ViewBuilder private func sideButton(_ part: WatchBarPart, bot: WatchBot) -> some View {
        if part == .keyboard || store.dictation == .device {
            TextFieldLink(prompt: Text(part == .keyboard ? "Message" : "Dictate")) {
                WatchCornerIcon(symbol: part == .keyboard ? "keyboard" : "mic.fill")
            } onSubmit: { text in
                launch = .send(text)
                openChat(bot)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(part == .keyboard ? "Write to \(bot.name)" : "Dictate to \(bot.name)")
            .accessibilityIdentifier(part == .keyboard ? "watch.carousel.write" : "watch.carousel.dictate")
        } else {
            Button {
                launch = .dictate
                openChat(bot)
            } label: { WatchCornerIcon(symbol: "mic.fill") }
                .buttonStyle(.plain)
                .accessibilityLabel("Dictate to \(bot.name)")
                .accessibilityIdentifier("watch.carousel.dictate")
        }
    }

    // MARK: opening and closing

    private func openChat(_ bot: WatchBot) {
        guard entry == .list else { return }
        WatchTrace.event("chat.open")
        #if DEBUG
        WatchPerfMonitor.begin("chat.open")
        #endif
        // All Gateways Together: a bot of another gateway makes that gateway the one read, before the chat opens.
        store.focus(bot)
        openCarouselID = bot.id
        restRect = settledRect
        carousel.settle(on: bot.id)
        _ = carousel.open()
        epoch += 1
        openRoute = WatchRoute(bot: bot.conversation, conversation: bot.conversation, title: bot.name)
        barFrames = [:]
        faceMeasured.reset()
        if simpleTransition {
            withAnimation(.easeInOut(duration: 0.25)) { entry = .open }
        } else {
            entry = entry.opening()
        }
    }

    /// Mounted outside the screen; once the bar has said where its face is, everything moves in together.
    private func place() async {
        guard entry == .mounting else { return }
        // Not a polling loop: the chat's landing report wakes this up (at most 0.3 s, as before), then one turn of the
        // run loop lets the layout that measured the face commit before the flight starts.
        await faceMeasured.wait(timeout: .milliseconds(300))
        await Task.yield()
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
        WatchTrace.event("chat.back")
        #if DEBUG
        WatchPerfMonitor.begin("chat.back")
        #endif
        epoch += 1
        let mine = epoch
        launch = nil
        store.willReturnToList()
        // The opened bot moved to the top of the list: put the carousel back on it, unseen, before it returns.
        if let id = openCarouselID ?? openRoute?.bot {
            carousel.settle(on: id)
            carouselPosition.scrollTo(id: id, anchor: .center)
            listPosition.scrollTo(id: id, anchor: .center)
        }
        if simpleTransition {
            withAnimation(.easeInOut(duration: 0.25)) { entry = .list; openRoute = nil }
        } else {
            withAnimation(Self.motion, completionCriteria: .logicallyComplete) {
                entry = entry.closing()
            } completion: {
                if mine == epoch { entry = entry.settled(); openRoute = nil }
            }
        }
    }

    /// A swipe in the chat moved: the chat follows it once it is clearly to the right (`WatchBackSwipe.Drag`).
    private func swipeMoved(_ translation: CGSize) {
        guard entry == .open else { return }
        let starts = backDrag.phase == .idle
        backDrag.moved(width: Double(translation.width), height: Double(translation.height))
        // The carousel behind is uncovered as it will be: settled on this bot (big portrait, its name, the buttons).
        if starts, backDrag.phase == .tracking, let id = openCarouselID ?? openRoute?.bot {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { carousel.settle(on: id) }
        }
    }

    /// The finger lifted: past the threshold the chat slides out to the right and the list is left settled on the bot
    /// (no flight: the portrait is already in its place behind the chat); short of it the chat slides back.
    private func swipeEnded(_ translation: CGSize, _ predicted: CGSize) -> Bool {
        guard entry == .open, backDrag.phase == .tracking else { return false }
        let width = Double(WatchScreen.bounds.width)
        var next = backDrag
        let goes = next.ended(width: Double(translation.width), predictedWidth: Double(predicted.width), screenWidth: width)
        let slide = Animation.spring(duration: 0.28, bounce: 0)
        guard goes else {
            withAnimation(slide, completionCriteria: .logicallyComplete) { backDrag = next } completion: {
                if backDrag.phase == .returning { backDrag.settled() }
            }
            return false
        }
        WatchTrace.event("chat.back")
        #if DEBUG
        WatchPerfMonitor.begin("chat.back.swipe")
        #endif
        epoch += 1
        let mine = epoch
        launch = nil
        store.willReturnToList()
        if let id = openCarouselID ?? openRoute?.bot {
            carousel.settle(on: id)
            carouselPosition.scrollTo(id: id, anchor: .center)
            listPosition.scrollTo(id: id, anchor: .center)
        }
        withAnimation(slide, completionCriteria: .logicallyComplete) { backDrag = next } completion: {
            guard mine == epoch else { return }
            entry = .list
            openRoute = nil
            backDrag.settled()
        }
        return true
    }

    #if DEBUG
    /// A DEBUG screen or a launcher URL: the chat stands there at once, no flight.
    private func present(_ route: WatchRoute) { openRoute = route; entry = .open }
    #endif

    // MARK: the carousel

    private func scrollPhaseChanged(_ phase: ScrollPhase) {
        rowTouch.scrollPhaseChanged(moving: phase != .idle, at: Date())
        #if DEBUG
        if phase != .idle { WatchPerfMonitor.beginIfNone("carousel") }
        #endif
        settleTask?.cancel()
        store.carouselMoving(phase != .idle)
        switch phase {
        case .idle:
            // The snap has stopped: rest on its target at once (normally the portrait has been growing for a while).
            // The scroll view also reports a brief idle between the finger's lift and the deceleration; that one has
            // the row still off the middle, so it waits a moment for the next phase before it counts.
            if let target = pendingFlick {
                pendingFlick = nil
                if entry == .list, path.isEmpty, tracker.order.contains(target) {
                    finishFlick(to: target)
                    return
                }
            }
            guard carousel.phase != .opening else { return }
            let nearest = tracker.centeredID()
            let off = nearest.flatMap { tracker.offset(of: $0) }.map { abs($0) } ?? 0
            if off <= 3 || carousel.phase == .settled {
                withAnimation(restAnimation) { carousel.finishScroll(nearest: nearest) }
            } else {
                settleTask = Task {
                    try? await Task.sleep(for: .milliseconds(120))
                    guard !Task.isCancelled, carousel.phase != .opening else { return }
                    withAnimation(restAnimation) { carousel.finishScroll(nearest: tracker.centeredID()) }
                }
            }
        case .tracking, .interacting:
            pendingFlick = nil
            // A finger (or the crown) is back: small at once, even in the middle of arriving.
            if carousel.phase == .settled { withAnimation(restAnimation) { carousel.scrollingBegan() } }
        case .decelerating, .animating:
            // The portrait that already grows on the snap's target keeps growing; any other moving list is small.
            if carousel.phase == .settled && !carousel.isArriving { withAnimation(restAnimation) { carousel.scrollingBegan() } }
            // From the lift on, the target the scroll view reports is where the snap ends.
            if carousel.phase == .scrolling && !carousel.released { carousel.released(); approachTarget() }
        @unknown default: break
        }
    }

    /// The scroll view says which row the snap will end on (called when the finger lifts or the crown stops).
    private func snapTargetKnown(row: Int) {
        let ids = tracker.order
        guard ids.indices.contains(row) else { return }
        // Only a moving list takes it, and only a new row is a change (an unchanged @State write would re-run the
        // scroll behaviour, which calls back here).
        guard carousel.phase == .scrolling, carousel.target != ids[row] else { return }
        carousel.snapTarget(ids[row])
        approachTarget()
    }

    /// Starts the growth on the target once it is near the middle.
    private func approachTarget() {
        guard let id = carousel.target, let offset = tracker.offset(of: id),
              carousel.canApproach(targetOffset: offset, pitch: Double(pitch)) else { return }
        withAnimation(restAnimation) { _ = carousel.approach(targetOffset: offset, pitch: Double(pitch)) }
    }

    /// The content scrolled (once per frame, from the scroll view): the bot nearest the middle changed, one haptic
    /// click for each bot passed.
    private func scrolled(to offset: Double, pitch: Double) {
        tracker.scrolled = offset
        tracker.pitch = pitch
        rowMoved()
    }

    private func rowMoved() {
        if let id = tracker.centeredID(), carousel.center(on: id) { WKInterfaceDevice.current().play(.click) }
        approachTarget()
    }

    private var ownsCrown: Bool {
        WatchCarousel.ownsCrown(entry: entry, pathIsEmpty: path.isEmpty)
    }

    /// Gets the crown back for the carousel. The chat (or Settings) took it, and asking with `@FocusState` once it has
    /// gone does nothing on watchOS: the carousel's scroll view is made anew instead, and the new one gets the screen's
    /// default focus (`WatchCrownKeeper`). Right away when the carousel had the crown before (back from a chat: the
    /// chat leaves the tree in this same update), and once more a moment later in case something still held it.
    private func takeCrown() {
        carouselFocused = true
        if crownKeeper.held { renewCarousel("now") }
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            renewCarousel("later")
        }
    }

    private func renewCarousel(_ when: String) {
        #if DEBUG
        if WatchFocusLog.keeperOff { return }
        #endif
        guard crownKeeper.renewIfLost(owns: ownsCrown && WatchCrownSheets.shared.open == 0) else { return }
        #if DEBUG
        WatchFocusLog.note("carousel renewed (\(when)) → identity \(crownKeeper.identity)")
        #endif
    }

    // MARK: header

    /// The gateway's name (with its arrow when there are several), the one leading item, left aligned. With no trailing
    /// item the system keeps its clock at the top right (its default place). Settings is the carousel's last element and
    /// the list's last tile, not a button up here.
    private var headerContent: some View {
        WatchGatewayButton(store: store, style: .header, onDismiss: { takeCrown() }, presented: $gatewaysShown)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { headerMaxY = $0 }
    }

    @ToolbarContentBuilder private var listToolbar: some ToolbarContent {
        if entry == .list { ToolbarItem(placement: .topBarLeading) { headerContent } }
    }

    private static let settingsItem = WatchBot(id: WatchCarousel.settingsID, name: "Settings", unread: 0, activity: 0)

    /// A native scroll takes the first touch during deceleration to stop, without delivering a tap.
    /// Intercept only a new touch on the moving viewport, never the pan that started it.
    private func stoppingTouch(_ bots: [WatchBot]) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($catchingTouch) { _, catching, _ in catching = true }
            .onChanged { value in
                #if DEBUG
                if !rowTouch.touching { WatchPerfMonitor.scroll("carousel.down offset=\(tracker.scrolled) pitch=\(pitch)") }
                #endif
                if pendingFlick != nil { pendingFlick = nil }
                // The old snap can continue under a stationary finger. Keep the centre at touch-down.
                let distance = hypot(value.translation.width, value.translation.height)
                rowTouch.began(at: value.time, distance: distance, row: tracker.centeredID())
            }
            .onEnded { value in
                let distance = hypot(value.translation.width, value.translation.height)
                let tap = rowTouch.endedAsStoppingTap(distance: distance)
                #if DEBUG
                WatchPerfMonitor.scroll("carousel.lift distance=\(distance) dy=\(value.translation.height) predicted=\(value.predictedEndTranslation.height) tap=\(tap)")
                #endif
                guard entry == .list, path.isEmpty, let id = rowTouch.row else { return }
                if tap {
                    guard rowTouch.acceptsTap(at: value.time) else { return }
                    settleTask?.cancel()
                    if id == WatchCarousel.settingsID { path.append(.settings) }
                    else if let bot = bots.first(where: { $0.id == id }) { openChat(bot) }
                } else if let target = rowTouch.flickTarget(in: tracker.order, pitch: pitch, translation: value.translation,
                                                           predicted: value.predictedEndTranslation) {
                    // watchOS can discard scrollTo while the original snap is still decelerating.
                    if rowTouch.moving { pendingFlick = target }
                    else { finishFlick(to: target) }
                }
            }
    }

    private func finishFlick(to target: String) {
        settleTask?.cancel()
        carousel.settle(on: target)
        withAnimation(restAnimation) { carouselPosition.scrollTo(id: target, anchor: .center) }
    }

    /// A tap on a carousel row (`WatchCarousel.rowTap`): the row in the middle opens at once, also in the last moments of
    /// the snap; any other row scrolls to the middle.
    private func rowTapped(_ id: String, isCentered: Bool, open: () -> Void) {
        guard entry == .list, path.isEmpty, rowTouch.acceptsTap(at: Date()) else { return }
        switch carousel.rowTap(isCentered: isCentered, offset: tracker.offset(of: id), pitch: Double(pitch)) {
        case .open:
            settleTask?.cancel()
            // Still coming to rest: rest on this row now (opening a chat does the same).
            if carousel.phase == .scrolling { carousel.settle(on: id) }
            open()
        case .scrollTo: withAnimation { carouselPosition.scrollTo(id: id, anchor: .center) }
        case .ignore: break
        }
    }

    private func carouselList(_ bots: [WatchBot]) -> some View {
        let ids = bots.map(\.id)
        let pitch = self.pitch
        // The bot the carousel rests on (a pause of more than 0.6 s there is the cue to fetch its chat ahead).
        let resting: String? = entry == .list && carousel.phase == .settled ? carousel.centered : nil
        return GeometryReader { proxy in
            let mid = proxy.size.height / 2
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(bots) { bot in
                        WatchCarouselRow(
                            bot: bot, size: portraitSize, pitch: pitch, viewportMid: mid,
                            resting: carousel.phase == .settled,
                            isCentered: carousel.centered == bot.id,
                            reduceMotion: reduceMotion,
                            settledDiameter: settledPortrait.diameter,
                            settledOffset: settledPortrait.centerY - mid,
                            nameHeight: nameHeight,
                            portraitHidden: entry.showsChat && !backDrag.revealsList && (openCarouselID ?? openRoute?.bot) == bot.id
                        )
                        .id(bot.id)
                        .onTapGesture {
                            rowTapped(bot.id, isCentered: carousel.centered == bot.id) { openChat(bot) }
                        }
                        .accessibilityAction { if entry == .list { openChat(bot) } }
                        .accessibilityIdentifier("watch.bot.\(bot.id)")
                    }
                    // The last element, after the last bot (once, whatever the gateway mode): Settings.
                    WatchCarouselRow(
                        bot: Self.settingsItem, size: portraitSize, pitch: pitch, viewportMid: mid,
                        resting: carousel.phase == .settled,
                        isCentered: carousel.centeredIsSettings,
                        reduceMotion: reduceMotion,
                        settledDiameter: settledSettings.diameter,
                        settledOffset: settledSettings.centerY - mid,
                        nameHeight: nameHeight,
                        portraitHidden: false
                    )
                    .id(WatchCarousel.settingsID)
                    .onTapGesture {
                        rowTapped(WatchCarousel.settingsID, isCentered: carousel.centeredIsSettings) { path.append(.settings) }
                    }
                    .accessibilityAction { if entry == .list { path.append(.settings) } }
                    .accessibilityIdentifier("watch.carousel.settings")
                }
                .scrollTargetLayout()
            }
            .scrollPosition($carouselPosition)
            .id(crownKeeper.identity)
            .focused($carouselFocused)
            // The big portrait reaches under the clock's row: no fade where the list meets it.
            .scrollEdgeEffectHidden(true, for: .top)
            .onChange(of: ownsCrown) { _, owns in if owns { takeCrown() } }
            .scrollTargetBehavior(WatchCarouselSnap(pitch: pitch, rows: bots.count + 1) { row in
                snapTargetKnown(row: row)
            })
            .contentMargins(.vertical, max(0, (proxy.size.height - pitch) / 2), for: .scrollContent)
            .onScrollPhaseChange { _, phase in
                #if DEBUG
                WatchPerfMonitor.scroll("carousel.\(phase) offset=\(tracker.scrolled) pitch=\(pitch)")
                #endif
                scrollPhaseChanged(phase)
            }
            // The one place the carousel looks at its rows: how far the content has scrolled (0: the first row is in
            // the middle). The rows are `pitch` apart, so the row in the middle and each row's distance from it follow.
            .onScrollGeometryChange(for: Double.self) { Double($0.contentOffset.y + $0.contentInsets.top) } action: { _, offset in
                scrolled(to: offset, pitch: Double(pitch))
            }
            .onChange(of: ids, initial: true) { _, ids in
                tracker.setOrder(ids + [WatchCarousel.settingsID])
                tracker.pitch = Double(pitch)
                rowMoved()
            }
            .task(id: resting) {
                // The carousel has stood on this bot for 0.6 s: its chat is likely next.
                guard let id = resting, let bot = bots.first(where: { $0.id == id }) else { return }
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
                store.prefetch(bot)
            }
            #if DEBUG
            .onChange(of: carousel.phase) { _, phase in WatchPerfMonitor.mark("carousel.phase \(phase.rawValue)") }
            #endif
            .onAppear {
                WatchTrace.event("carousel.appear")
                #if DEBUG
                WatchPerfMonitor.firstFrame("launch")
                #endif
                if carouselOrder.isEmpty { carouselOrder = ids }
                takeCrown()
                if carousel.centered == nil { carousel.settle(on: bots.first?.id ?? WatchCarousel.settingsID) }
                #if DEBUG
                // -WatchCarouselAt settings: the carousel rests on its last element.
                if ProcessInfo.processInfo.arguments.contains("-WatchCarouselAt"), ProcessInfo.processInfo.arguments.contains("settings") {
                    Task {
                        try? await Task.sleep(for: .milliseconds(400))
                        carouselPosition.scrollTo(id: WatchCarousel.settingsID, anchor: .center)
                        try? await Task.sleep(for: .milliseconds(600))
                        carousel.settle(on: WatchCarousel.settingsID)
                    }
                }
                #endif
            }
            .onChange(of: ids) { old, ids in
                // The first bots came in while the carousel rested on Settings alone.
                if old.isEmpty, carousel.centeredIsSettings, let first = ids.first {
                    carousel.settle(on: first); carouselPosition.scrollTo(id: first, anchor: .center); return
                }
                // The mode was switched or another gateway's bots came in: a centred bot that is gone gives way to the first.
                guard entry == .list, let centered = carousel.centered else { return }
                // Re-ordered while standing: the bot in the middle stays in the middle.
                if ids.contains(centered) || carousel.centeredIsSettings { carouselPosition.scrollTo(id: centered, anchor: .center); return }
                carouselOrder = ids
                carousel.settle(on: ids.first)
                if let first = ids.first { carouselPosition.scrollTo(id: first, anchor: .center) }
            }
            .coordinateSpace(name: "carousel")
            .overlay {
                // Idle: the scroll view owns the entire surface. Keep a touch that began during
                // motion until lift (or cancellation), even if the snap reaches idle underneath it.
                Color.clear
                    .frame(height: max(pitch, settledPortrait.diameter + nameHeight))
                    .contentShape(Rectangle())
                    .gesture(stoppingTouch(bots))
                    .allowsHitTesting(rowTouch.moving || catchingTouch)
                    .onChange(of: catchingTouch) { _, active in
                        if !active && rowTouch.touching { rowTouch.cancel() }
                    }
                    .accessibilityHidden(true)
            }
        }
        .ignoresSafeArea()
        .opacity(entry.isPlaced && !backDrag.revealsList ? 0 : 1)
        .allowsHitTesting(entry == .list)
        .accessibilityHidden(entry != .list)
    }

    private func botsList(_ bots: [WatchBot]) -> some View {
        // Bots with something unread: their chats are fetched ahead while the bots are on screen.
        let unread = entry == .list ? bots.filter { $0.unread > 0 } : []
        return NavigationStack(path: $path) {
            ZStack {
                if store.local.botsView == .list {
                    WatchBotsListView(
                        bots: bots, groupBy: store.groupBy, hiddenID: entry.showsChat && !backDrag.revealsList ? (openCarouselID ?? openRoute?.bot) : nil,
                        focus: $carouselFocused, identity: crownKeeper.identity, position: $listPosition,
                        open: { bot in if entry == .list { openChat(bot) } },
                        settings: { if entry == .list { path.append(.settings) } },
                        moving: { store.carouselMoving($0) }
                    )
                    .opacity(entry.isPlaced && !backDrag.revealsList ? 0 : 1)
                    .allowsHitTesting(entry == .list)
                    .accessibilityHidden(entry != .list)
                    .onChange(of: ownsCrown) { _, owns in if owns { takeCrown() } }
                    .onAppear { takeCrown() }
                } else {
                    carouselList(bots)
                }
                if let route = openRoute, entry.showsChat {
                    WatchChatView(store: store, route: route, open: { path.append($0) }, stage: WatchChatStage(
                        placed: entry.isPlaced,
                        covered: !path.isEmpty,
                        holdsFace: entry.isFlying,
                        // Not while a swipe moves the chat sideways: the frames would carry its offset.
                        landing: { if !backDrag.revealsList { barFrames[$0] = $1; if $0 == .face { lastFace = $1; faceMeasured.set() } } },
                        back: closeChat,
                        swipeMoved: swipeMoved,
                        swipeOffset: backDrag.offset,
                        swipeEnded: swipeEnded,
                        launch: entry == .open ? launch : nil,
                        consumeLaunch: { launch = nil }
                    ))
                    // A swipe to the right: the chat, on black, follows the finger off to the right over the list.
                    .background { if backDrag.revealsList { Color.black.ignoresSafeArea() } }
                    .offset(x: backDrag.offset)
                    .transition(.opacity)
                }
            }
            .task(id: entry) { await place() }
            .task(id: unread.map(\.id)) { for bot in unread { store.prefetch(bot) } }
            // The carousel's or the list's focus (one of them is shown): the keeper follows it.
            .onChange(of: carouselFocused) { _, focused in
                crownKeeper.focusChanged(focused)
                #if DEBUG
                WatchFocusLog.set("carousel", focused)
                #endif
            }
            #if DEBUG
            .task {
                // -WatchBackDemo: open the centred bot's chat, go Back, and say who holds the crown a second later.
                guard ProcessInfo.processInfo.arguments.contains("-WatchBackDemo") else { return }
                try? await Task.sleep(for: .seconds(2))
                WatchFocusLog.note("demo: open \(centeredBot(in: store.bots)?.id ?? "-")")
                if let bot = centeredBot(in: store.bots) { openChat(bot) }
                try? await Task.sleep(for: .seconds(2))
                WatchFocusLog.note("demo: back")
                closeChat()
                try? await Task.sleep(for: .seconds(1))
                WatchFocusLog.note("demo: 1 s after back, carouselFocused=\(carouselFocused) entry=\(entry.rawValue)")
            }
            #endif
            .toolbar { listToolbar }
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
                case .question: present(.init(bot: "scout", conversation: "scout", title: "Scout"))
                case .liveQuestion, .liveQuestionSheet: present(.init(bot: "scout", conversation: "scout", title: "Scout"))
                case .liveApproval, .liveApprovalSheet: present(.init(bot: "nova", conversation: "nova", title: "Nova"))
                case .thread:
                    present(.init(bot: "atlas", conversation: "atlas", title: "Atlas"))
                    path = [.init(bot: "atlas", conversation: "weekend-thread", title: "Atlas", isThread: true)]
                case .working, .streaming:
                    present(.init(bot: "scout", conversation: "scout", title: "Scout"))
                    store.startReply(to: "A short plan", in: "scout")
                case .chat, .details, .history, .historyCap, .historyLoading, .historyStart, .historyError, .botMenu, .thinkingGauge, .rich, .richScrolled, .richTable, .richWide, .richCards,
                     .richUnsupported: present(.init(bot: "atlas", conversation: "atlas", title: "Atlas"))
                case .settings: path = [.settings]
                case .bots, .empty, .emptySSH, .unreachable, .unreachableTailscale, .gateways, .gatewaySwitched, .allGateways, .heavy: break
                }
            }
            #endif
        }
    }
}
