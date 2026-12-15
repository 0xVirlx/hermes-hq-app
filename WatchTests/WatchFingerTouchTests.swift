import Foundation
import Testing
@testable import HermesWatch

@Suite("Carousel finger touch") struct WatchFingerTouchTests {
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
