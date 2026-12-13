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
        #expect(chrome.phase == .hiding)   // a tap while sliding out waits for the slide
        chrome.settled(atBottom: false)
        #expect(chrome.phase == .hidden)
    }

    @Test func scrollingDownBringsTheArrowAndScrollingUpTakesItAway() {
        var chrome = WatchChromeVisibility()
        chrome.scrolledUp(); chrome.settled(atBottom: false)
        chrome.scrolledDown()
        #expect(chrome.phase == .arrow && chrome.arrowVisible && !chrome.barsVisible)
        chrome.scrolledUp()
        #expect(chrome.phase == .hidden)
    }

    @Test func aTapWhileHiddenBringsBackAndTheBarTogether() {
        var chrome = WatchChromeVisibility()
        chrome.scrolledUp(); chrome.settled(atBottom: false)
        #expect(!chrome.backVisible && !chrome.barsVisible)
        chrome.tapped()
        #expect(chrome.phase == .shown)
        #expect(chrome.backVisible && chrome.barsVisible && !chrome.arrowVisible)
        // A second tap changes nothing; the next scroll up hides both again at once.
        chrome.tapped()
        #expect(chrome.phase == .shown)
        chrome.scrolledUp()
        #expect(!chrome.backVisible && !chrome.barsVisible)
    }

    @Test func aTapWhileTheArrowIsUpSendsItAwayThenBackAndTheBarReturn() {
        var chrome = WatchChromeVisibility()
        chrome.scrolledUp(); chrome.settled(atBottom: false); chrome.scrolledDown()
        chrome.tapped()
        #expect(chrome.phase == .arrowLeaving)
        #expect(!chrome.arrowVisible && !chrome.barsVisible)
        chrome.settled(atBottom: false)
        #expect(chrome.phase == .shown && chrome.backVisible && chrome.barsVisible)
    }

    @Test func backAndTheBarAreAlwaysTogether() {
        var chrome = WatchChromeVisibility()
        let events: [(inout WatchChromeVisibility) -> Void] = [
            { $0.scrolledUp() }, { $0.scrolledDown() }, { $0.tapped() }, { $0.reachedBottom() },
            { $0.settled(atBottom: false) }, { $0.setLocked(true) }, { $0.setLocked(false) },
        ]
        var seed: UInt64 = 11
        for _ in 0..<3000 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            events[Int(seed >> 33) % events.count](&chrome)
            #expect(chrome.backVisible == chrome.barsVisible)
        }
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

@Suite("Watch swipe to go back") struct WatchBackSwipeTests {
    @Test func aClearlyHorizontalMoveToTheRightIsBack() {
        #expect(WatchBackSwipe.isBack(width: 60, height: 5))
        #expect(WatchBackSwipe.isBack(width: 45, height: -20))   // just over 2:1
        #expect(WatchBackSwipe.isBack(width: 120, height: 59))
    }

    @Test func shortOrDiagonalOrVerticalOrLeftwardMovesAreNot() {
        #expect(!WatchBackSwipe.isBack(width: 40, height: 0))     // not past 40 pt
        #expect(!WatchBackSwipe.isBack(width: 30, height: 2))
        #expect(!WatchBackSwipe.isBack(width: 60, height: 40))    // diagonal
        #expect(!WatchBackSwipe.isBack(width: 60, height: 30))    // exactly 2:1 is not clearly horizontal
        #expect(!WatchBackSwipe.isBack(width: 8, height: 90))     // scrolling
        #expect(!WatchBackSwipe.isBack(width: -80, height: 0))    // to the left
    }

    /// v8: Back from a chat read upward (bar slid out, maybe the arrow up) brings the controls back before the flight.
    @Test func backBringsTheControlsBackFromAnyPhase() {
        var hidden = WatchChromeVisibility(); hidden.scrolledUp(); hidden.settled(atBottom: false)
        var arrow = hidden; arrow.scrolledDown()
        var hiding = WatchChromeVisibility(); hiding.scrolledUp()
        var leavingArrow = arrow; leavingArrow.tapped()
        for var chrome in [hidden, arrow, hiding, leavingArrow, WatchChromeVisibility()] {
            chrome.leaving()
            #expect(chrome.phase == .shown && chrome.barsVisible && !chrome.arrowVisible)
        }
    }

    /// v8: the bar slid out reports its face 90 pt lower; the carousel measures from where it rests, so its portrait
    /// after Back is the size it has with the bar in place (not grown into the buttons' room).
    @Test func theCarouselMeasuresFromTheBarAtRest() {
        let restingTop = 207.0, lift = 90.0
        #expect(WatchChromeVisibility.restingY(restingTop + lift, lift: lift) == restingTop)
        let shown = WatchCarousel.settledPortrait(screenWidth: 205, screenHeight: 251, headerBottom: 30, buttonRowTop: restingTop, nameHeight: 17)
        let measured = WatchCarousel.settledPortrait(screenWidth: 205, screenHeight: 251, headerBottom: 30,
                                                     buttonRowTop: WatchChromeVisibility.restingY(restingTop + lift, lift: lift), nameHeight: 17)
        let slidOut = WatchCarousel.settledPortrait(screenWidth: 205, screenHeight: 251, headerBottom: 30, buttonRowTop: restingTop + lift, nameHeight: 17)
        #expect(measured == shown)
        #expect(slidOut.diameter > shown.diameter)   // the v7 bug: the portrait grew into the room of the slid-out bar
    }
}

@Suite("Watch swipe back follows the finger") struct WatchBackSwipeDragTests {
    @Test func aHorizontalDragMovesTheChatRightAndPastAThirdItGoes() {
        var drag = WatchBackSwipe.Drag()
        drag.moved(width: 10, height: 30)                 // vertical: the transcript's
        #expect(drag.phase == .idle && drag.offset == 0 && !drag.revealsList)
        drag.moved(width: 50, height: 6)
        #expect(drag.phase == .tracking && drag.offset == 50 && drag.revealsList)
        drag.moved(width: -20, height: 6)                  // back past its place: stays at the edge
        #expect(drag.offset == 0 && drag.phase == .tracking)
        drag.moved(width: 90, height: 40)                  // once following, any direction of the finger is followed
        #expect(drag.offset == 90)
        let goes = drag.ended(width: 90, predictedWidth: 95, screenWidth: 205)
        #expect(goes && drag.phase == .finishing && drag.offset == 205)
        drag.settled()
        #expect(drag.phase == .idle && drag.offset == 0)
    }

    @Test func shortOfTheThresholdItSlidesBack() {
        var drag = WatchBackSwipe.Drag()
        drag.moved(width: 45, height: 0)
        let goes = drag.ended(width: 60, predictedWidth: 100, screenWidth: 205)
        #expect(!goes && drag.phase == .returning && drag.offset == 0 && drag.revealsList)
        drag.settled()
        #expect(!drag.revealsList)
    }

    @Test func aFlickGoesEvenShortOfTheThreshold() {
        var drag = WatchBackSwipe.Drag()
        drag.moved(width: 45, height: 0)
        let goes = drag.ended(width: 50, predictedWidth: 160, screenWidth: 205)   // heading past two thirds
        #expect(goes && drag.phase == .finishing)
    }

    @Test func aDragThatNeverFollowedDoesNothing() {
        var drag = WatchBackSwipe.Drag()
        let goes = drag.ended(width: 120, predictedWidth: 200, screenWidth: 205)
        #expect(!goes && drag.phase == .idle)
    }
}
