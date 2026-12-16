import Foundation

/// The watch's first screen. There is no sign-in on the watch: a gateway only ever arrives from the iPhone.
nonisolated enum WatchAppState: String, Sendable {
    /// The iPhone hasn't handed over a gateway yet.
    case noGateway
    /// The iPhone has gateways, but only ones it reaches through its own SSH connection, which the watch can't open.
    case sshOnly
    /// The chosen gateway didn't answer.
    case unreachable
    /// The chosen gateway didn't answer, and its address is on a tailnet: only the iPhone (with Tailscale) gets there.
    case unreachableTailscale
    /// Hermes refused the session the iPhone handed over (or its Nous token ran out): the iPhone has to renew it.
    case signInExpired
    /// The iPhone has no saved bots for the chosen gateway yet: it has to be opened there once.
    case rosterMissing
    case bots

    var isUnreachable: Bool { self == .unreachable || self == .unreachableTailscale }

    /// The full-screen notice shown instead of the bots list; `nil` while the list shows.
    var notice: WatchNotice? {
        switch self {
        case .noGateway: WatchNotice(symbol: "iphone", title: "Add a gateway on iPhone",
                                    message: "Open Hermes HQ on your iPhone and add a Hermes gateway. Your bots will show up here.")
        case .sshOnly: WatchNotice(symbol: "iphone", title: "Add a gateway on iPhone",
                                  message: "This gateway connects through SSH on your iPhone, so it can't be used on Apple Watch.")
        case .unreachableTailscale:
            WatchNotice(symbol: "iphone.radiowaves.left.and.right", title: "Can't reach this gateway",
                        message: "It's only reachable through your iPhone (Tailscale). Keep your iPhone nearby.", action: .tryAgain)
        case .unreachable:
            WatchNotice(symbol: "wifi.exclamationmark", title: "Can't reach this gateway",
                        message: "Check your connection and try again.", action: .tryAgain)
        case .signInExpired:
            WatchNotice(symbol: "iphone", title: "Sign-in expired",
                        message: "Open Hermes HQ on your iPhone to refresh.")
        case .rosterMissing:
            WatchNotice(symbol: "iphone", title: "No bots yet",
                        message: "Open this gateway once on your iPhone.")
        case .bots: nil
        }
    }

    /// The first screen for the gateways the iPhone handed over. A usable one wins: the list shows its bots.
    static func launch(gateways: [WatchGatewayRoute]) -> WatchAppState {
        if gateways.isEmpty { return .noGateway }
        return gateways.contains(.direct) ? .bots : .sshOnly
    }

    /// The screen for a gateway at `host` that didn't answer: a tailnet address gets the "keep your iPhone nearby" words.
    static func noAnswer(from host: String?) -> WatchAppState {
        guard let host, WatchTailnet.isTailnetHost(host) else { return .unreachable }
        return .unreachableTailscale
    }
}

/// While Try Again is asking the gateway again, its button waits and can't be tapped twice.
nonisolated enum WatchRetryPhase: String, Sendable { case idle, trying }

/// How a gateway saved on the iPhone is reached, as far as the watch is concerned.
nonisolated enum WatchGatewayRoute: String, Sendable {
    /// An address the watch can call itself (HTTPS, or a tailnet address while the iPhone is near).
    case direct
    /// A port on the iPhone's own loopback, forwarded over an SSH connection the iPhone opens (spec 01 §3 [ssh]).
    case sshOnPhone
}

/// A full-screen notice in place of the bots list: no navigation title; at most one button.
nonisolated struct WatchNotice: Equatable, Sendable {
    let symbol: String
    let title: String
    let message: String
    var action: WatchNoticeAction? = nil
}

nonisolated enum WatchNoticeAction: String, Sendable {
    case tryAgain
    var title: String { switch self { case .tryAgain: "Try Again" } }
}

nonisolated enum WatchChatState: String, Sendable {
    /// `awaitingAnswer`: the bot asked a question (`WatchQuestion`) and waits for one of its answers.
    case idle, working, streaming, awaitingApproval, awaitingAnswer
    var isBusy: Bool { self == .working || self == .streaming }
}

