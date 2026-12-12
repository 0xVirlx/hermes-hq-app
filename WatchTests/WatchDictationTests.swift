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
