import Foundation
import Testing
@testable import HermesWatch

// Dictation on the watch: the setting from the iPhone and the watch's own pick. Made-up data only.

@Suite("Watch dictation setting") struct WatchDictationChoiceTests {
    @Test func theIPhonesSettingUntilThePersonPicksOnTheWatch() {
        var choice = WatchDictationChoice()
        #expect(choice.effective == .device)                   // the iPhone's own default: words from the device
        choice.phoneSent(.hermes)
        #expect(choice.effective == .hermes)
        #expect(choice.winner == .phone)
        choice.choose(.device)
        #expect(choice.effective == .device)
        #expect(choice.winner == .watch)
        choice.phoneSent(.hermes)                               // the same value again: no change, the watch's pick stays
        #expect(choice.effective == .device)
        choice.phoneSent(.device)
        choice.phoneSent(.hermes)                               // the iPhone's setting changed: it takes over
        #expect(choice.effective == .hermes)
        #expect(choice.winner == .phone)
    }

    @Test func aPickBeforeTheIPhoneSaidAnythingIsKept() {
        var choice = WatchDictationChoice()
        choice.choose(.hermes)
        choice.phoneSent(.device)                               // the first handoff carrying the setting
        #expect(choice.effective == .hermes)
        #expect(choice.origin.hasPrefix("Chosen on this watch"))
        choice.phoneSent(.hermes)
        choice.phoneSent(.device)
        #expect(choice.effective == .device)
        #expect(choice.origin.hasPrefix("From your iPhone"))
    }

    @Test func itIsKeptAcrossLaunches() throws {
        let name = "watch-dictation-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var choice = WatchDictationChoice()
        choice.phoneSent(.device)
        choice.choose(.hermes)
        choice.save(defaults)
        #expect(WatchDictationChoice.load(defaults) == choice)
        #expect(WatchDictationChoice.load(UserDefaults(suiteName: name + "-empty")!) == WatchDictationChoice())
    }

    @MainActor @Test func theStoreTakesItFromTheHandoffAndTheWatchsSettings() throws {
        let name = "watch-dictation-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = WatchStore(source: NoGatewayWatchConversationSource(), appState: .noGateway, defaults: defaults, live: { _ in
            NoGatewayWatchConversationSource()
        })
        store.take(WatchHandoff(current: nil, accounts: [], dictation: .hermes))
        #expect(store.dictation == .hermes)
        store.chooseDictation(.device)
        #expect(store.dictation == .device)
        let again = WatchStore(source: NoGatewayWatchConversationSource(), appState: .noGateway, defaults: defaults)
        #expect(again.dictation == .device)                     // the pick survives a relaunch
        again.take(WatchHandoff(current: nil, accounts: []))     // an older iPhone build sends no setting
        #expect(again.dictation == .device)
    }
}

@Suite("Watch silence detector") struct WatchSilenceDetectorTests {
    /// Feeds levels a tenth of a second apart; the events in order.
    private func run(_ levels: [Double], into detector: inout WatchSilenceDetector) -> [WatchDictationEvent] {
        levels.compactMap { detector.feed(decibels: $0, seconds: 0.1) }
    }

    private func isSpeech(_ event: WatchDictationEvent) -> Bool { if case .speech = event { true } else { false } }
    private func isWaiting(_ event: WatchDictationEvent) -> Bool { if case .waiting = event { true } else { false } }

    @Test func speechThenTwoSecondsOfQuietSends() {
        var detector = WatchSilenceDetector()
        var countdown = WatchSilenceCountdown()
        let quiet = Array(repeating: -55.0, count: 5), talk = Array(repeating: -22.0, count: 12)
        let events = run(quiet + talk + Array(repeating: -55.0, count: 20), into: &detector)
        #expect(events.prefix(5).allSatisfy(isWaiting))
        #expect(events.dropFirst(5).prefix(12).allSatisfy(isSpeech))
        for event in events { countdown.apply(event) }
        #expect(countdown.shouldSend)
        #expect(countdown.progress == 1)
    }

    @Test func aShortPauseBetweenWordsDoesNotSend() {
        var detector = WatchSilenceDetector()
        var countdown = WatchSilenceCountdown()
        let levels = [-55.0, -24, -24, -24] + Array(repeating: -55.0, count: 8) + [-25.0, -25]
        for event in run(levels, into: &detector) { countdown.apply(event) }
        #expect(!countdown.shouldSend)
        #expect(countdown.progress == 0)                        // the second word reset the countdown
    }