/// How much of a chat's history is in memory, for the top of the chat.
nonisolated enum WatchHistoryStatus: String, Sendable {
    /// The newest page is on its way.
    case loading
    /// Older messages are on the gateway: scrolling to the top asks for them.
    case more
    case loadingOlder
    /// Everything is shown.
    case complete
    /// The cap is reached: older messages stay on the iPhone (`WatchHistory.cappedNote`).
    case capped
    /// The last read of an older page failed; nothing is asked again until the person taps Try Again.
    case olderFailed
}

/// What the very top of a chat shows above its oldest message (`WatchHistoryTopView`), from the history status.
nonisolated enum WatchHistoryTop: String, Sendable {
    /// Nothing (an empty chat that is complete).
    case none
    /// The newest page, or an older one, is on its way: a small spinner (older: with \"Loading earlier messages\").
    case spinner, loadingEarlier
    /// There is more on the gateway but it has not been asked for: a small \"Load earlier\" button (reaching the top asks by itself).
    case loadEarlier
    /// The cap is reached: \"Older messages are on your iPhone\" with a Handoff button.
    case onPhone
    /// The chat's first message is on screen.
    case start
    /// \"Couldn't load earlier messages\" and Try Again.
    case failed

    static func of(_ status: WatchHistoryStatus, hasMessages: Bool) -> WatchHistoryTop {
        switch status {
        case .loading: .spinner
        case .loadingOlder: .loadingEarlier
        case .more: .loadEarlier
        case .capped: .onPhone
        case .complete: hasMessages ? .start : .none
        case .olderFailed: .failed
        }
    }
}

/// A swipe to the right anywhere in a chat opened from the bots list = Back. Only a clearly horizontal move counts, so
/// vertical scrolling and taps are left alone.
nonisolated enum WatchBackSwipe {
    static let minimumWidth = 40.0
    static func isBack(width: Double, height: Double) -> Bool {
        width > minimumWidth && abs(width) > 2 * abs(height)
    }

    /// Whether one touch is a back swipe, decided once, by its first movement (#1149 scroll). The `DragGesture` of the
    /// chat is simultaneous with the scroll view's, so it may see vertical drags too. A touch is a swipe only when it
    /// starts out clearly horizontal to the right (more than twice as wide as tall once it has moved the gesture's
    /// minimum) and the scroll view has not taken it for scrolling; any other touch is not one for the rest of it, so
    /// a scroll that drifts sideways never turns into Back, and a swipe never holds up the scrolling.
    struct Intent: Equatable, Sendable {
        enum Verdict: String, Sendable { case undecided, back, other }
        /// What the gesture has moved when the first sample comes (`DragGesture(minimumDistance: 24)`).
        static let decidedAt = 24.0
        private(set) var verdict = Verdict.undecided

        /// This sample of the touch: true while the touch is a back swipe.
        mutating func feed(width: Double, height: Double, scrolling: Bool) -> Bool {
            if verdict == .undecided {
                if scrolling { verdict = .other }
                else if max(abs(width), abs(height)) >= Self.decidedAt {
                    verdict = width > 0 && abs(width) > 2 * abs(height) ? .back : .other
                }
            }
            return verdict == .back
        }

        mutating func reset() { verdict = .undecided }
    }

    /// The chat following the finger to the right (v8; before, the swipe ran the Back button's flight and the chat
    /// left upward). Once the drag is clearly horizontal the chat moves with it, never left of its place, and the
    /// bots list shows behind it; when the finger lifts past a third of the screen (or flicks toward two thirds) the
    /// chat slides out to the right and the list is left settled on the bot, otherwise it slides back. Reduce Motion
    /// does not use it: the swipe fades the chat out as Back does.
    struct Drag: Equatable, Sendable {
        enum Phase: String, Sendable {
            /// No swipe: the chat in its place.
            case idle
            /// The chat follows the finger.
            case tracking
            /// Let go past the threshold: sliding out to the right, then the list.
            case finishing
            /// Let go short of it: sliding back into place.
            case returning
        }

        /// The share of the screen's width the finger has to pass, or a flick has to be heading for.
        static let threshold = 1.0 / 3
        static let flick = 2.0 / 3

        private(set) var phase: Phase = .idle
        /// How far right the chat is drawn, in points.
        private(set) var offset = 0.0

        /// The list behind the chat shows (its portrait and buttons as they will be).
        var revealsList: Bool { phase != .idle }

        /// The finger moved: a drag starts to count once it is clearly horizontal to the right (vertical drags are
        /// the transcript's scrolling), then the chat follows it.
        mutating func moved(width: Double, height: Double) {
            switch phase {
            case .idle:
                guard isBack(width: width, height: height) else { return }
                phase = .tracking
                offset = max(0, width)
            case .tracking:
                offset = max(0, width)
            case .finishing, .returning:
                break
            }
        }

        /// The finger lifted. Returns true when the chat goes (`finishing`, slid out to `screenWidth`).
        mutating func ended(width: Double, predictedWidth: Double, screenWidth: Double) -> Bool {
            guard phase == .tracking else { return false }
            if width > screenWidth * Self.threshold || predictedWidth > screenWidth * Self.flick {
                phase = .finishing
                offset = screenWidth
                return true
            }
            phase = .returning
            offset = 0
            return false
        }

        /// The slide (out or back) ended.
        mutating func settled() {
            phase = .idle
            offset = 0
        }
    }
}

