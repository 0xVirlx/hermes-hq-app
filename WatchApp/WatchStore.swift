import Observation
import WatchKit

@MainActor @Observable final class WatchStore {
    private var source: any WatchConversationSource
    private(set) var revision = 0 { didSet { reconcileOrder() } }
    /// The first screen: the bots list, or a notice in its place.
    private(set) var appState: WatchAppState
    private(set) var chatStates: [String: WatchChatState] = [:]
    var working: Set<String> { Set(chatStates.filter { $0.value.isBusy }.keys) }

    func state(in conversation: String) -> WatchChatState {
        _ = revision
        if let state = chatStates[conversation], state.isBusy { return state }
        let messages = source.messages(in: conversation)
        if messages.contains(where: \.approval) { return .awaitingApproval }
        return messages.contains(where: \.asksQuestion) ? .awaitingAnswer : .idle
    }
    private var replies: [String: Task<Void, Never>] = [:]
    /// The source for a gateway the iPhone handed over (tests put a stub gateway behind it).
    private let live: (WatchAccount) -> any WatchConversationSource

    /// Which dictation the chat's microphone uses (the iPhone's setting, or the pick in the watch's Settings).
    private(set) var dictationChoice: WatchDictationChoice
    private let defaults: UserDefaults
    /// What the iPhone last handed over, and which of its gateways the watch is on (`WatchGatewayChoice`).
    private(set) var handoff: WatchHandoff?
    private(set) var gatewayChoice: WatchGatewayChoice
    /// The watch's own switches (Settings): Inline Approvals, Inline Questions, Auto-Send After Silence.
    private(set) var local: WatchLocalSettings
    /// All Gateways Together: the iPhone's switch until the person flips the watch's own (`WatchAllGatewaysChoice`).
    private(set) var allChoice: WatchAllGatewaysChoice
    /// Bots of the combined carousel that were opened here (`WatchAllGateways.id`), so their unread badge stays gone.
    private var readInAll: Set<String> = []
    /// When this watch last saw something happen with a bot (a message it sent, an answer it read), seconds since 1970 by
    /// `WatchAllGateways.id`. It moves a bot up in Recent Activity only while newer than what the iPhone sent.
    private var localActivity: [String: Double] = [:]
    private let now: () -> Date
    /// The order on screen (row ids). It follows `idealBots` only while the carousel stands and no chat is open, so a
    /// bot never moves under a finger or under the one in the middle (`reconcileOrder`).
    @ObservationIgnored private var shownOrder: [String]?
    private var carouselIsMoving = false
    private var openChats: Set<String> = []
    /// The picture of a bot on a gateway for the combined carousel (the demo draws bundled ones).
    private let faces: (WatchAccount, WatchRosterBot) -> WatchAvatar?

    init(source: any WatchConversationSource = DemoWatchConversationSource(), appState: WatchAppState = .bots,
         defaults: UserDefaults = .standard, handoff: WatchHandoff? = nil, now: @escaping () -> Date = Date.init,
         live: @escaping (WatchAccount) -> any WatchConversationSource = { LiveWatchConversationSource(account: $0, relay: PhoneRelay(), cache: .shared) },
         faces: @escaping (WatchAccount, WatchRosterBot) -> WatchAvatar? = {
             WatchAvatar.remote(WatchFaces.expected(profile: $1.profile, gateway: $0.id))
         }) {
        self.source = source
        self.appState = appState
        self.defaults = defaults
        self.dictationChoice = WatchDictationChoice.load(defaults)
        self.gatewayChoice = WatchGatewayChoice.load(defaults)
        self.handoff = handoff
        self.local = WatchLocalSettings.load(defaults)
        self.live = live
        self.faces = faces
        self.now = now
        self.allChoice = WatchAllGatewaysChoice.load(defaults)
        if let handoff {
            gatewayChoice.phoneSent(current: handoff.active?.id)
            allChoice.phoneSent(handoff.allGateways)
        }
        watch(source)
    }

