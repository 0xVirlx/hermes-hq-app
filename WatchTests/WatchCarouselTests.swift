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
}
