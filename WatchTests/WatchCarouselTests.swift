import Foundation
import Testing
@testable import HermesWatch

@Suite("Watch bots carousel") struct WatchCarouselTests {
    @Test func restsOnItsFirstBotWithTheButtonsIn() {
        var carousel = WatchCarousel()
        #expect(carousel.phase == .settled && !carousel.showsSideButtons)   // nothing centred yet
        carousel.settle(on: "atlas")
        #expect(carousel.showsSideButtons && carousel.centered == "atlas")
    }

    @Test func scrollingTakesTheButtonsOutAndRestingBringsThemBack() {
        var carousel = WatchCarousel()
        carousel.settle(on: "atlas")
        carousel.scrollingBegan()
        #expect(carousel.phase == .scrolling && !carousel.showsSideButtons)
        let first = carousel.center(on: "nova"), again = carousel.center(on: "nova"), next = carousel.center(on: "scout")
        #expect(first)          // one click
        #expect(!again)         // the same bot: no second click
        #expect(next)
        #expect(!carousel.showsSideButtons)
        carousel.settle(on: "scout")
        #expect(carousel.showsSideButtons && carousel.centered == "scout")
    }

    @Test func openingNeedsARestAndIgnoresScrolling() {
        var carousel = WatchCarousel()
        carousel.settle(on: "nova")
        carousel.scrollingBegan()
        let whileMoving = carousel.open()
        #expect(whileMoving == nil && carousel.phase == .scrolling)
        carousel.settle(on: "scout")
        let opened = carousel.open()
        #expect(opened == "scout" && carousel.phase == .opening && !carousel.showsSideButtons)
        carousel.scrollingBegan()                       // a late scroll event does not undo the opening
        #expect(carousel.phase == .opening)
        let second = carousel.open()
        #expect(second == nil)
        carousel.settle(on: "scout")                    // Back: the carousel rests on the same bot
        #expect(carousel.phase == .settled && carousel.centered == "scout" && carousel.showsSideButtons)
    }

    @Test func centredBotIsTheNearestToTheMiddle() {
        let rows: [(id: String, midY: Double)] = [("a", 20), ("b", 130), ("c", 250)]
        #expect(WatchCarousel.centeredID(rows, viewportMid: 125) == "b")
        #expect(WatchCarousel.centeredID(rows, viewportMid: 0) == "a")
        #expect(WatchCarousel.centeredID(rows, viewportMid: 400) == "c")
        #expect(WatchCarousel.centeredID(rows, viewportMid: 75) == "a")   // a tie goes to the earlier bot
        #expect(WatchCarousel.centeredID([], viewportMid: 125) == nil)
    }

    @Test func falloffIsZeroAtTheCentreAndOneAtARowAway() {
        #expect(WatchCarousel.falloff(distance: 0, pitch: 120) == 0)
        #expect(WatchCarousel.falloff(distance: -60, pitch: 120) == 0.5)
        #expect(WatchCarousel.falloff(distance: 120, pitch: 120) == 1)
        #expect(WatchCarousel.falloff(distance: 500, pitch: 120) == 1)
        #expect(WatchCarousel.falloff(distance: 10, pitch: 0) == 0)
    }

    @Test func portraitLeavesRoomForTheSideButtons() {
        #expect(WatchCarousel.portraitSize(screenWidth: 205, button: 34) == 104)    // 49 mm: the full size
        #expect(WatchCarousel.portraitSize(screenWidth: 162, button: 30) == 162 - 2 * 40)  // 40 mm: smaller
    }

    @Test func settledPortraitIsBigAndClearsTheButtonRow() {
        // 49 mm: 205 x 251, the bar's buttons (34 pt) start at 251 - 4 - 34 = 213.
        let big = WatchCarousel.settledPortrait(screenWidth: 205, screenHeight: 251, buttonRowTop: 213, nameHeight: 18)
        #expect(big.diameter > 140 && big.diameter <= 205 - 16)
        #expect(big.centerY + big.diameter / 2 + 4 + 18 + 4 <= 213)        // portrait and name end above the buttons
        #expect(big.centerY - big.diameter / 2 >= 251 * 0.14 - 1)          // and start below the clock's row
        // 40 mm: 162 x 197, buttons of 30 pt start at 163.
        let small = WatchCarousel.settledPortrait(screenWidth: 162, screenHeight: 197, buttonRowTop: 163, nameHeight: 18)
        #expect(small.diameter > 100)
        #expect(small.centerY + small.diameter / 2 + 4 + 18 + 4 <= 163)
        // Bigger than the moving portrait (82 pt on 40 mm), so the neighbours are pushed off the screen.
        #expect(small.diameter > WatchCarousel.portraitSize(screenWidth: 162, button: 30) + 20)
        // Two lines under the name (All Gateways Together) leave less room; a tiny screen never goes negative.
        let two = WatchCarousel.settledPortrait(screenWidth: 205, screenHeight: 251, buttonRowTop: 213, nameHeight: 30)
        #expect(two.diameter == big.diameter - 12)
        #expect(WatchCarousel.settledPortrait(screenWidth: 100, screenHeight: 50, buttonRowTop: 10, nameHeight: 30).diameter == 0)
    }

    @Test func theCarouselOwnsTheCrownOnlyWhileItIsTheTopScreen() {
        #expect(WatchCarousel.ownsCrown(entry: .list, pathIsEmpty: true))
        #expect(!WatchCarousel.ownsCrown(entry: .list, pathIsEmpty: false))      // Settings is pushed over it
        for entry in [WatchChatEntry.mounting, .entering, .open, .leaving] {     // a chat on it, or flying back to it
            #expect(!WatchCarousel.ownsCrown(entry: entry, pathIsEmpty: true))
        }
    }
}