nonisolated enum WatchScrollState: String, Sendable { case atEnd, moreBelow }

/// The bots list → chat transition. The chat is mounted outside the screen, then the tapped portrait flies into the
/// bar's centre while the transcript comes in from above and the side buttons from their sides; Back plays it in
/// reverse. `mounting` and `leaving` have the pieces outside the screen (`isPlaced` false), `entering` and `open` at
/// their place. A deep link or DEBUG screen goes straight to `open`.
nonisolated enum WatchChatEntry: String, Sendable {
    case list, mounting, entering, open, leaving

    var showsChat: Bool { self != .list }
    /// The chat's pieces are at their place (and the bots list is out of sight).
    var isPlaced: Bool { self == .entering || self == .open }
    /// The portrait is in the air, so neither the list's nor the bar's own copy is drawn.
    var isFlying: Bool { self == .mounting || self == .entering || self == .leaving }

    /// A tap on a bot's portrait.
    func opening() -> WatchChatEntry { self == .list ? .mounting : self }
    /// The chat is laid out and the bar has said where its face is.
    func placed() -> WatchChatEntry { self == .mounting ? .entering : self }
    /// Back, also while still coming in.
    func closing() -> WatchChatEntry { self == .open || self == .entering ? .leaving : self }
    /// The motion ended.
    func settled() -> WatchChatEntry {
        switch self {
        case .entering: .open
        case .leaving: .list
        default: self
        }
    }
}

nonisolated enum WatchChatPresentation: String, Sendable {
    case none, approvalSheet, approvalOptions, alwaysAllowConfirmation, phoneHint
    /// The bot's question full screen, with its answers (Settings › Inline Questions off).
    case questionSheet
    /// Inline Approvals: the "…" button's view with Allow for This Chat and Always Allow.
    case approvalMore

    /// The approval sheet stays on screen while its More… and Always Allow dialogs are up.
    var isApprovalSheet: Bool { self == .approvalSheet || self == .approvalOptions || self == .alwaysAllowConfirmation }
    /// Dialogs that sit on top of the approval sheet; leaving one without a choice returns to the sheet.
    var isApprovalDialog: Bool { self == .approvalOptions || self == .alwaysAllowConfirmation }

    /// The state after `presented` was dismissed. A late dismissal of something no longer shown changes nothing.
    func dismissing(_ presented: WatchChatPresentation) -> WatchChatPresentation {
        guard self == presented else { return self }
        return presented.isApprovalDialog ? .approvalSheet : .none
    }
}

/// A decision on a command approval. Titles match the iPhone's approval card.
nonisolated enum WatchApprovalChoice: String, CaseIterable, Sendable, Codable {
    case runOnce, allowForChat, alwaysAllow, reject

    /// The wording on the iPhone (`PromptLayout` / `ApprovalDockCard`) for the button that picks this choice.
    var buttonTitle: String {
        switch self {
        case .runOnce: "Run"
        case .allowForChat: "Allow for This Chat"
        case .alwaysAllow: "Always Allow"
        case .reject: "Reject"
        }
    }
    /// The name recorded in the chat's receipt line.
    var receiptName: String {
        switch self {
        case .runOnce: "Run Once"
        case .allowForChat: "Allowed for This Chat"
        case .alwaysAllow: "Always Allowed"
        case .reject: "Rejected"
        }
    }
}

