import Foundation
import Testing
@testable import HermesWatch

@Suite("Watch chat controls while scrolling") struct WatchChromeVisibilityTests {
    @Test func opensShownAtTheEnd() {
        let chrome = WatchChromeVisibility()
        #expect(chrome.phase == .shown && chrome.barsVisible && !chrome.arrowVisible)
    }

    @Test func scrollingUpHidesTheBarsAndTheArrowWaitsForThem() {
        var chrome = WatchChromeVisibility()
        chrome.scrolledUp()
        #expect(chrome.phase == .hiding && !chrome.barsVisible && !chrome.arrowVisible)
        // Scrolling back down (or a tap) while the bar is still leaving must not bring the arrow in on top of it.
        chrome.scrolledDown(); chrome.tapped()
        #expect(chrome.phase == .hiding)
        chrome.settled(atBottom: false)
        #expect(chrome.phase == .hidden)
    }

    @Test func scrollingDownOrTappingBringsTheArrowAndTappingAgainTakesItAway() {
        var chrome = WatchChromeVisibility()
        chrome.scrolledUp(); chrome.settled(atBottom: false)
        chrome.scrolledDown()
        #expect(chrome.phase == .arrow && chrome.arrowVisible && !chrome.barsVisible)
        chrome.tapped()
        #expect(chrome.phase == .hidden)
        chrome.tapped()
        #expect(chrome.phase == .arrow)
        chrome.scrolledUp()
        #expect(chrome.phase == .hidden)
    }

    @Test func theArrowLeavesBeforeTheBarReturns() {
        var chrome = WatchChromeVisibility()
        chrome.scrolledUp(); chrome.settled(atBottom: false); chrome.scrolledDown()
        chrome.reachedBottom()
        #expect(chrome.phase == .arrowLeaving)
        #expect(!chrome.arrowVisible && !chrome.barsVisible)   // neither on screen in this phase
        chrome.settled(atBottom: true)
        #expect(chrome.phase == .shown && chrome.barsVisible && !chrome.arrowVisible)
    }

    @Test func reachingTheEndWithoutTheArrowBringsTheBarsBack() {
        var chrome = WatchChromeVisibility()
        chrome.scrolledUp(); chrome.settled(atBottom: false)
        chrome.reachedBottom()
        #expect(chrome.phase == .shown)
    }

    @Test func endReachedWhileHidingSettlesIntoShown() {
        var chrome = WatchChromeVisibility()
        chrome.scrolledUp()
        chrome.reachedBottom()
        #expect(chrome.phase == .hiding)
        chrome.settled(atBottom: true)
        #expect(chrome.phase == .shown)
    }

    @Test func barAndArrowAreNeverVisibleTogether() {
        var chrome = WatchChromeVisibility()
        let events: [(inout WatchChromeVisibility) -> Void] = [
            { $0.scrolledUp() }, { $0.scrolledDown() }, { $0.tapped() }, { $0.reachedBottom() },
            { $0.settled(atBottom: false) }, { $0.settled(atBottom: true) },
            { $0.setLocked(true) }, { $0.setLocked(false) },
        ]
        var seed: UInt64 = 7
        for _ in 0..<5000 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            events[Int(seed >> 33) % events.count](&chrome)
            #expect(!(chrome.barsVisible && chrome.arrowVisible))
        }
    }

    @Test func dictationAndSheetsKeepTheControlsInPlace() {
        var chrome = WatchChromeVisibility()
        chrome.setLocked(true)
        chrome.scrolledUp(); chrome.tapped(); chrome.scrolledDown()
        #expect(chrome.phase == .shown)
        chrome.setLocked(false)
        chrome.scrolledUp()
        #expect(chrome.phase == .hiding)
    }

    @Test func startingDictationBringsHiddenControlsBack() {
        var chrome = WatchChromeVisibility()
        chrome.scrolledUp(); chrome.settled(atBottom: false)
        chrome.setLocked(true)
        #expect(chrome.phase == .shown)
        var withArrow = WatchChromeVisibility()
        withArrow.scrolledUp(); withArrow.settled(atBottom: false); withArrow.scrolledDown()
        withArrow.setLocked(true)
        #expect(withArrow.phase == .arrowLeaving)
        withArrow.settled(atBottom: false)
        #expect(withArrow.phase == .shown)
    }
}

@Suite("Watch scroll direction") struct WatchScrollDirectionTests {
    @Test func reportsADirectionOncePerRunAfterTheThreshold() {
        var detector = WatchScrollDirectionDetector(threshold: 8)
        #expect(detector.feed(100) == nil)
        #expect(detector.feed(97) == nil)
        #expect(detector.feed(93) == nil)
        #expect(detector.feed(91) == .up)       // 9 pt up in total
        #expect(detector.feed(80) == nil)       // the same run: not again
    }

    @Test func smallDriftIsIgnored() {
        var detector = WatchScrollDirectionDetector(threshold: 8)
        _ = detector.feed(100)
        for offset in [102.0, 99, 103, 98, 104, 100] { #expect(detector.feed(offset) == nil) }
    }

    @Test func turningAroundStartsANewRun() {
        var detector = WatchScrollDirectionDetector(threshold: 8)
        _ = detector.feed(100)
        #expect(detector.feed(90) == .up)
        #expect(detector.feed(94) == nil)       // 4 pt back down: below the threshold
        #expect(detector.feed(99) == .down)     // 9 pt down in the new run
    }

    @Test func resetForgetsTheRun() {
        var detector = WatchScrollDirectionDetector(threshold: 8)
        _ = detector.feed(100); _ = detector.feed(95)
        detector.reset()
        #expect(detector.feed(40) == nil)       // the jump after a reset is not a scroll
        #expect(detector.feed(30) == .up)
    }
}
