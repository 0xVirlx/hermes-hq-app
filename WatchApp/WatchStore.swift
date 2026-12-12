import Observation
import WatchKit

@MainActor @Observable final class WatchStore {
    private let source: any WatchConversationSource
    private(set) var revision = 0
    /// The first screen: the bots list, or a notice in its place.
    private(set) var appState: WatchAppState
    private(set) var chatStates: [String: WatchChatState] = [:]
    var working: Set<String> { Set(chatStates.filter { $0.value.isBusy }.keys) }

    func state(in conversation: String) -> WatchChatState {
        _ = revision
        if let state = chatStates[conversation], state.isBusy { return state }
        return source.messages(in: conversation).contains(where: \.approval) ? .awaitingApproval : .idle
    }
    private var replies: [String: Task<Void, Never>] = [:]

    init(source: any WatchConversationSource = DemoWatchConversationSource(), appState: WatchAppState = .bots) {
        self.source = source
        self.appState = appState
    }

    /// The store a launch starts with. The watch has no sign-in of its own: until the iPhone hands a gateway over,
    /// there is none, and the notice says where to add one. DEBUG `-WatchDemoScreen` runs the demo fixtures instead.
    static func launch(arguments: [String] = ProcessInfo.processInfo.arguments) -> WatchStore {
        #if DEBUG
        if let screen = WatchDemoScreen(arguments: arguments) {
            return WatchStore(source: DemoWatchConversationSource(), appState: screen.appState)
        }
        #endif
        return WatchStore(source: NoGatewayWatchConversationSource(), appState: .launch(gateways: []))
    }

    var environmentName: String { source.environmentName }
    var bots: [WatchBot] {
        _ = revision
        return source.bots.sorted { $0.activity == $1.activity ? $0.id < $1.id : $0.activity > $1.activity }
    }
    func bot(_ id: String) -> WatchBot? { _ = revision; return source.bots.first { $0.id == id } }
    func messages(in conversation: String) -> [WatchMessage] {
        _ = revision
        return source.messages(in: conversation)
    }
    func markRead(_ bot: String) { source.markRead(bot); revision += 1 }
    func approve(_ choice: String, in conversation: String) {
        source.approve(choice, in: conversation)
        revision += 1
    }
    func approve(_ choice: WatchApprovalChoice, in conversation: String) { approve(choice.receiptName, in: conversation) }
    /// The request still waiting for a decision in this chat.
    func pendingApproval(in conversation: String) -> WatchMessage? { messages(in: conversation).first(where: \.approval) }
    func send(_ text: String, in conversation: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, state(in: conversation) == .idle else { return }
        source.send(text, in: conversation)
        revision += 1
        startReply(to: text, in: conversation)
    }
    func startReply(to text: String, in conversation: String) {
        guard state(in: conversation) == .idle else { return }
        chatStates[conversation] = .working
        replies[conversation] = Task { [weak self] in
            do {
                guard let self else { return }
                let id = UUID().uuidString
                for try await partial in self.source.reply(to: text, in: conversation) {
                    try Task.checkCancellation()
                    self.chatStates[conversation] = .streaming
                    self.source.appendReply(.init(id: id, isUser: false, text: partial), in: conversation)
                    self.revision += 1
                }
                self.chatStates[conversation] = .idle
                self.replies[conversation] = nil
                WKInterfaceDevice.current().play(.success)
            } catch {
                self?.chatStates[conversation] = .idle
                self?.replies[conversation] = nil
            }
        }
    }
}