    @Test func steadyNoiseIsNotSpeechAndEndsAsNoSpeech() {
        var detector = WatchSilenceDetector()
        let events = run(Array(repeating: -38.0, count: 100), into: &detector)
        #expect(!events.contains(where: isSpeech))
        #expect(events.last == .noSpeech)
        #expect(events.count == 80)                             // 8 s, then nothing more
        #expect(detector.feed(decibels: -10, seconds: 0.1) == nil)
    }

    @Test func nothingCountsDownBeforeTheFirstWord() {
        var detector = WatchSilenceDetector()
        var countdown = WatchSilenceCountdown()
        for event in run(Array(repeating: -60.0, count: 40), into: &detector) { countdown.apply(event) }
        #expect(countdown.progress == 0)
        #expect(!detector.heardSpeech)
    }

    @Test func aRisingRoomIsFollowedSlowly() {
        var detector = WatchSilenceDetector()
        _ = run(Array(repeating: -60.0, count: 5), into: &detector)
        // A loud fan comes on: it reads as speech at first, then the quiet level catches up only at 2 dB a second.
        _ = run([-40.0], into: &detector)
        #expect(detector.floor == -60)
        let quietAgain = run(Array(repeating: -58.0, count: 10), into: &detector)
        #expect(quietAgain.allSatisfy { if case .silence = $0 { true } else { false } })
        #expect((detector.floor ?? 0) <= -58)
    }

    @Test func aSilentMicrophoneAndOddReadingsAreSafe() {
        var detector = WatchSilenceDetector()
        let events = run([-.infinity, .nan, -160, -160], into: &detector)
        #expect(events.allSatisfy(isWaiting))
        #expect(WatchSilenceDetector.level(-160) == 0)
        #expect(WatchSilenceDetector.level(-.infinity) == 0)
        #expect(WatchSilenceDetector.level(-30) == 0.5)
        #expect(WatchSilenceDetector.level(0) == 1)
        // Above the floor but below the speech minimum: a whisper of noise in a silent room isn't speech.
        #expect(detector.feed(decibels: -50, seconds: 0.1).map(isWaiting) == true)
        #expect(detector.feed(decibels: -30, seconds: 0.1).map(isSpeech) == true)
    }
}

@Suite("Watch Speech to Text wire") struct WatchSpeechWireTests {
    @Test func theRequestIsTheIPhonesJSONWithADataURL() throws {
        let audio = Data([0x00, 0x01, 0xfe, 0xff])
        let body = try WatchSpeechWire.body(audio: audio)
        let object = try #require(try JSONSerialization.jsonObject(with: body) as? [String: String])
        #expect(object == ["data_url": "data:audio/x-m4a;base64,AAH+/w==", "mime_type": "audio/x-m4a"])
        #expect(WatchSpeechWire.path == "/api/audio/transcribe")
        #expect(WatchSpeechWire.query(profile: "atlas") == [URLQueryItem(name: "profile", value: "atlas")])
        #expect(WatchSpeechWire.query(profile: "").isEmpty)
    }

    @Test func theRequestCarriesTheAccountsSignIn() throws {
        let account = WatchAccount(id: "a1", label: "Home", url: "https://hermes.example.com", bearer: "demo-token")
        let request = try #require(account.request(WatchSpeechWire.path, query: WatchSpeechWire.query(profile: "atlas"),
                                                   method: "POST", body: try WatchSpeechWire.body(audio: Data([1]))))
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://hermes.example.com/api/audio/transcribe?profile=atlas")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer demo-token")
    }

    private func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object) }

    private func failure(_ data: Data, _ status: Int) -> WatchDictationFailure? {
        do { _ = try WatchSpeechWire.transcript(data, status: status); return nil }
        catch { return error as? WatchDictationFailure }
    }

    @Test func wordsComeBackTrimmed() throws {
        let words = try WatchSpeechWire.transcript(json(["ok": true, "transcript": "  Add a picnic stop.\n", "provider": "local"]), status: 200)
        #expect(words == "Add a picnic stop.")
    }

    @Test func errorsReadAsOnTheIPhone() {
        #expect(failure(json(["ok": true, "transcript": "", "provider": "local"]), 200) == .noSpeech)
        #expect(failure(json(["detail": "STT is disabled in config.yaml (stt.enabled: false)."]), 400) == .speechToTextOff)
        #expect(failure(json(["ok": false, "error": "STT is disabled in config.yaml (stt.enabled: false)."]), 200) == .speechToTextOff)
        #expect(failure(json(["detail": "Not authenticated"]), 401) == .signInExpired)
        #expect(failure(Data("<html>Access</html>".utf8), 403) == .unreachable)   // a proxy, not Hermes
        #expect(failure(Data(), 502) == .unreachable)
        #expect(failure(json(["detail": "Audio payload is not valid base64."]), 400) == .failed("Audio payload is not valid base64."))
        #expect(failure(Data(), 413) == .failed("it’s too long for your gateway."))
        #expect(failure(Data("not json".utf8), 200) == .failed("your gateway’s answer wasn’t understood."))
        #expect(WatchDictationFailure.speechToTextOff.message.hasPrefix("Speech to Text is off on your gateway."))
        #expect(WatchDictationFailure.noSpeech.title == "No Speech Detected")
        #expect(WatchDictationFailure.microphoneOff.title == "Microphone Access Is Off")
        #expect(WatchDictationFailure.unreachable.title == "Voice Transcription Failed")
        #expect(WatchDictationFailure.recordingFailed("didn’t start.").title == "Voice Recording Failed")
    }

    @Test func theGatewaysSettingSaysWhetherSpeechToTextIsOn() {
        #expect(WatchSpeechWire.speechToTextEnabled(config: json(["stt": ["enabled": false]])) == false)
        #expect(WatchSpeechWire.speechToTextEnabled(config: json(["stt": ["enabled": true]])) == true)
        #expect(WatchSpeechWire.speechToTextEnabled(config: json(["tts": [:]])) == true)          // unknown counts as on
        #expect(WatchSpeechWire.speechToTextEnabled(config: Data("x".utf8)) == true)
    }
}