    #if DEBUG
    /// The integer after a DEBUG launch flag, if any.
    static func intArgument(_ flag: String, _ arguments: [String]) -> Int? {
        arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + 1) ? Int(arguments[$0 + 1]) : nil }
    }
    #endif

    /// The store a launch starts with. The watch has no sign-in of its own: until the iPhone hands a gateway over,
    /// there is none, and the notice says where to add one. DEBUG `-WatchDemoScreen` runs the demo fixtures instead.
    static func launch(arguments: [String] = ProcessInfo.processInfo.arguments) -> WatchStore {
        #if DEBUG
        WatchPerfMonitor.startIfAsked(arguments)
        WatchPerfMonitor.extra = {
            let cache = WatchRichCache.shared
            return "cache=\(cache.count) cacheChars=\(cache.characters) parses=\(cache.parses)"
        }
        if let screen = WatchDemoScreen(arguments: arguments) {
            let demo = screen.longHistory.map(DemoWatchConversationSource.init(longHistory:))
                ?? (screen == .heavy && Self.intArgument("-WatchDemoPaged", arguments) != nil
                    ? DemoWatchConversationSource(heavyPaged: Self.intArgument("-WatchDemoPaged", arguments) ?? 30)
                    : screen == .heavy ? DemoWatchConversationSource(heavy: true)
                    : screen.isRich ? DemoWatchConversationSource(rich: true) : DemoWatchConversationSource(asking: screen.asksQuestion))
            // DEBUG `-WatchDemoBots N`: a roster of N bots (baseline measurements).
            if let count = Self.intArgument("-WatchDemoBots", arguments) { demo.fillRoster(count) }
            if screen == .historyLoading { demo.pageDelay = .seconds(3600) }
            if screen == .historyStart { demo.pageDelay = .seconds(3) }
            if screen == .historyError { demo.failingPages = 1 }
            if let level = WatchDemoScreen.thinking(arguments) { demo.setLevel(level, for: "atlas") }
            // DEBUG `-WatchDemoGroups`: made-up sections for the bots list's Group By.
            // `-WatchDemoGroups pinned` also pins two of them.
            if let flag = arguments.firstIndex(of: "-WatchDemoGroups") {
                demo.fileInSections(pinned: arguments.indices.contains(flag + 1) && arguments[flag + 1] == "pinned")
            }
            // The demo's own defaults, as if the iPhone had said Hermes (its simulated recording and countdown);
            // `-WatchDictation device` stands for an iPhone that dictates on the device.
            let defaults = UserDefaults(suiteName: "WatchDemo") ?? .standard
            defaults.removePersistentDomain(forName: "WatchDemo")
            var choice = WatchDictationChoice()
            choice.phoneSent(WatchDemoScreen.dictation(arguments) ?? .hermes)
            choice.save(defaults)
            // DEBUG `-WatchInline approvals,questions` and `-WatchAutoSend off`: the switches as a person set them.
            var local = WatchLocalSettings()
            if let flag = arguments.firstIndex(of: "-WatchInline"), arguments.indices.contains(flag + 1) {
                let kinds = arguments[flag + 1].split(separator: ",")
                local.approvals = kinds.contains("approvals")
                local.questions = kinds.contains("questions")
            }
            if let flag = arguments.firstIndex(of: "-WatchAutoSend"), arguments.indices.contains(flag + 1) {
                local.autoSend = arguments[flag + 1] != "off"
            }
            // DEBUG `-WatchBotsView list|carousel`: the Bots View setting as a person set it.
            if let flag = arguments.firstIndex(of: "-WatchBotsView"), arguments.indices.contains(flag + 1),
               let view = WatchBotsView(rawValue: arguments[flag + 1]) { local.botsView = view }
            // DEBUG `-WatchGroupBy sections|none`: Settings › Group By as a person set it.
            if let flag = arguments.firstIndex(of: "-WatchGroupBy"), arguments.indices.contains(flag + 1),
               let group = WatchGroupBy(rawValue: arguments[flag + 1]) { local.groupBy = group }
            local.save(defaults)
            if screen.isGatewayDemo { return WatchDemoGateways.store(screen: screen, defaults: defaults) }
            if screen.isLiveAsks { return WatchDemoLiveAsks.store(defaults: defaults) }
            return WatchStore(source: demo, appState: screen.appState, defaults: defaults)
        }
        #endif
        let link = WatchLink.shared
        let store = WatchStore(source: NoGatewayWatchConversationSource(), appState: .launch(gateways: []))
        #if DEBUG
        // `-WatchChatCache clear`: start with no chat kept (measurements).
        if let index = arguments.firstIndex(of: "-WatchChatCache"), arguments.indices.contains(index + 1), arguments[index + 1] == "clear" {
            Task { await WatchChatCache.shared.removeAll() }
        }
        WatchNetworkCost.shared.start()
        if let index = arguments.firstIndex(of: "-WatchPrefetch"), arguments.indices.contains(index + 1), arguments[index + 1] == "off" {
            WatchNetworkCost.shared.forcedOff = true
        }
        // Tests and screenshots against a local fixture gateway: `-WatchHandoff <base64 WatchHandoff JSON>`.
        if let index = arguments.firstIndex(of: "-WatchHandoff"), arguments.indices.contains(index + 1),
           let data = Data(base64Encoded: arguments[index + 1]), let handoff = WatchHandoff.decode(data) {
            store.take(handoff)
            return store
        }
        #endif
        link.onHandoff = { [weak store] in store?.take($0) }
        link.onFace = { [weak store] in store?.facesChanged($0) }
        let saved = link.vault.load()
        // No gateway handed over (or none with a session): no chat is kept.
        if saved == nil { Task { await WatchChatCache.shared.removeAll() } }
        WatchNetworkCost.shared.start()
        store.take(saved)
        link.start()
        return store
    }

    /// The iPhone's gateways changed (or the watch started with the last ones it sent): its current gateway is used.
    var dictation: WatchDictationSource { dictationChoice.effective }

    /// The recorder for Hermes dictation in this chat: the demo simulates it; a gateway transcribes a real take.
    func dictationEngine(for conversation: String, autoSend: Bool = true) -> any WatchDictationEngine {
        #if DEBUG
        if let failing = FailingDemoDictationEngine.from(ProcessInfo.processInfo.arguments) { return failing }
        #endif
        if source is DemoWatchConversationSource { return DemoWatchDictationEngine(autoSend: autoSend) }
        let source = source
        return RecordingWatchDictationEngine(
            transcribe: { audio, mime in try await source.transcribe(audio, mime: mime, in: conversation) },
            speechToTextEnabled: { await source.speechToTextEnabled(in: conversation) })
    }

    /// Picked in the watch's Settings: wins until the iPhone's setting changes.
    func chooseDictation(_ value: WatchDictationSource) {
        dictationChoice.choose(value)
        dictationChoice.save(defaults)
    }

    /// The Settings switches; each is kept on the watch at once.
    func setInlineApprovals(_ on: Bool) { local.approvals = on; local.save(defaults) }
    func setInlineQuestions(_ on: Bool) { local.questions = on; local.save(defaults) }
    func setAutoSend(_ on: Bool) { local.autoSend = on; local.save(defaults) }
    /// Settings › Bots View: the carousel or the list; the bots screen follows at once.
    func setBotsView(_ view: WatchBotsView) { local.botsView = view; local.save(defaults) }
    /// Settings › Group By (shown with the list only): this watch's own choice from now on.
    func setGroupBy(_ groupBy: WatchGroupBy) { local.groupBy = groupBy; local.save(defaults) }
    /// What the list does: the watch's own choice, else the iPhone's, else None.
    var groupBy: WatchGroupBy { WatchGroupBy.effective(local: local.groupBy, phone: handoff?.groupBy) }

    func take(_ handoff: WatchHandoff?) {
        self.handoff = handoff
        if let handoff {
            dictationChoice.phoneSent(handoff.dictation)
            dictationChoice.save(defaults)
            // The iPhone's current gateway changing is a real change: the watch follows it (docs/watch-live.md).
            gatewayChoice.phoneSent(current: handoff.active?.id)
            gatewayChoice.save(defaults)
            allChoice.phoneSent(handoff.allGateways)
            allChoice.save(defaults)
        }
        useSelectedGateway()
        reconcileOrder()
    }

    // MARK: All Gateways Together

    /// The mode is in effect: the switch is on and there are two gateways the watch can use to combine.
    var isAllGateways: Bool { allChoice.effective && WatchAllGateways.isAvailable(handoff) }
    /// The Settings switch and the list's first row exist only with two gateways.
    var offersAllGateways: Bool { WatchAllGateways.isAvailable(handoff) }

    /// The switch in Settings, or the list's "All Gateways" row.
    func setAllGateways(_ on: Bool) {
        guard on != allChoice.effective else { return }
        allChoice.choose(on)
        allChoice.save(defaults)
        useSelectedGateway()
    }

    /// The combined carousel, in the iPhone's order of gateways.
    private var allBots: [WatchBot] {
        guard let handoff else { return [] }
        return WatchAllGateways.bots(handoff, read: readInAll, activity: localActivity, avatar: faces)
    }

    /// A bot tapped in the combined carousel on another gateway than the one being read: that gateway's own source
    /// takes over, as when it is picked in the list, but the mode stays on.
    func focus(_ bot: WatchBot) {
        guard isAllGateways, let id = WatchAllGateways.gatewayToOpen(bot, current: selectedGateway?.id),
              let handoff, let account = handoff.accounts.first(where: { $0.id == id }), !account.overSSH else { return }
        gatewayChoice.choose(id, in: handoff)
        gatewayChoice.save(defaults)
        useSelectedGateway()
    }

    /// The gateway the watch is on: its own pick, else the iPhone's current one.
    var selectedGateway: WatchAccount? { handoff.flatMap { gatewayChoice.selected(in: $0) } }

    /// The arrow beside the name and the list behind it: only with more than one gateway to choose from.
    var showsGatewaySwitcher: Bool { WatchGateways.showsSwitcher(handoff) }

    var gatewayRows: [WatchGatewayRow] {
        guard let handoff else { return [] }
        return WatchGateways.rows(handoff, selected: selectedGateway?.id, allActive: offersAllGateways ? isAllGateways : nil)
    }

    /// A row of the gateway list: "All Gateways" turns the mode on; a gateway turns it off and is read from now on.
    func pickGatewayRow(_ id: String) {
        if id == WatchAllGateways.rowID { setAllGateways(true); return }
        selectGateway(id)
    }

    /// Picked in the gateway list. The other gateway's own session reads it from now on, and nothing of the last one
    /// stays: running replies stop, chats and chat states are cleared, errors are the new gateway's.
    func selectGateway(_ id: String) {
        guard let handoff, let account = handoff.accounts.first(where: { $0.id == id }), !account.overSSH else { return }
        // A gateway picked in the list is that gateway alone: the combined list goes away (as on the iPhone).
        let wasAll = isAllGateways
        if allChoice.effective { allChoice.choose(false); allChoice.save(defaults) }
        guard account.id != selectedGateway?.id else {
            if wasAll { useSelectedGateway() }
            return
        }
        gatewayChoice.choose(id, in: handoff)
        gatewayChoice.save(defaults)
        useSelectedGateway()
    }

    private func useSelectedGateway() {
        retryPhase = .idle
        // In the combined list the bots show whichever gateway is being read: one the watch can't read from doesn't
        // blank the carousel while another has bots.
        if isAllGateways, let handoff, let account = allReadable(handoff) {
            if !updateInPlace(account) { replace(live(account), state: .bots) }
            return
        }
        guard let handoff, let account = selectedGateway else {
            replace(NoGatewayWatchConversationSource(), state: .noGateway)
            return
        }
        guard !account.overSSH else {
            replace(NoGatewayWatchConversationSource(), state: .sshOnly)
            return
        }
        guard account.hasSession else {
            replace(NoGatewayWatchConversationSource(), state: .signInExpired)
            return
        }
        guard account.knowsRoster(phoneCurrent: account.id == handoff.active?.id) else {
            replace(NoGatewayWatchConversationSource(), state: .rosterMissing)
            return
        }
        if !updateInPlace(account) { replace(live(account), state: .bots) }
    }

    /// The same gateway as the one being read (its id and address), the bots list on screen: the handoff's roster and
    /// credentials go into the source where it stands. Chats open, replies on their way and questions on screen stay as
    /// they are (the iPhone hands over again whenever a bot says something). False: another gateway or a notice on
    /// screen, which `replace` starts afresh.
    private func updateInPlace(_ account: WatchAccount) -> Bool {
        guard appState == .bots, let live = source as? LiveWatchConversationSource,
              live.account.id == account.id, live.account.url == account.url else { return false }
        live.update(account: account)
        revision += 1
        return true
    }

    /// The gateway read in the mode: the one picked or the iPhone's current one if the watch can use it, else the
    /// first one in the combined list that it can.
    private func allReadable(_ handoff: WatchHandoff) -> WatchAccount? {
        func ok(_ account: WatchAccount) -> Bool { !account.overSSH && account.hasSession }
        if let selected = selectedGateway, ok(selected) { return selected }
        return WatchAllGateways.ordered(handoff).first(where: ok)
    }

    private func replace(_ next: any WatchConversationSource, state: WatchAppState) {
        replies.values.forEach { $0.cancel() }
        replies = [:]
        chatStates = [:]
        source = next
        appState = state
        revision += 1
        watch(next)
    }

    private func watch(_ source: any WatchConversationSource) {
        source.start(changed: { [weak self, weak source] in
            guard let self, let source, source === self.source else { return }
            self.revision += 1
        }, failed: { [weak self, weak source] failure in
            guard let self, let source, source === self.source else { return }
            self.failed(failure)
        })
    }

    /// One face's file arrived: only the views that show it read it again. A bot's address is already where the file
    /// lands (`WatchFaces.expected`), so the list is rebuilt only for a bot that stood on another file of that name (an
    /// older flat one) and now gets the gateway's own.
    private func facesChanged(_ face: URL) {
        WatchAvatarImages.shared.invalidate(face)
        guard let live = source as? LiveWatchConversationSource else { return }
        let moves = live.bots.contains { bot in
            guard case .remote(let url)? = bot.avatar else { return false }
            return url != face && url.lastPathComponent == face.lastPathComponent
        }
        if moves { live.rebuildBots(); revision += 1 }
    }

    /// The gateway can't be used: no answer (the unreachable screens) or the session is over (refresh on iPhone).
    func failed(_ failure: WatchFailure) {
        switch failure {
        case .signInExpired: appState = .signInExpired
        case .unreachable: gatewayDidNotAnswer(host: (source as? LiveWatchConversationSource)?.account.host)
        case .gateway, .unreadable: break
        }
    }

    /// The gateway's name beside the clock; a notice screen has no source of its own, so the chosen gateway names it.
    var environmentName: String {
        #if DEBUG
        // -WatchGatewayName <text>: a long name for the header's ellipsis and overlap checks.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-WatchGatewayName"), i + 1 < args.count { return args[i + 1] }
        #endif
        if isAllGateways { return WatchAllGateways.shortTitle }
        let name = source.environmentName
        return name.isEmpty ? selectedGateway?.label ?? "" : name
    }

    /// Try Again on an unreachable screen.
    private(set) var retryPhase: WatchRetryPhase = .idle

    /// A read of the chosen gateway (the roster at launch or on refresh) got no answer: the bots list gives way to
    /// the unreachable screen. A tailnet host gets the words about the iPhone. Not for a single chat's failure.
    func gatewayDidNotAnswer(host: String?) {
        appState = .noAnswer(from: host)
    }

    /// Ask the gateway again. While it's asking, a second tap does nothing; an answer brings the bots back, no answer
    /// leaves the screen as it was.
    func tryAgain() {
        guard appState.isUnreachable, retryPhase == .idle else { return }
        retryPhase = .trying
        Task { [weak self] in
            guard let self else { return }
            let asked = self.source
            let answered = await asked.reconnect()
            // Another gateway was picked while it asked: that one's screen is not this answer's to change.
            guard asked === self.source else { return }
            self.retryPhase = .idle
            if answered, self.appState.isUnreachable { self.appState = .bots }
        }
    }
    var bots: [WatchBot] {
        _ = revision
        let ideal = idealBots
        guard let order = shownOrder else { return withPreviews(ideal) }
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return withPreviews(ideal.enumerated().sorted { (rank[$0.element.id] ?? Int.max, $0.offset) < (rank[$1.element.id] ?? Int.max, $1.offset) }.map(\.element))
    }

    // MARK: Last message preview (the bots list's grey lines)

    /// What this watch saw last in a chat, by `WatchAllGateways.id`: a message it sent, an answer it read, the chat's
    /// last line as it was when the chat closed. It stands in for the iPhone's line only while it is newer than the
    /// iPhone's own `lastActive`; a handoff with a newer message wins again.
    @ObservationIgnored private var localPreview: [String: (text: String?, at: Double)] = [:]

    private func previewKey(_ conversation: String) -> String {
        WatchAllGateways.id(gateway: selectedGateway?.id ?? "", profile: conversation)
    }

    private func notePreview(_ text: String?, user: Bool = false, in conversation: String) {
        let key = previewKey(conversation)
        localPreview[key] = (WatchPreview.line(text, user: user), now().timeIntervalSince1970.rounded(.up))
    }

    private func withPreviews(_ bots: [WatchBot]) -> [WatchBot] {
        guard !localPreview.isEmpty else { return bots }
        return bots.map { bot in
            let key = bot.gateway != nil ? bot.id : previewKey(bot.id)
            guard let mine = localPreview[key], let line = mine.text, mine.at > (bot.lastActive ?? 0) else { return bot }
            var bot = bot
            bot.preview = line
            return bot
        }
    }

    /// The order the iPhone's Sort By asks for, with what this watch knows of newer activity (`WatchBotOrder`).
    private var idealBots: [WatchBot] {
        // Pinned bots are first whatever the sort and the view (`WatchBotOrder.pinnedFirst`); in All Gateways Together
        // the pins of every gateway come first, then each gateway's group.
        if isAllGateways { return WatchBotOrder.pinnedFirst(allBots, pinned: \.pinned) }
        let base = source.bots.sorted { $0.activity == $1.activity ? $0.id < $1.id : $0.activity > $1.activity }
        guard let sort = base.first?.sort else { return WatchBotOrder.pinnedFirst(base, pinned: \.pinned) }   // the demo, or an iPhone that sent no sort
        let gateway = selectedGateway?.id ?? ""
        var mine: [String: Double] = [:]
        for bot in base { if let t = localActivity[WatchAllGateways.id(gateway: gateway, profile: bot.id)] { mine[bot.id] = t } }
        let ids = WatchBotOrder.arranged(base.map { WatchBotOrder.Entry(id: $0.id, pinned: $0.pinned, lastActive: $0.lastActive) },
                                         mode: sort, activity: mine)
        let byID = Dictionary(base.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return ids.compactMap { byID[$0] }
    }

    /// Follow the ideal order when nothing is moving; else keep what is on screen (new bots go last).
    private func reconcileOrder() {
        if !carouselIsMoving && openChats.isEmpty { shownOrder = idealBots.map(\.id) } else { shownOrder = bots.map(\.id) }
    }

    /// Fetch this bot's chat ahead of the tap: the carousel has stood on it for more than 0.6 s, or the list shows it with
    /// something unread. The newest page goes into the source's kept chats; what the source allows (one read at a time,
    /// once a minute per bot, app on screen, not on a metered link) is its own business. A bot of another gateway in
    /// All Gateways Together is not read from here.
    func prefetch(_ bot: WatchBot) {
        guard WatchAllGateways.gatewayToOpen(bot, current: selectedGateway?.id) == nil else { return }
        source.prefetch(bot.conversation)
    }

    /// The carousel's finger or fling started (`true`) or it came to rest (`false`: a pending change applies now).
    func carouselMoving(_ moving: Bool) {
        guard moving != carouselIsMoving else { return }
        carouselIsMoving = moving
        if !moving { reconcileOrder(); revision += 1 }
    }

    /// The chat is about to give way to the list (the view puts the carousel back on the same bot right after): a
    /// pending change applies now, while the list is still covered.
    func willReturnToList() {
        guard !openChats.isEmpty else { return }
        openChats = []
        reconcileOrder(); revision += 1
    }

    /// Something happened with this bot here: a reply read, a message sent.
    private func noteActivity(_ conversation: String) {
        guard let gateway = selectedGateway?.id else { return }
        localActivity[WatchAllGateways.id(gateway: gateway, profile: conversation)] = now().timeIntervalSince1970.rounded(.up)
    }
    /// A bot of the gateway being read by its profile (a chat's route names it so), or of the combined list by its id.
    func bot(_ id: String) -> WatchBot? {
        _ = revision
        if let found = source.bots.first(where: { $0.id == id }) { return found }
        return isAllGateways ? allBots.first { $0.id == id } : nil
    }
    func messages(in conversation: String) -> [WatchMessage] {
        _ = revision
        return source.messages(in: conversation)
    }
    func history(in conversation: String) -> WatchHistoryStatus { _ = revision; return source.history(in: conversation) }
    /// The chat came on screen / left it. Only the chat on screen keeps its messages in memory.
    func open(_ conversation: String) {
        #if DEBUG
        WatchPerfMonitor.mark("open \(conversation)")
        #endif
        source.open(conversation); openChats.insert(conversation); revision += 1
    }
    func close(_ conversation: String) {
        #if DEBUG
        WatchPerfMonitor.mark("close \(conversation)")
        #endif
        // What the chat ended with is what the list's grey line says (the newest message that has words).
        if let line = WatchPreview.line(of: source.messages(in: conversation)) {
            localPreview[previewKey(conversation)] = (line, now().timeIntervalSince1970.rounded(.up))
        }
        source.close(conversation); openChats.remove(conversation); revision += 1
        // The parsed messages stay: `WatchRichCache` has its own limits, and opening the chat again parses nothing.
    }
    func loadOlder(in conversation: String) {
        #if DEBUG
        if source.history(in: conversation) == .more { WatchPerfMonitor.begin("chat.older") }
        #endif
        source.loadOlder(in: conversation)
    }
    /// The app is back on screen: the open chat's questions and approvals are read again (a live gateway).
    func resumed() { source.resumed() }
    func markRead(_ bot: String) {
        source.markRead(bot)
        if let gateway = selectedGateway?.id { readInAll.insert(WatchAllGateways.id(gateway: gateway, profile: bot)) }
        revision += 1
    }
    func approve(_ choice: String, in conversation: String) {
        source.approve(choice, in: conversation)
        revision += 1
    }
    func approve(_ choice: WatchApprovalChoice, in conversation: String) { approve(choice.receiptName, in: conversation) }
    /// The request still waiting for a decision in this chat.
    func pendingApproval(in conversation: String) -> WatchMessage? { messages(in: conversation).first(where: \.approval) }
    /// The question still waiting for an answer in this chat.
    func pendingQuestion(in conversation: String) -> WatchMessage? { messages(in: conversation).first(where: \.asksQuestion) }
    /// The chat's newest question, answered or not: what the question sheet shows, also while the chosen answer animates.
    func latestQuestion(in conversation: String) -> WatchMessage? { messages(in: conversation).last { $0.question != nil } }
    /// An answer to a question, sent at the tap. False when the question no longer takes one (answered already).
    @discardableResult func answer(_ option: String, toQuestion messageID: String, in conversation: String) -> Bool {
        guard source.answer(option, toQuestion: messageID, in: conversation) else { return false }
        revision += 1
        return true
    }
    func send(_ text: String, in conversation: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, state(in: conversation) == .idle else { return }
        source.send(text, in: conversation)
        noteActivity(conversation)
        notePreview(text, user: true, in: conversation)
        revision += 1
        startReply(to: text, in: conversation)
    }
    func startReply(to text: String, in conversation: String) {
        guard state(in: conversation) == .idle else { return }
        chatStates[conversation] = .working
        let source = self.source
        replies[conversation] = Task { [weak self] in
            do {
                guard let self else { return }
                let id = UUID().uuidString
                for try await partial in source.reply(to: text, in: conversation) {
                    try Task.checkCancellation()
                    self.chatStates[conversation] = .streaming
                    source.appendReply(.init(id: id, isUser: false, text: partial), in: conversation)
                    self.revision += 1
                }
                self.chatStates[conversation] = .idle
                self.replies[conversation] = nil
                self.noteActivity(conversation)
                self.notePreview(source.messages(in: conversation).last { !$0.isUser }?.text, in: conversation)
                self.revision += 1
                WKInterfaceDevice.current().play(.success)
            } catch {
                self?.chatStates[conversation] = .idle
                self?.replies[conversation] = nil
                self?.revision += 1
            }
        }
    }

    // MARK: Bot menu (#1149)

    /// The models the bot menu offers: the favourites starred on the iPhone.
    var favoriteModels: [WatchModelChoice] { _ = revision; return source.favoriteModels }
    /// The bot's main chat: its model and thinking level, nil until read.
    func chatSettings(for bot: String) -> WatchChatSettings? { _ = revision; return source.chatSettings(for: bot) }
    func loadChatSettings(for bot: String) async {
        await source.loadChatSettings(for: bot)
        revision += 1
    }
    /// Changes them; throws `WatchSettingsFailure` when the iPhone or the gateway didn't.
    func applyChatSettings(_ settings: WatchChatSettings, for bot: String) async throws {
        do {
            _ = try await source.applyChatSettings(settings, for: bot)
            revision += 1
        } catch let failure as WatchSettingsFailure {
            revision += 1
            throw failure
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            revision += 1
            throw WatchSettingsFailure.phoneAway
        }
    }
}
