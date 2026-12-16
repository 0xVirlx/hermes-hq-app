import Foundation
import Testing
@testable import HermesWatch

@Suite("Carousel finger touch") struct WatchFingerTouchTests {
    @Test func touchKeepsTheOriginalCentreEvenIfTheSnapEndsBeforeLift() {
        var touch = WatchRowTouch()
        let now = Date(timeIntervalSince1970: 1000)
        touch.scrollPhaseChanged(moving: true, at: now)
        touch.began(at: now, row: "ivy")
        touch.scrollPhaseChanged(moving: false, at: now)
        touch.began(at: now, distance: 1, row: "wren")
        let tap = touch.endedAsStoppingTap(distance: 1)
        #expect(tap && touch.row == "ivy")
        let again = touch.endedAsStoppingTap(distance: 1)
        #expect(!again)
    }

    @Test func aCancelledTouchDoesNotCarryOverToTheNextTap() {
        var touch = WatchRowTouch()
        let now = Date(timeIntervalSince1970: 1000)
        touch.scrollPhaseChanged(moving: true, at: now)
        touch.began(at: now, distance: 80, row: "ivy")
        touch.cancel()
        touch.began(at: now, row: "wren")
        let tap = touch.endedAsStoppingTap(distance: 0)
        #expect(tap && touch.row == "wren")
    }

    @Test func reFlickProjectsFromTheOriginalCentreAndStaysInsideTheRoster() {
        var touch = WatchRowTouch()
        let now = Date(timeIntervalSince1970: 1000)
        touch.scrollPhaseChanged(moving: true, at: now)
        touch.began(at: now, row: "ivy")
        let rows = ["otto", "ivy", "wren", WatchCarousel.settingsID]
        func target(_ dx: Double, _ dy: Double, _ projected: Double, in order: [String]) -> String? {
            touch.flickTarget(in: order, pitch: 110, translation: CGSize(width: dx, height: dy),
                              predicted: CGSize(width: dx, height: projected))
        }
        #expect(target(0, -50, -100, in: rows) == "wren")
        #expect(target(0, -60, -900, in: rows) == WatchCarousel.settingsID)
        #expect(target(0, 60, 900, in: rows) == "otto")
        #expect(target(75, 12, 100, in: rows) == nil)
        #expect(target(0, 2, 100, in: rows) == nil)
        #expect(target(0, 60, 110, in: ["wren"]) == nil)
    }

    @Test func aDragReturningToItsStartDoesNotOpenTheCentredBot() {
        var touch = WatchRowTouch()
        let now = Date(timeIntervalSince1970: 1000)
        touch.scrollPhaseChanged(moving: true, at: now)
        touch.began(at: now, distance: 0)
        touch.began(at: now, distance: 80)
        touch.began(at: now, distance: 1)
        let tap = touch.endedAsStoppingTap(distance: 1)
        #expect(!tap)
    }

    @Test func aStoppingTapAfterADragStillCountsExactlyOnce() {
        var touch = WatchRowTouch()
        let now = Date(timeIntervalSince1970: 1000)
        touch.scrollPhaseChanged(moving: true, at: now)
        touch.began(at: now, distance: 80)
        _ = touch.endedAsStoppingTap(distance: 80)
        touch.began(at: now, distance: 0)
        let tap = touch.endedAsStoppingTap(distance: 1)
        #expect(tap)
        let first = touch.acceptsTap(at: now)
        let twin = touch.acceptsTap(at: now.addingTimeInterval(0.01))
        #expect(first && !twin)
    }
}
