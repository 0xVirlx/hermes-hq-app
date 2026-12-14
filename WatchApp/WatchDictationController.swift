import Observation

@MainActor @Observable final class WatchDictation {
    enum Phase: String, Equatable {
        case idle, listening, countingDown, transcribing, cancelled, sent
        var isCapturing: Bool { self == .listening || self == .countingDown }
        var hasBubble: Bool { isCapturing || self == .transcribing }
        var showsComposer: Bool { !hasBubble }
    }
    static let bars = 15
    private(set) var phase: Phase = .idle
    private(set) var countdown = WatchSilenceCountdown()
    /// The newest level (0…1).
    private(set) var level = 0.0
    /// The last `bars` levels, oldest first: the waveform draws what the microphone heard.
    private(set) var levels = Array(repeating: 0.0, count: WatchDictation.bars)
    /// Why the last take ended without words; the chat shows it until dismissed.
    private(set) var failure: WatchDictationFailure?
    private var engine: (any WatchDictationEngine)?
    private var task: Task<Void, Never>?
    /// The engine's own check, alongside the recording (it never holds the first words back).
    private var verifyTask: Task<Void, Never>?
    private var generation = 0
    private var send: ((String) -> Void)?

    /// `autoSend`: quiet after the words fills the ring and sends the take (Settings › Auto-Send After Silence). Off:
    /// no ring and no sending by silence; only Send sends, and the longest take ends it as it does.
    func start(engine: any WatchDictationEngine, autoSend: Bool = true, send: @escaping (String) -> Void) {
        cancel()
        failure = nil
        self.engine = engine
        self.send = send
        phase = .listening
        levels = Array(repeating: 0, count: Self.bars)
        let token = generation
        verifyTask = Task { [weak self] in
            do { try await engine.verify() } catch {
                guard let self, self.phase.isCapturing || self.phase == .transcribing else { return }
                self.fail(error, token: token)
            }
        }
        task = Task { [weak self] in
            do {
                try await engine.prepare()
            } catch {
                self?.fail(error, token: token)
                return
            }
            guard let self, self.generation == token, !Task.isCancelled else { return }
            for await event in engine.events() {
                guard self.generation == token, self.phase.isCapturing, !Task.isCancelled else { return }
                if autoSend { self.countdown.apply(event) }
                switch event {
                case .speech(let level), .waiting(let level):
                    self.push(level)
                    self.phase = .listening
                case .silence:
                    // The bars run down to the idle motion the waveform keeps in quiet.
                    self.push(0)
                    self.phase = autoSend ? .countingDown : .listening
                case .noSpeech:
                    self.fail(WatchDictationFailure.noSpeech, token: token)
                    return
                }
                if autoSend, self.countdown.shouldSend { self.finish(); return }
            }
            // The longest take ran out: what was said goes.
            if self.generation == token, self.phase.isCapturing { self.finish() }
        }
    }

    private func push(_ value: Double) {
        level = value
        levels.removeFirst()
        levels.append(value)
    }

    func finish() {
        guard phase.isCapturing, let engine else { return }
        task?.cancel()
        phase = .transcribing
        let token = generation
        task = Task { [weak self] in
            do {
                let text = try await engine.transcribe()
                guard let self, self.generation == token, !Task.isCancelled else { return }
                let send = self.send
                self.phase = .sent
                self.send = nil
                self.task = nil
                self.engine = nil
                send?(text)
            } catch {
                self?.fail(error, token: token)
            }
        }
    }

    func cancel() {
        engine?.stop()
        engine = nil
        generation += 1
        task?.cancel()
        task = nil
        verifyTask?.cancel()
        verifyTask = nil
        send = nil
        phase = .cancelled
        countdown = WatchSilenceCountdown()
    }

    func dismissFailure() { failure = nil }

    private func fail(_ error: any Error, token: Int) {
        guard generation == token else { return }
        cancel()
        if error is CancellationError { return }
        failure = (error as? WatchDictationFailure) ?? .recordingFailed("stopped unexpectedly.")
    }
}
