import Observation

@MainActor @Observable final class WatchDictation {
    enum Phase: String, Equatable {
        case idle, listening, countingDown, transcribing, cancelled, sent
        var isCapturing: Bool { self == .listening || self == .countingDown }
        var hasBubble: Bool { isCapturing || self == .transcribing }
        var showsComposer: Bool { !hasBubble }
    }
    private(set) var phase: Phase = .idle
    private(set) var countdown = WatchSilenceCountdown()
    private(set) var level = 0.4
    private let engine: any WatchDictationEngine
    private var task: Task<Void, Never>?
    private var generation = 0
    private var send: ((String) -> Void)?

    init(engine: any WatchDictationEngine = DemoWatchDictationEngine()) { self.engine = engine }

    func start(send: @escaping (String) -> Void) {
        cancel()
        self.send = send
        phase = .listening
        let token = generation
        let events = engine.events()
        task = Task { [weak self] in
            for await event in events {
                guard let self, self.generation == token, self.phase.isCapturing, !Task.isCancelled else { return }
                self.countdown.apply(event)
                switch event {
                case .speech(let level): self.level = level; self.phase = .listening
                case .silence: self.phase = .countingDown
                }
                if self.countdown.shouldSend { self.finish(); return }
            }
        }
    }

    func finish() {
        guard phase.isCapturing else { return }
        task?.cancel()
        phase = .transcribing
        let token = generation
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let text = try await self.engine.transcribe()
                guard self.generation == token, !Task.isCancelled else { return }
                let send = self.send
                self.phase = .sent
                self.send = nil
                self.task = nil
                send?(text)
            } catch {
                if self.generation == token { self.cancel() }
            }
        }
    }

    func cancel() {
        generation += 1
        task?.cancel()
        task = nil
        send = nil
        phase = .cancelled
        countdown = WatchSilenceCountdown()
    }
}