/// Which way the person is scrolling, read from the scroll offset with hysteresis: a few points of drift in the other
/// direction (a finger's tremor, a rubber-band bounce at the end) never flips it, and a direction is reported once
/// per run, when the movement in it first adds up to `threshold`.
nonisolated struct WatchScrollDirectionDetector: Sendable {
    enum Direction: Sendable { case up, down }
    var threshold: Double = 8
    private var last: Double?
    private var run: Double = 0
    private var reported: Direction?

    init(threshold: Double = 8) { self.threshold = threshold }

    /// `offset` grows when the content moves up, that is when the person reads toward the newest message ("down").
    mutating func feed(_ offset: Double) -> Direction? {
        defer { last = offset }
        guard let last else { return nil }
        let delta = offset - last
        guard delta != 0 else { return nil }
        // A change of direction starts a new run.
        if (delta > 0) != (run > 0), run != 0 { run = 0; reported = nil }
        run += delta
        let direction: Direction = run > 0 ? .down : .up
        guard abs(run) >= threshold, reported != direction else { return nil }
        reported = direction
        return direction
    }

    /// Scrolling began or the offset moved by something other than the person: forget the run.
    mutating func reset() { last = nil; run = 0; reported = nil }
}

/// The chat's controls while the transcript scrolls: the bottom bar (keyboard, portrait, microphone) and the top
/// elements (Back) slide out when the person scrolls up toward older messages; a down-arrow comes up from the
/// bottom edge when they scroll back down (or tap the screen) without being at the end; at the end everything is
/// back. The arrow and the bar are never on screen together: the arrow leaves (`arrowLeaving`) before the bar
/// returns, and the bar has left (`hiding`) before the arrow may come. The clock is the system's and stays.
nonisolated struct WatchChromeVisibility: Equatable, Sendable {
    enum Phase: String, Sendable {
        /// Bar and top controls in place; no arrow. How a chat opens.
        case shown
        /// Sliding out (about 0.3 s); the arrow may not come yet.
        case hiding
        /// Out, no arrow.
        case hidden
        /// Out, the down-arrow at the bottom edge.
        case arrow
        /// The arrow is sliding away; the bar returns when this has finished.
        case arrowLeaving
    }
    private(set) var phase: Phase = .shown
    /// Dictation, the approval sheet or similar is on: the controls stay.
    private(set) var locked = false

    var barsVisible: Bool { phase == .shown }
    /// Back (top left) and the bottom bar always come and go together: one flag.
    var backVisible: Bool { barsVisible }
    var arrowVisible: Bool { phase == .arrow }
    /// True while a slide is running and `settled(atBottom:)` is due after it.
    var needsSettling: Bool { phase == .hiding || phase == .arrowLeaving }

    /// Scrolling toward older messages (past the hysteresis).
    mutating func scrolledUp() {
        guard !locked else { return }
        switch phase {
        case .shown: phase = .hiding
        case .arrow: phase = .hidden
        default: break
        }
    }

    /// Scrolling toward newer messages (past the hysteresis) while not at the end.
    mutating func scrolledDown() {
        guard !locked else { return }
        if phase == .hidden { phase = .arrow }
    }

    /// A tap on the transcript's text or empty space (never on a link, card or button) while the controls are out: Back
    /// and the bottom bar come back together (through the arrow's exit when it is up, so the bar and the arrow are never
    /// on screen together). The down-arrow itself only comes from scrolling down.
    mutating func tapped() {
        guard !locked else { return }
        switch phase {
        case .hidden: phase = .shown
        case .arrow: phase = .arrowLeaving
        default: break
        }
    }

    /// The end of the chat was reached, by scrolling or by the arrow.
    mutating func reachedBottom() {
        switch phase {
        case .hidden: phase = .shown
        case .arrow: phase = .arrowLeaving
        default: break  // `hiding` settles into `shown` when it finds the end under it
        }
    }

    /// A slide finished.
    mutating func settled(atBottom: Bool) {
        switch phase {
        case .hiding: phase = atBottom ? .shown : .hidden
        case .arrowLeaving: phase = .shown
        default: break
        }
    }

    /// Where the bar's part rests in view, from its global frame while the bar is slid `lift` points down: the place
    /// the carousel's buttons, its portrait size and Back's flight are measured from.
    static func restingY(_ globalY: Double, lift: Double) -> Double { globalY - lift }

    /// Back (the button or a swipe): the controls are in place at once, the arrow gone, whatever the phase, so the
    /// portrait flies from the bar's face and the carousel's buttons come back where the bar's are (v8: Back from a
    /// chat read upward left the carousel without its buttons and with a portrait grown into their room).
    mutating func leaving() {
        phase = .shown
    }

    /// Dictation or a sheet began (true) or ended (false). Starting one brings the controls back.
    mutating func setLocked(_ value: Bool) {
        locked = value
        guard value else { return }
        switch phase {
        case .arrow: phase = .arrowLeaving
        case .hidden, .hiding: phase = .shown
        default: break
        }
    }
}