/// A recorder that hears what the test says.
@MainActor private final class ScriptedEngine: WatchDictationEngine {
    var prepareError: WatchDictationFailure?
    var script: [WatchDictationEvent]
    var result: Result<String, WatchDictationFailure>
    private(set) var stopped = 0
    init(_ events: [WatchDictationEvent], result: Result<String, WatchDictationFailure> = .success("Hello")) {
        self.script = events
        self.result = result
    }
    func prepare() async throws { if let prepareError { throw prepareError } }
    func events() -> AsyncStream<WatchDictationEvent> {
        AsyncStream { continuation in
            for event in script { continuation.yield(event) }
            continuation.finish()
        }
    }
    func transcribe() async throws -> String { try result.get() }
    func stop() { stopped += 1 }
}

@Suite("Watch dictation take") @MainActor struct WatchDictationTakeTests {
    private func settle(_ dictation: WatchDictation) async throws {
        for _ in 0..<50 where dictation.phase != .sent && dictation.phase != .cancelled {
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test func quietAfterSpeechSendsTheWordsOnce() async throws {
        let dictation = WatchDictation()
        var sent: [String] = []
        let engine = ScriptedEngine([.speech(0.6), .speech(0.9)] + Array(repeating: .silence(0.1), count: 20))
        dictation.start(engine: engine) { sent.append($0) }
        try await settle(dictation)
        #expect(sent == ["Hello"])
        #expect(dictation.phase == .sent)
        #expect(dictation.levels.suffix(2) == [0.6, 0.9])        // the waveform drew the real levels
        #expect(dictation.failure == nil)
    }

    @Test func noSpeechEndsWithItsMessage() async throws {
        let dictation = WatchDictation()
        var sent = 0
        let engine = ScriptedEngine([.waiting(0.1), .noSpeech])
        dictation.start(engine: engine) { _ in sent += 1 }
        try await settle(dictation)
        #expect(sent == 0)
        #expect(dictation.failure == .noSpeech)
        #expect(engine.stopped == 1)                              // the recording is deleted
    }

    @Test func aRefusedMicrophoneAndSpeechToTextOffSayWhy() async throws {
        for failure in [WatchDictationFailure.microphoneOff, .speechToTextOff] {
            let dictation = WatchDictation()
            let engine = ScriptedEngine([.speech(0.5)])
            engine.prepareError = failure
            dictation.start(engine: engine) { _ in Issue.record("sent") }
            try await settle(dictation)
            #expect(dictation.failure == failure)
            dictation.dismissFailure()
            #expect(dictation.failure == nil)
        }
    }

    @Test func aFailedTranscriptionSendsNothing() async throws {
        let dictation = WatchDictation()
        let engine = ScriptedEngine([.speech(0.5)] + Array(repeating: .silence(0.1), count: 20), result: .failure(.speechToTextOff))
        dictation.start(engine: engine) { _ in Issue.record("sent") }
        try await settle(dictation)
        #expect(dictation.failure == .speechToTextOff)
        #expect(dictation.phase == .cancelled)
    }
}
