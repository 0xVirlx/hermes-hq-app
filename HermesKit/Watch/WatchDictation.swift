import Foundation

nonisolated enum WatchDictationEvent: Sendable { case speech(Double), silence(TimeInterval) }

/// The watch UI consumes levels/silence, not a recorder or server API. Phase two owns audio and transcription here.
@MainActor protocol WatchDictationEngine {
    func events() -> AsyncStream<WatchDictationEvent>
    func transcribe() async throws -> String
}

@MainActor struct DemoWatchDictationEngine: WatchDictationEngine {
    func events() -> AsyncStream<WatchDictationEvent> {
        AsyncStream { continuation in
            let task = Task {
                do {
                    for tick in 0..<30 {
                        try await Task.sleep(for: .milliseconds(100))
                        continuation.yield(.speech(0.35 + abs(sin(Double(tick))) * 0.6))
                    }
                    for _ in 0..<22 {
                        try await Task.sleep(for: .milliseconds(100))
                        continuation.yield(.silence(0.1))
                    }
                    continuation.finish()
                } catch { continuation.finish() }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
    func transcribe() async throws -> String {
        try await Task.sleep(for: .milliseconds(1500))
        return "Add a picnic stop to the plan."
    }
}

nonisolated struct WatchSilenceCountdown: Equatable, Sendable {
    private(set) var silence: TimeInterval = 0
    var progress: Double { min(1, max(0, silence / 2)) }
    var shouldSend: Bool { silence >= 2 - 0.0001 }
    mutating func apply(_ event: WatchDictationEvent) {
        switch event {
        case .speech: silence = 0
        case .silence(let seconds): silence += max(0, seconds)
        }
    }
}