/// The bots list as a vertical carousel: one bot always rests in the centre. While the list moves every portrait is
/// small, the neighbours show and the two buttons (keyboard, microphone) are out of the screen; when it rests the
/// centred portrait grows a lot (no other bot stays on screen), its name appears under it and the buttons slide in at
/// the places they have in the chat's bottom bar, so opening the chat does not move them.
nonisolated struct WatchCarousel: Equatable, Sendable {
    enum Phase: String, Sendable { case scrolling, settled, opening }
    private(set) var phase: Phase = .settled
    /// The bot nearest the centre (the one a tap opens).
    private(set) var centered: String?

    /// Where the snap will end while the list still moves (known from the finger's lift on), nil when unknown.
    private(set) var target: String?
    /// The finger (or crown) has let go: only from then on is `target` the real end of the snap; while it is down the
    /// scroll view keeps predicting where a lift now would end.
    private(set) var released = false
    /// The bot nearest the middle right now (one click each time it changes); `centered` follows it except while the
    /// list is arriving at its target, when the portrait has already begun to grow on the target.
    private var nearest: String?
    /// The portrait already grows on the snap's target while the last of the deceleration is still running.
    var isArriving: Bool { phase == .settled && target != nil && released }

    /// The side buttons are on screen only while the list rests.
    var showsSideButtons: Bool { phase == .settled && centered != nil && !centeredIsSettings }

    /// The carousel's last element, after the last bot: the Settings item (a round gear in the portraits' place). It is
    /// not a bot: no keyboard or microphone, no badge, and a tap opens Settings. One id for every gateway mode.
    static let settingsID = "\u{1}settings"
    var centeredIsSettings: Bool { centered == Self.settingsID }

    mutating func scrollingBegan() {
        guard phase != .opening else { return }
        phase = .scrolling
        target = nil
        released = false
    }

    /// The scroll view let go and decelerates towards the target it last reported.
    mutating func released(_ yes: Bool = true) { if phase == .scrolling, released != yes { released = yes } }

    /// The scroll view knows where the snap will end (`updateTarget`, at the finger's lift). Only a moving list takes it.
    mutating func snapTarget(_ id: String?) {
        guard phase == .scrolling, let id, id != target else { return }
        target = id
    }

    /// How close to the middle the target row must come (in rows) before the portrait starts to grow on it: it grows
    /// together with the arrival, not at the end of the deceleration and not at the finger's lift.
    static let growthStart: Double = 0.4

    /// A row moved: when the target is near enough to the middle the portrait starts to grow on it now. True when it did.
    func canApproach(targetOffset: Double, pitch: Double) -> Bool {
        phase == .scrolling && released && target != nil && pitch > 0 && abs(targetOffset) <= pitch * Self.growthStart
    }

    @discardableResult mutating func approach(targetOffset: Double, pitch: Double) -> Bool {
        guard canApproach(targetOffset: targetOffset, pitch: pitch), let id = target else { return false }
        centered = id
        phase = .settled
        return true
    }

    /// The scroll came to a stop: the list rests on its target (or, with none known, the bot nearest the middle).
    mutating func finishScroll(nearest id: String?) {
        guard phase != .opening else { return }
        settle(on: (released ? target : nil) ?? id ?? centered)
    }

    /// The centred bot's chat is opening (a tap on the portrait or a side button). Only a rest can open: a chat
    /// is never opened while the list moves. The side buttons fly to the chat's bar, so they are not "away".
    /// Returns the bot to open.
    @discardableResult mutating func open() -> String? {
        guard phase == .settled, let id = centered else { return nil }
        phase = .opening
        return id
    }

    /// What a tap on a carousel row does.
    enum RowTap: Equatable, Sendable { case open, scrollTo, ignore }

    /// How close to the middle (in rows) the centred row must be for a tap to open it before the scroll has reported its
    /// rest: the deceleration's last stretch and the short wait for the scroll view's idle both fall in this window.
    static let tapReach: Double = 0.4

    /// The decision for a tap on a row: the centred row opens whether the list rests or is still coming to rest within
    /// `tapReach` of the middle (v9: it used to open only at `.settled`, so the first tap after a Digital Crown stop was taken
    /// for "scroll there" and did nothing); any other row scrolls to the middle; nothing while a chat is opening.
    /// `offset` is the row's distance from the middle in points, nil when unknown.
    func rowTap(isCentered: Bool, offset: Double?, pitch: Double) -> RowTap {
        switch phase {
        case .opening: return .ignore
        case .settled: return isCentered ? .open : .scrollTo
        case .scrolling:
            guard isCentered, pitch > 0, let offset, abs(offset) <= pitch * Self.tapReach else { return .scrollTo }
            return .open
        }
    }

    /// The bot at the centre changed while the list moves. True when it really did (one haptic click each).
    @discardableResult mutating func center(on id: String?) -> Bool {
        guard id != nearest else { return false }
        nearest = id
        if !isArriving { centered = id }
        return true
    }

    /// The list came to rest on `id`.
    mutating func settle(on id: String?) {
        centered = id
        nearest = id
        target = nil
        released = false
        phase = .settled
    }

    /// Whether the carousel's scroll view should hold the Digital Crown: the list is showing (no chat on it or flying
    /// back to it), nothing is pushed over it (Settings). A sheet (the gateways) asks again when it closes. The crown goes to the
    /// view with focus; after a chat, Settings or a sheet has been up, focus has to be asked for again.
    static func ownsCrown(entry: WatchChatEntry, pathIsEmpty: Bool) -> Bool {
        entry == .list && pathIsEmpty
    }

    /// The bot whose middle is nearest `viewportMid`; on a tie the earlier one in the list.
    static func centeredID(_ rows: [(id: String, midY: Double)], viewportMid: Double) -> String? {
        var best: (id: String, distance: Double)?
        for row in rows {
            let distance = abs(row.midY - viewportMid)
            if best == nil || distance < best!.distance { best = (row.id, distance) }
        }
        return best?.id
    }

    /// 0 at the centre, 1 one row (`pitch`) or more away: how far a row has fallen back from the centre.
    static func falloff(distance: Double, pitch: Double) -> Double {
        guard pitch > 0 else { return 0 }
        return min(1, abs(distance) / pitch)
    }

    /// The portrait's size while the list moves (and the neighbours': they are smaller still): as wide as the screen leaves
    /// room for a button on each side of it, at most `limit`.
    static func portraitSize(screenWidth: Double, button: Double, limit: Double = 104) -> Double {
        min(limit, screenWidth - 2 * (button + 8 + 2))
    }

    /// The minimum clear space between the resting portrait and the header above it or the name below it.
    static let settledGap: Double = 4

    /// The resting portrait, grown on purpose until no neighbour is left on screen: its diameter and where its centre
    /// sits (screen points from the top). It is the biggest circle that fits between the header's real bottom edge
    /// (`headerBottom`: the lowest of the gateway's name and the navigation bar's bottom, measured on the screen; 0
    /// while unmeasured, then 14 % of the height stands in) and the button row of the chat's bar (`buttonRowTop`),
    /// with the bot's name (`nameHeight`, as tall as its text size makes it) and `settledGap` above and below, and
    /// never wider than the screen less 16 pt. It never reaches under the header.
    static func settledPortrait(screenWidth: Double, screenHeight: Double, headerBottom: Double, buttonRowTop: Double,
                                nameHeight: Double) -> (diameter: Double, centerY: Double) {
        let top = (headerBottom > 0 ? headerBottom : screenHeight * 0.14).rounded(.up) + settledGap
        let room = buttonRowTop - settledGap - nameHeight - settledGap - top
        let diameter = max(0, min(screenWidth - 16, room)).rounded(.down)
        return (diameter, top + diameter / 2)
    }

    /// The Settings element at rest has no button row under it, so the icon and its caption are centred in all the room
    /// between the header (`headerBottom` plus `settledGap`) and the display's bottom edge (`bottomInset` kept free):
    /// no bigger than `limit` (a share of a resting bot's portrait, so the gear never fills the screen) nor the room or
    /// the screen less 16 pt, the block of icon, 4 pt and caption in the middle.
    static let settingsShare: Double = 0.8

    static func settledSettings(screenWidth: Double, screenHeight: Double, headerBottom: Double, bottomInset: Double,
                                nameHeight: Double, limit: Double = .infinity) -> (diameter: Double, centerY: Double) {
        let top = (headerBottom > 0 ? headerBottom : screenHeight * 0.14).rounded(.up) + settledGap
        let available = screenHeight - bottomInset - top
        let diameter = max(0, min(limit, screenWidth - 16, available - settledGap - nameHeight)).rounded(.down)
        let block = diameter + settledGap + nameHeight
        return (diameter, top + (available - block) / 2 + diameter / 2)
    }
}

