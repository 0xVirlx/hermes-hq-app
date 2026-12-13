import SwiftUI
import WatchKit

@main struct HermesWatchApp: App {
    @State private var store = WatchStore.launch()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if let gallery = WatchComplicationGallery.request(ProcessInfo.processInfo.arguments) { gallery } else { root }
            #else
            root
            #endif
        }
    }

    private var root: some View {
        Group {
            WatchRootView(store: store)
                .modifier(WatchDebugTextSize())
                // The app's dark appearance accent (ThemeTrait), without importing UIKit.
                .tint(Color(red: 107 / 255, green: 176 / 255, blue: 1))
        }
        // Back on the wrist: a question or approval may have come in meanwhile.
        .onChange(of: scenePhase) { old, new in
            if new == .active && old != .active { store.resumed() }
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

private extension View {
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

/// The bot's image; the initial is only a fallback while there is no image.
struct WatchAvatarView: View {
    let bot: WatchBot?
    let name: String
    var size: CGFloat

    var body: some View {
        Group {
            switch bot?.avatar {
            case .asset(let asset):
                Image(asset).resizable().scaledToFill()
            case .remote(let url):
                WatchRemoteAvatar(url: url) { initial }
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

/// One row of the bots carousel: the portrait (with the unread badge) and, under it, the name of the bot at rest.
/// While the list moves the portraits are small and the neighbours show; at rest the centred portrait grows to
/// `settledDiameter` (no other bot is left on screen) and sits at `settledOffset` from the row's middle.
private struct WatchCarouselRow: View {
    let bot: WatchBot
    let size: CGFloat
    let pitch: CGFloat
    /// Where the viewport's middle is, in the carousel's coordinate space.
    let viewportMid: CGFloat
    let resting: Bool
    let isCentered: Bool
    let reduceMotion: Bool
    /// The resting portrait's diameter, how far it sits from the row's middle, and the room for the name under it.
    let settledDiameter: CGFloat
    let settledOffset: CGFloat
    let nameHeight: CGFloat
    /// The portrait is flying (or has flown) into the chat: this one stays invisible so it is not drawn twice.
    let portraitHidden: Bool
    let onMidY: (CGFloat) -> Void
    let onPortraitFrame: (CGRect) -> Void

    private var big: Bool { resting && isCentered }
    private var diameter: CGFloat { big ? settledDiameter : size }

    var body: some View {
        // The row itself keeps its pitch and its place (what the scroll view and the centre detection look at); the
        // portrait and the name move inside it.
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: pitch)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("carousel")).midY } action: { onMidY($0) }
            .overlay { portrait.offset(y: big ? settledOffset : -(4 + nameHeight) / 2) }
            // Farther from the middle: smaller and dimmer. While the list moves every portrait is a little smaller;
            // at rest the neighbours are gone and the middle one is big. Reduce Motion keeps the sizes and fades.
            .visualEffect { content, proxy in
                let distance = proxy.frame(in: .named("carousel")).midY - viewportMid
                let away = WatchCarousel.falloff(distance: distance, pitch: pitch)
                let scale = reduceMotion ? 1 : (1 - 0.5 * away) * (resting ? 1 : 0.86)
                let opacity = resting && !isCentered ? 0 : 1 - 0.55 * away
                return content.scaleEffect(scale).opacity(opacity)
            }
            // The grown portrait is taller than the row: its whole area opens the chat; invisible neighbours do not.
            .contentShape(Rectangle().inset(by: -max(0, (settledDiameter + nameHeight - pitch) / 2)))
            .allowsHitTesting(!(resting && !isCentered))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(bot.spokenLabel)
            .accessibilityAddTraits(.isButton)
    }

    private var portrait: some View {
        ZStack {
            Group {
                if bot.id == WatchCarousel.settingsID {
                    WatchSettingsIcon(size: diameter)
                } else {
                    WatchAvatarView(bot: bot, name: bot.name, size: diameter)
                }
            }
                .opacity(portraitHidden ? 0 : 1)
                // Gone at once: the flying copy takes over from the first frame, a fading original would show twice.
                .transaction(value: portraitHidden) { $0.animation = nil }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onPortraitFrame($0) }
                .overlay {
                    // On the rim at the lower right (the gear and the gateway sit at the top right).
                    if bot.unread > 0 {
                        Text("\(bot.unread)").font(.caption2.bold())
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .glassEffect(.regular.tint(.blue), in: .capsule)
                            .offset(x: diameter * 0.354, y: diameter * 0.354)
                            .accessibilityLabel("\(bot.unread) unread")
                    }
                }
            VStack(spacing: 0) {
                HStack(spacing: 3) {
                    Text(bot.name).font(.footnote.weight(.semibold)).lineLimit(1)
                    if bot.showsPin { WatchPinMark() }
                }
                // All Gateways Together: where the bot lives, small under its name.
                if let gateway = bot.gatewayName {
                    Text(gateway).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                        .accessibilityIdentifier("watch.bot.gateway")
                }
            }
            .frame(height: nameHeight, alignment: .top)
            .offset(y: diameter / 2 + 4 + nameHeight / 2)
            .accessibilityHidden(true)
        }
    }
}

/// What the chat should do once it has come in: the bots list's keyboard and microphone start something.
private enum WatchChatLaunch: Equatable {
    case dictate
    case send(String)
}

/// Which of the bar's three places.
private enum WatchBarPart: Hashable { case keyboard, face, microphone }

private struct WatchRootView: View {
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
    /// The carousel keeps the order it first showed (opening a bot moves it to the top of `store.bots`, which would
    /// shift the rows under the flying portrait); bots that appear later are added at the end.
    @State private var carouselOrder: [String] = []
    @State private var epoch = 0
    @State private var settleTask: Task<Void, Never>?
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
    private var carouselBots: [WatchBot] {
        // The store keeps the order still while the carousel moves or a chat is open (`WatchStore.bots`).
        store.bots
    }
    private var centeredBot: WatchBot? { carousel.centered.flatMap { id in carouselBots.first { $0.id == id } } }

    var body: some View {
        Group {
            if let notice = store.appState.notice {
                WatchNoticeView(notice: notice, retryPhase: store.retryPhase, store: store) { store.tryAgain() }
            } else {
                botsList
                    .overlay { flyingLayer }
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
    @ViewBuilder private var flyingLayer: some View {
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
                   let bot = centeredBot ?? openRoute.flatMap({ store.bot($0.bot) }) ?? carouselBots.first {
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
        if simpleTransition {
            withAnimation(.easeInOut(duration: 0.25)) { entry = .open }
        } else {
            entry = entry.opening()
        }
    }

    /// Mounted outside the screen; once the bar has said where its face is, everything moves in together.
    private func place() async {
        guard entry == .mounting else { return }
        for _ in 0..<20 where barFrames[.face] == nil { try? await Task.sleep(for: .milliseconds(15)) }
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
            guard carousel.phase != .opening else { return }
            let nearest = tracker.centeredID()
            let off = nearest.flatMap { tracker.midYs[$0] }.map { abs($0 - tracker.viewportMid) } ?? 0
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
        let ids = carouselBots.map(\.id) + [WatchCarousel.settingsID]
        guard ids.indices.contains(row) else { return }
        // Only a moving list takes it, and only a new row is a change (an unchanged @State write would re-run the
        // scroll behaviour, which calls back here).
        guard carousel.phase == .scrolling, carousel.target != ids[row] else { return }
        carousel.snapTarget(ids[row])
        approachTarget()
    }

    /// Starts the growth on the target once it is near the middle.
    private func approachTarget() {
        guard let id = carousel.target, let midY = tracker.midYs[id],
              carousel.canApproach(targetOffset: Double(midY - tracker.viewportMid), pitch: Double(pitch)) else { return }
        withAnimation(restAnimation) { _ = carousel.approach(targetOffset: Double(midY - tracker.viewportMid), pitch: Double(pitch)) }
    }

    /// A row moved: the bot nearest the middle changed, one haptic click for each bot passed.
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
        WatchGatewayButton(store: store, style: .header) { takeCrown() }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { headerMaxY = $0 }
    }

    @ToolbarContentBuilder private var listToolbar: some ToolbarContent {
        if entry == .list { ToolbarItem(placement: .topBarLeading) { headerContent } }
    }

    private static let settingsItem = WatchBot(id: WatchCarousel.settingsID, name: "Settings", unread: 0, activity: 0)

    private var carouselList: some View {
        GeometryReader { proxy in
            let mid = proxy.size.height / 2
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(carouselBots) { bot in
                        WatchCarouselRow(
                            bot: bot, size: portraitSize, pitch: pitch, viewportMid: mid,
                            resting: carousel.phase == .settled,
                            isCentered: carousel.centered == bot.id,
                            reduceMotion: reduceMotion,
                            settledDiameter: settledPortrait.diameter,
                            settledOffset: settledPortrait.centerY - mid,
                            nameHeight: nameHeight,
                            portraitHidden: entry.showsChat && !backDrag.revealsList && (openCarouselID ?? openRoute?.bot) == bot.id,
                            onMidY: { tracker.midYs[bot.id] = $0; tracker.viewportMid = mid; tracker.order = carouselBots.map(\.id) + [WatchCarousel.settingsID]; rowMoved() },
                            onPortraitFrame: { frame in
                                tracker.frames[bot.id] = frame
                            }
                        )
                        .id(bot.id)
                        .onTapGesture {
                            guard entry == .list else { return }
                            if carousel.centered == bot.id && carousel.phase == .settled {
                                openChat(bot)
                            } else {
                                withAnimation { carouselPosition.scrollTo(id: bot.id, anchor: .center) }
                            }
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
                        portraitHidden: false,
                        onMidY: { tracker.midYs[WatchCarousel.settingsID] = $0; tracker.viewportMid = mid; tracker.order = carouselBots.map(\.id) + [WatchCarousel.settingsID]; rowMoved() },
                        onPortraitFrame: { _ in }
                    )
                    .id(WatchCarousel.settingsID)
                    .onTapGesture {
                        guard entry == .list else { return }
                        if carousel.centeredIsSettings && carousel.phase == .settled {
                            path.append(.settings)
                        } else {
                            withAnimation { carouselPosition.scrollTo(id: WatchCarousel.settingsID, anchor: .center) }
                        }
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
            .scrollTargetBehavior(WatchCarouselSnap(pitch: pitch, rows: carouselBots.count + 1) { row in
                snapTargetKnown(row: row)
            })
            .contentMargins(.vertical, max(0, (proxy.size.height - pitch) / 2), for: .scrollContent)
            .onScrollPhaseChange { _, phase in scrollPhaseChanged(phase) }
            #if DEBUG
            .onChange(of: carousel.phase) { _, phase in WatchPerfMonitor.mark("carousel.phase \(phase.rawValue)") }
            #endif
            .onAppear {
                WatchTrace.event("carousel.appear")
                #if DEBUG
                WatchPerfMonitor.firstFrame("launch")
                #endif
                if carouselOrder.isEmpty { carouselOrder = store.bots.map(\.id) }
                takeCrown()
                if carousel.centered == nil { carousel.settle(on: carouselBots.first?.id ?? WatchCarousel.settingsID) }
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
            .onChange(of: store.bots.map(\.id)) { old, ids in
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
        }
        .ignoresSafeArea()
        .opacity(entry.isPlaced && !backDrag.revealsList ? 0 : 1)
        .allowsHitTesting(entry == .list)
        .accessibilityHidden(entry != .list)
    }

    private var botsList: some View {
        NavigationStack(path: $path) {
            ZStack {
                if store.local.botsView == .list {
                    WatchBotsListView(
                        bots: carouselBots, groupBy: store.groupBy, hiddenID: entry.showsChat && !backDrag.revealsList ? (openCarouselID ?? openRoute?.bot) : nil,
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
                    carouselList
                }
                if let route = openRoute, entry.showsChat {
                    WatchChatView(store: store, route: route, open: { path.append($0) }, stage: WatchChatStage(
                        placed: entry.isPlaced,
                        covered: !path.isEmpty,
                        holdsFace: entry.isFlying,
                        // Not while a swipe moves the chat sideways: the frames would carry its offset.
                        landing: { if !backDrag.revealsList { barFrames[$0] = $1; if $0 == .face { lastFace = $1 } } },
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
                WatchFocusLog.note("demo: open \(centeredBot?.id ?? "-")")
                if let bot = centeredBot { openChat(bot) }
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

/// Where each carousel row is: changes every frame while scrolling, so not observed.
/// `.viewAligned` that also tells the carousel which row it snaps to, as soon as the finger lifts, so the portrait can
/// grow together with the arrival instead of after the deceleration has ended. After the system's own alignment the
/// target rect starts at `row * pitch` (the content margins lie outside it).
private struct WatchCarouselSnap: ScrollTargetBehavior {
    let pitch: CGFloat
    let rows: Int
    let known: @MainActor (Int) -> Void

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        ViewAlignedScrollTargetBehavior().updateTarget(&target, context: context)
        // The system also probes rows at rest (velocity 0) while it lays out; only a real lift counts.
        guard pitch > 0, rows > 0, context.velocity.dy != 0 else { return }
        let row = min(max(0, Int((target.rect.origin.y / pitch).rounded())), rows - 1)
        let known = known
        DispatchQueue.main.async { MainActor.assumeIsolated { known(row) } }
    }
}

private final class CarouselTracker {
    var midYs: [String: CGFloat] = [:]
    var frames: [String: CGRect] = [:]
    var order: [String] = []
    var viewportMid: CGFloat = 0

    func centeredID() -> String? {
        WatchCarousel.centeredID(order.compactMap { id in midYs[id].map { (id: id, midY: Double($0)) } }, viewportMid: Double(viewportMid))
    }
}

/// Full screen in place of the bots list when there is no gateway the watch can use, or it didn't answer. Not a
/// sheet and no title. Its one button (Try Again) sits in the bottom toolbar, in the space the rounded corners leave.
/// If symbol, title and sentence don't fit above it (a long sentence on the smallest watch), the symbol goes first;
/// only a large text size falls back to a scrolling column.
private struct OptionalGatewaySwitcher: ViewModifier {
    let store: WatchStore?
    @ViewBuilder func body(content: Content) -> some View {
        if let store { content.watchGatewaySwitcher(store, namesAlways: false) } else { content }
    }
}

private struct WatchNoticeView: View {
    let notice: WatchNotice
    var retryPhase: WatchRetryPhase = .idle
    /// With more than one gateway, a notice still names its gateway and lets the person pick another.
    var store: WatchStore? = nil
    var act: () -> Void = {}

    var body: some View {
        NavigationStack {
            ViewThatFits(in: .vertical) {
                content(showsSymbol: true)
                content(showsSymbol: false)
                ScrollView { content(showsSymbol: true) }
            }
            .modifier(OptionalGatewaySwitcher(store: store))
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
    /// The visible part reaches the top of the transcript (so an older page is due when the status turns `.more`).
    @State private var nearTop = false
    /// While an older page is on its way, what is on screen stays put (not observed: it changes every frame).
    @State private var olderPage = OlderPageHold()
    /// The controls (bottom bar, Back) slide out while the person reads toward older messages (see `WatchChromeVisibility`).
    @State private var chrome = WatchChromeVisibility()
    @State private var chromeTask: Task<Void, Never>?
    /// Scroll direction bookkeeping: changes every frame, so not observed.
    @State private var tracker = ScrollTracker()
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
                guard stage.back != nil, presentation == .none, !reduceMotion else { return }
                stage.swipeMoved?(drag.translation)
            }
            .onEnded { drag in
                guard stage.back != nil, presentation == .none else { return }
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
    }

    /// The transcript: its scroll view and what reads its scrolling (the controls, older pages, the end).
    private var transcript: some View {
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
                                WatchWaveform(levels: dictation.levels, reduceMotion: reduceMotion)
                                .frame(height: 32)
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
            WatchScrollSpot(height: geometry.contentSize.height, offset: geometry.visibleRect.minY + geometry.contentInsets.top)
        } action: { (old: WatchScrollSpot, new: WatchScrollSpot) in
            holdOlderPage(old, new)
        }
        // The first page arrived (a live chat opens empty): start at its end.
        .onChange(of: store.history(in: route.conversation) == .loading) { (_: Bool, loading: Bool) in
            if !loading { position.scrollTo(edge: .bottom) }
        }
        // The status turned `.more` with the top already on screen (the first page came in): ask by itself.
        .onChange(of: store.history(in: route.conversation)) { _, status in
            if status == .more, nearTop, settled { loadOlderNow() }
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
        // Asked for by the bots list's keyboard (the words) or microphone: once the chat has settled.
        .task(id: stage.launch) {
            guard let launch = stage.launch else { return }
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            stage.consumeLaunch()
            switch launch {
            case .send(let text): store.send(text, in: route.conversation); scrollRequest += 1
            case .dictate: startDictation()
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
        .onChange(of: store.pendingQuestion(in: route.conversation) == nil) { scrollRequest += 1 }
        .onChange(of: store.messages(in: route.conversation).last?.text) {
            // Follow a reply while it is being written.
            if store.working.contains(route.conversation) { scrollRequest += 1 }
        }
        .onChange(of: dictation.phase) { _, phase in
            if phase.hasBubble { scrollRequest += 1 }
        }
        .onDisappear {
            dictation.cancel(); store.close(route.conversation)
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
        #endif
        .onAppear {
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
        self.nearTop = nearTop
        guard nearTop, settled, store.history(in: route.conversation) == .more else { return }
        loadOlderNow()
    }

    /// The next older page (by reaching the top, or the Load earlier / Try Again button): what is on screen stays put.
    private func loadOlderNow() {
        olderPage.waiting = true
        olderPage.firstID = store.messages(in: route.conversation).first?.id
        store.loadOlder(in: route.conversation)
    }

    /// Back to the bots list: the Back button and a swipe to the right (same flight, same click).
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
        guard olderPage.waiting else { return }
        // Only an older page arriving is held; the spinner or the error replacing one another at the top are meant to be seen.
        if new.height != old.height, store.messages(in: route.conversation).first?.id != olderPage.firstID {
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
        VStack(alignment: .leading, spacing: 5) {
            // No author line: the bubble's side and tint say who wrote it; VoiceOver hears the name.
            // Markdown, tables, code and cards as the watch draws them (WatchRichView); what it can't is "Open on iPhone".
            WatchRichView(message: message, speaker: message.isUser ? "You" : route.title,
                          chat: store.openTarget(bot: route.bot, conversation: route.conversation, isThread: route.isThread))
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
                scrollRequest += 1
            }
            .buttonStyle(.plain).disabled(inputDisabled)
            .barPart(.keyboard, stage).offset(side(-1)).opacity(cornerFade).allowsHitTesting(!barsOut)
            .accessibilityLabel("Write").accessibilityIdentifier("watch.write")
        } else {
            Button { dictation.cancel() } label: { corner("xmark") }
                .buttonStyle(.plain)
                .barPart(.keyboard, stage).offset(side(-1)).opacity(cornerFade).allowsHitTesting(!barsOut)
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
                    .barPart(.face, stage, lift: barLift)
                    .opacity(stage.holdsFace ? 0 : 1)
                    .transaction(value: stage.holdsFace) { $0.animation = nil }
            }
            .frame(width: face, height: face)
            .contentShape(Circle().inset(by: -6))
        }
            .buttonStyle(.plain)
            .opacity(barFade)
            .offset(y: barLift)
            .allowsHitTesting(!barsOut)
            .accessibilityLabel("\(route.title) menu").accessibilityIdentifier("watch.chat.avatar")
        if dictation.phase.showsComposer && store.dictation == .device {
            // Apple Watch dictation: the system's text input, which offers the microphone.
            TextFieldLink(prompt: Text("Dictate")) {
                corner("mic.fill")
            } onSubmit: { text in
                store.send(text, in: route.conversation)
                scrollRequest += 1
            }
            .buttonStyle(.plain).disabled(inputDisabled)
            .barPart(.microphone, stage).offset(side(1)).opacity(cornerFade).allowsHitTesting(!barsOut)
            .accessibilityLabel("Dictate message").accessibilityIdentifier("watch.dictate")
        } else if dictation.phase.showsComposer {
            // Hermes dictation: the watch records, Hermes transcribes, the words go as a message.
            Button { startDictation() } label: { corner("mic.fill") }
                .buttonStyle(.plain).disabled(inputDisabled)
                .barPart(.microphone, stage).offset(side(1)).opacity(cornerFade).allowsHitTesting(!barsOut)
                .accessibilityLabel("Dictate message").accessibilityIdentifier("watch.dictate")
        } else {
            Button { dictation.finish() } label: { corner("arrow.up", prominent: true) }
                .buttonStyle(.plain)
                .barPart(.microphone, stage).offset(side(1)).opacity(cornerFade).allowsHitTesting(!barsOut)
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

    /// Where a corner button waits while the chat is not placed: outside the screen on its own side (-1 left, 1 right).
    private func side(_ direction: CGFloat) -> CGSize {
        CGSize(width: stage.placed ? 0 : direction * 150, height: barLift)
    }
    private var barsOut: Bool { !chrome.barsVisible }
    /// How far the bar slides down while out (none with Reduce Motion: it fades).
    private var barLift: CGFloat { barsOut && !reduceMotion ? 90 : 0 }
    /// Back goes out and returns with the bar (one flag in `WatchChromeVisibility`).
    private var backOut: Bool { !chrome.backVisible }
    /// With Reduce Motion the controls fade instead of sliding.
    private var barFade: Double { barsOut && reduceMotion ? 0 : 1 }
    /// The keyboard and microphone are the flying layer's while the portrait flies (they are the same buttons).
    private var cornerFade: Double { stage.holdsFace ? 0 : barFade }

    private func startDictation() {
        dictation.start(engine: store.dictationEngine(for: route.conversation, autoSend: store.local.autoSend),
                        autoSend: store.local.autoSend) { text in
            store.send(text, in: route.conversation)
            scrollRequest += 1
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
    /// Where the transcript is scrolled to (`ScrollPosition.scrollTo(y:)`): a new transcript starts there.
    var offset: CGFloat?
}

/// Set while an older page is on its way. A plain class: changing it must not redraw the chat.
private final class OlderPageHold {
    var waiting = false
    /// The oldest message when the read began: while it is still the first, only the top row changed (spinner, error).
    var firstID: String?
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
                // The bots screen follows as soon as Settings is left.
                Picker(WatchBotsView.settingTitle, selection: Binding(get: { store.local.botsView }, set: store.setBotsView)) {
                    ForEach(WatchBotsView.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.navigationLink)
                .accessibilityIdentifier("watch.settings.botsView")
                // Only the list has groups; the carousel doesn't (the iPhone's choice is the default until one is made here).
                if store.local.botsView == .list {
                    Picker(WatchGroupBy.settingTitle, selection: Binding(get: { store.groupBy }, set: store.setGroupBy)) {
                        ForEach(WatchGroupBy.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                    .accessibilityIdentifier("watch.settings.groupBy")
                }
            }
            // Compact: the four switches are one tight block, no explanatory footers (the hints are for VoiceOver).
            Section {
                Toggle("Inline Approvals", isOn: Binding(get: { store.local.approvals }, set: store.setInlineApprovals))
                    .accessibilityHint("Off: a card that opens the request full screen.")
                    .accessibilityIdentifier("watch.settings.inlineApprovals")
                Toggle("Inline Questions", isOn: Binding(get: { store.local.questions }, set: store.setInlineQuestions))
                    .accessibilityHint("Off: a card that opens the question full screen.")
                    .accessibilityIdentifier("watch.settings.inlineQuestions")
                Toggle("Auto-Send After Silence", isOn: Binding(get: { store.local.autoSend }, set: store.setAutoSend))
                    .accessibilityHint("Off: a dictation is sent only with Send; X throws it away.")
                    .accessibilityIdentifier("watch.settings.autoSend")
                // Only with two gateways to combine; off until the iPhone's switch is on (or this one is flipped).
                if store.offersAllGateways {
                    Toggle(WatchAllGateways.title, isOn: Binding(get: { store.isAllGateways }, set: store.setAllGateways))
                        .accessibilityHint("On: the bots of all your gateways in one list, each with its gateway's name. \(store.allChoice.origin)")
                        .accessibilityIdentifier("watch.settings.allGateways")
                }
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

/// DEBUG `-WatchTextSize xxxLarge|accessibility3`: the simulator's watchOS cannot change the system text size
/// (`simctl ui content_size` is not supported), so a launch argument sets the same environment value.
private struct WatchDebugTextSize: ViewModifier {
    func body(content: Content) -> some View {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-WatchTextSize"), i + 1 < args.count {
            switch args[i + 1] {
            case "xxxLarge": return AnyView(content.dynamicTypeSize(.xxxLarge))
            case "accessibility3": return AnyView(content.dynamicTypeSize(.accessibility3))
            default: break
            }
        }
        #endif
        return AnyView(content)
    }
}
