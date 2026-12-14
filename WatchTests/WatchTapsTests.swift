import Foundation
import Testing
@testable import HermesWatch

// #1149 v9: the build line in Settings, a tap on the carousel's row right after the snap, and the Bots View choice that
// has to survive a crash. Made-up ids only.

@Suite("Watch build line") struct WatchBuildInfoTests {
    @Test func versionAndBuildAreOneLine() {
        #expect(WatchBuildInfo.line(short: "1.0.8", build: "202612141454") == "Version 1.0.8 (202612141454)")
    }

    @Test func missingOrBlankPartsAreLeftOut() {
        #expect(WatchBuildInfo.line(short: "1.0.8", build: nil) == "Version 1.0.8")
        #expect(WatchBuildInfo.line(short: " ", build: "7") == "Build 7")
        #expect(WatchBuildInfo.line(short: nil, build: "") == nil)
        #expect(WatchBuildInfo.line(short: "\n", build: nil) == nil)
    }
}

@Suite("Watch carousel row tap") struct WatchCarouselRowTapTests {
    private let pitch = 130.0

    @Test func aRestingCentredRowOpensAnotherScrollsThere() {
        var carousel = WatchCarousel()
        carousel.settle(on: "otto")
        #expect(carousel.rowTap(isCentered: true, offset: 0, pitch: pitch) == .open)
        #expect(carousel.rowTap(isCentered: false, offset: pitch, pitch: pitch) == .scrollTo)
    }

    @Test func theCentredRowOpensInTheLastStretchOfTheSnap() {
        // After a crown stop the list is still `.scrolling` for a moment, the row within a few points of the middle.
        var carousel = WatchCarousel()
        carousel.settle(on: WatchCarousel.settingsID)
        carousel.scrollingBegan()
        #expect(carousel.phase == .scrolling)
        #expect(carousel.rowTap(isCentered: true, offset: 3, pitch: pitch) == .open)
        #expect(carousel.rowTap(isCentered: true, offset: -0.4 * pitch, pitch: pitch) == .open)
    }

    @Test func aRowStillFarFromTheMiddleOrNotCentredOnlyScrolls() {
        var carousel = WatchCarousel()
        carousel.settle(on: "otto")
        carousel.scrollingBegan()
        #expect(carousel.rowTap(isCentered: true, offset: 0.41 * pitch, pitch: pitch) == .scrollTo)
        #expect(carousel.rowTap(isCentered: false, offset: 2, pitch: pitch) == .scrollTo)
        #expect(carousel.rowTap(isCentered: true, offset: nil, pitch: pitch) == .scrollTo)
        #expect(carousel.rowTap(isCentered: true, offset: 0, pitch: 0) == .scrollTo)
    }

    @Test func nothingWhileAChatIsOpening() {
        var carousel = WatchCarousel()
        carousel.settle(on: "otto")
        _ = carousel.open()
        #expect(carousel.phase == .opening)
        #expect(carousel.rowTap(isCentered: true, offset: 0, pitch: pitch) == .ignore)
    }
}

@Suite("Watch Bots View survives a crash") struct WatchBotsViewDurabilityTests {
    private func defaults() -> UserDefaults { UserDefaults(suiteName: "WatchTaps-\(UUID().uuidString)")! }

    @Test func theChoiceIsAlsoKeptUnderItsOwnKey() {
        let defaults = defaults()
        var local = WatchLocalSettings()
        local.botsView = .list
        local.save(defaults)
        #expect(defaults.string(forKey: WatchLocalSettings.botsViewKey) == "list")
        local.botsView = .carousel
        local.save(defaults)
        #expect(defaults.string(forKey: WatchLocalSettings.botsViewKey) == "carousel")
        #expect(WatchLocalSettings.load(defaults).botsView == .carousel)
    }

    @Test func theOwnKeyWinsOverAnOlderOrUnreadableBlock() {
        let defaults = defaults()
        defaults.set(Data(#"{"botsView":"list","approvals":true}"#.utf8), forKey: WatchLocalSettings.defaultsKey)
        defaults.set("carousel", forKey: WatchLocalSettings.botsViewKey)
        let local = WatchLocalSettings.load(defaults)
        #expect(local.botsView == .carousel && local.approvals)             // the choice from the flat key, the rest from the block
        defaults.set(Data("not json".utf8), forKey: WatchLocalSettings.defaultsKey)
        defaults.set("list", forKey: WatchLocalSettings.botsViewKey)
        #expect(WatchLocalSettings.load(defaults).botsView == .list)        // an unreadable block no longer loses the choice
        defaults.set("grid", forKey: WatchLocalSettings.botsViewKey)
        #expect(WatchLocalSettings.load(defaults).botsView == .carousel)    // an unknown value is the default
    }

    @MainActor @Test func aHandoffNeverChangesTheChoice() {
        let defaults = defaults()
        let store = WatchStore(defaults: defaults)
        store.setBotsView(.list)
        store.take(WatchHandoff(current: nil, accounts: []))
        #expect(store.local.botsView == .list)
        #expect(WatchStore(defaults: defaults).local.botsView == .list)
    }
}

@Suite("Watch row touch") struct WatchRowTouchTests {
    private let t0 = Date(timeIntervalSince1970: 1_000)

    @Test func aTouchOnTheMovingListThatStaysPutIsATap() {
        var touch = WatchRowTouch()
        touch.scrollPhaseChanged(moving: true, at: t0)
        touch.began(at: t0.addingTimeInterval(0.1))
        touch.scrollPhaseChanged(moving: false, at: t0.addingTimeInterval(0.12))   // the touch stopped it
        let tap = touch.endedAsStoppingTap(distance: 2)
        #expect(tap)
    }

    @Test func aTouchRightAfterTheStopCountsALaterOneDoesNot() {
        var touch = WatchRowTouch()
        touch.scrollPhaseChanged(moving: true, at: t0)
        touch.scrollPhaseChanged(moving: false, at: t0.addingTimeInterval(1))
        touch.began(at: t0.addingTimeInterval(1.3))
        let first = touch.endedAsStoppingTap(distance: 0)
        touch.began(at: t0.addingTimeInterval(1.5))                                 // 0.5 s after the stop: an ordinary tap
        let second = touch.endedAsStoppingTap(distance: 0)
        #expect(first && !second)
    }

    @Test func aDragIsNotATap() {
        var touch = WatchRowTouch()
        touch.scrollPhaseChanged(moving: true, at: t0)
        touch.began(at: t0.addingTimeInterval(0.1))
        let tap = touch.endedAsStoppingTap(distance: 25)
        #expect(!tap)
    }

    @Test func twinTapsCountOnce() {
        var touch = WatchRowTouch()
        let a = touch.acceptsTap(at: t0), b = touch.acceptsTap(at: t0.addingTimeInterval(0.05)), c = touch.acceptsTap(at: t0.addingTimeInterval(0.5))
        #expect(a && !b && c)
    }
}