/// The moving carousel catches a second touch over its centre. Freeze the row at touch-down and
/// remember the whole excursion: a drag returning to its origin must not open a chat.
nonisolated struct WatchRowTouch: Equatable, Sendable {
    /// How long after the list stopped a touch still counts as having landed on the moving list.
    static let grace: TimeInterval = 0.35
    /// A touch that moved more than this (points) is a drag, not a tap.
    static let slop: Double = 10
    /// Two taps closer than this are one (the tap gesture and this one both fire for an ordinary tap).
    static let debounce: TimeInterval = 0.4

    private(set) var moving = false
    private(set) var stoppedAt: Date?
    private(set) var touching = false
    private(set) var beganInMotion = false
    private(set) var lastTap: Date?
    private var farthest: Double = 0
    private(set) var row: String?

    /// A second flick landed during deceleration, so the scroll view never saw the pan.
    /// Project from the row under the finger at touch-down, not where the old snap ended.
    func flickTarget(in order: [String], pitch: Double, translation: CGSize, predicted: CGSize) -> String? {
        guard let row, let start = order.firstIndex(of: row), pitch > 0,
              abs(translation.height) > max(Self.slop, abs(translation.width)) else { return nil }
        let steps = Int((predicted.height / pitch).rounded())
        let index = min(order.count - 1, max(0, start - steps))
        return order[index]
    }

    mutating func scrollPhaseChanged(moving now: Bool, at date: Date) {
        if moving && !now { stoppedAt = date }
        moving = now
    }

    /// The finger went down (called for every change of the touch; only the first counts).
    mutating func began(at date: Date, distance: Double = 0, row: String? = nil) {
        farthest = max(touching ? farthest : 0, distance)
        guard !touching else { return }
        self.row = row
        touching = true
        beganInMotion = moving || stoppedAt.map { date.timeIntervalSince($0) <= Self.grace } ?? false
    }

    mutating func cancel() {
        touching = false
        beganInMotion = false
        row = nil
    }

    /// The finger lifted: true when this touch should count as a tap (it began in the motion and barely moved).
    mutating func endedAsStoppingTap(distance: Double) -> Bool {
        defer { touching = false; beganInMotion = false }
        return touching && beganInMotion && max(farthest, distance) <= Self.slop
    }

    /// Whether a tap at `date` is new (not the twin of one a moment ago); counts it.
    mutating func acceptsTap(at date: Date) -> Bool {
        if let lastTap, date.timeIntervalSince(lastTap) < Self.debounce { return false }
        lastTap = date
        return true
    }
}
