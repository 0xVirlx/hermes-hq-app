import Foundation

/// What the microphone heard, a tenth of a second at a time.
nonisolated enum WatchDictationEvent: Equatable, Sendable {
    /// Speech, with its level (0…1) for the waveform.
    case speech(Double)
    /// Quiet after speech, for this long: two seconds of it send the words.
    case silence(TimeInterval)
    /// Nothing said yet, with the level (0…1): the waveform moves, nothing counts down.
    case waiting(Double)
    /// Nothing was said for `WatchSilenceDetector.noSpeechLimit`: the take ends with "No Speech Detected".
    case noSpeech
}

/// The watch UI consumes levels/silence, not a recorder or server API. The demo simulates both; the live engine
/// (`WatchApp/WatchRecorder.swift`) records and asks the gateway's Speech to Text.
@MainActor protocol WatchDictationEngine {
    /// Before the first event: the microphone permission, the recorder. Throws `WatchDictationFailure`.
    func prepare() async throws
    func events() -> AsyncStream<WatchDictationEvent>
    /// The words, after the recording stopped. Throws `WatchDictationFailure`.
    func transcribe() async throws -> String
    /// Cancelled: the recording stops and is deleted.
    func stop()
}

extension WatchDictationEngine {
    func prepare() async throws {}
    func stop() {}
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
        case .speech, .waiting, .noSpeech: silence = 0
        case .silence(let seconds): silence += max(0, seconds)
        }
    }
}

/// Speech or quiet from the microphone's level (`AVAudioRecorder.averagePower`, dBFS), a reading at a time. Pure, so
/// sequences of levels are tested without a microphone.
///
/// The quiet level of the room is followed (`floor`): it starts at the first reading (taken right after the tap,
/// before anyone speaks), goes down at once and up slowly while it is quiet. A reading counts as speech when it is
/// `margin` dB above it and above `minimumSpeech`, so steady noise (a fan, traffic) is not speech. Until the first
/// speech nothing counts down (the person may still be thinking); after `noSpeechLimit` without speech the take ends.
nonisolated struct WatchSilenceDetector: Equatable, Sendable {
    static let margin = 12.0
    static let minimumSpeech = -45.0
    static let noSpeechLimit: TimeInterval = 8
    /// How fast the quiet level may rise while quiet (dB a second): a fan turning on doesn't count as speech for long.
    static let floorRise = 2.0

    private(set) var floor: Double?
    private(set) var heardSpeech = false
    private(set) var waited: TimeInterval = 0
    private var ended = false

    /// dBFS → 0…1 for the waveform: -50 dB and below is flat, -10 dB and above is full.
    static func level(_ decibels: Double) -> Double {
        guard decibels.isFinite else { return 0 }
        return min(1, max(0, (decibels + 50) / 40))
    }

    mutating func feed(decibels: Double, seconds: TimeInterval) -> WatchDictationEvent? {
        guard !ended else { return nil }
        let db = decibels.isFinite ? decibels : -160
        let level = Self.level(db)
        guard let quiet = floor else {
            floor = db
            return wait(level, seconds)
        }
        let isSpeech = db >= max(quiet + Self.margin, Self.minimumSpeech)
        if db < quiet { floor = db } else if !isSpeech { floor = min(db, quiet + Self.floorRise * seconds) }
        if isSpeech {
            heardSpeech = true
            return .speech(level)
        }
        if heardSpeech { return .silence(seconds) }
        return wait(level, seconds)
    }

    private mutating func wait(_ level: Double, _ seconds: TimeInterval) -> WatchDictationEvent {
        waited += seconds
        if waited >= Self.noSpeechLimit - 0.0001 {
            ended = true
            return .noSpeech
        }
        return .waiting(level)
    }
}

/// Why a dictation ended without words, in the iPhone's words (`DictationController`).
nonisolated enum WatchDictationFailure: Error, Equatable, Sendable {
    case speechToTextOff
    case noSpeech
    case microphoneOff
    case unreachable
    case signInExpired
    case notSent
    /// The recorder didn't start or stopped.
    case recordingFailed(String)
    /// Hermes answered but gave no words.
    case failed(String)

    var title: String {
        switch self {
        case .speechToTextOff: "Voice Unavailable"
        case .noSpeech: "No Speech Detected"
        case .microphoneOff: "Microphone Access Is Off"
        case .signInExpired: "Sign-in expired"
        case .notSent, .recordingFailed: "Voice Recording Failed"
        case .unreachable, .failed: "Voice Transcription Failed"
        }
    }

    var message: String {
        switch self {
        case .speechToTextOff:
            "Speech to Text is off on your gateway. Turn it on in Settings › Voice › Speech to Text on your iPhone, then try again."
        case .noSpeech: "Try recording again."
        case .microphoneOff: "Turn on Microphone for Hermes HQ in Settings › Privacy & Security on your Apple Watch to dictate."
        case .signInExpired: "Open Hermes HQ on your iPhone to refresh."
        case .unreachable: "Couldn’t reach your gateway to transcribe what you said. Check your connection and try again."
        case .notSent: "Nothing was recorded."
        case .recordingFailed(let reason): "The microphone \(reason)"
        case .failed(let reason): "Couldn’t transcribe what you said: \(reason)"
        }
    }
}
