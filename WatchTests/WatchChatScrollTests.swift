import Foundation
import SwiftUI
import Testing
@testable import HermesWatch

// The chat's scrolling, finger first (#1149 scroll). Made-up numbers.

@Suite("Watch chat scroll: the finger wins") struct WatchChatScrollTests {
    private func sample(y: CGFloat, content: CGFloat, viewport: CGFloat = 251) -> WatchScrollSample {
        WatchScrollSample(y: y, remaining: content - y - viewport, contentHeight: content, viewport: viewport)
    }

    // MARK: the ask for the end

    @Test func aTouchDropsTheAskForTheEndAtOnce() {
        var follow = WatchEndFollow()
        follow.ask()
        #expect(follow.asked)
        follow.touch(true)
        #expect(!follow.asked)
        #expect(follow.touching)
    }

    @Test func noAskIsTakenWhileAFingerIsDownOrTheContentCoasts() {
        var follow = WatchEndFollow()
        follow.touch(true)
        follow.ask()   // a reply growing, a card turning into a receipt: not now
        #expect(!follow.asked)
        follow.touch(false)
        follow.ask()
        #expect(follow.asked)
    }

    @Test func aChangedLayoutDoesNotAskForAnotherScrollWhileTouched() {
        var follow = WatchEndFollow()
        follow.ask()
        let old = sample(y: 4_000, content: 4_300)
        let grew = sample(y: 4_000, content: 25_800)   // rows took their real heights
        let again = follow.step(old: old, new: grew, hasMessages: true, olderPageWaiting: false, animating: false)
        #expect(again == .scrollAgain)
        follow.touch(true)
        follow.ask()
        let touched = follow.step(old: old, new: grew, hasMessages: true, olderPageWaiting: false, animating: false)
        #expect(touched == .wait)
    }

    // MARK: swipe back

    private func feed(_ intent: inout WatchBackSwipe.Intent, width: Double, height: Double, scrolling: Bool) -> Bool {
        intent.feed(width: width, height: height, scrolling: scrolling)
    }

    @Test func aTouchThatStartsClearlyHorizontalToTheRightIsASwipe() {
        var intent = WatchBackSwipe.Intent()
        #expect(!feed(&intent, width: 10, height: 1, scrolling: false))   // under the gesture's minimum: undecided
        #expect(feed(&intent, width: 26, height: 4, scrolling: false))
        #expect(feed(&intent, width: 90, height: 60, scrolling: false))   // decided once: it stays one
        #expect(intent.verdict == .back)
    }

    @Test func aVerticalOrDiagonalTouchIsNeverASwipeNotEvenWhenItDriftsSideways() {
        var down = WatchBackSwipe.Intent()
        #expect(!feed(&down, width: 3, height: 30, scrolling: false))
        #expect(!feed(&down, width: 120, height: 30, scrolling: false))   // later 4:1, still not one
        var diagonal = WatchBackSwipe.Intent()
        #expect(!feed(&diagonal, width: 26, height: 14, scrolling: false))   // under 2:1
        #expect(!feed(&diagonal, width: 100, height: 14, scrolling: false))
    }

    @Test func aSwipeToTheLeftIsNotOne() {
        var intent = WatchBackSwipe.Intent()
        #expect(!feed(&intent, width: -40, height: 2, scrolling: false))
    }

    @Test func aTouchTheScrollViewHasTakenIsNeverASwipe() {
        var intent = WatchBackSwipe.Intent()
        #expect(!feed(&intent, width: 30, height: 2, scrolling: true))
        #expect(!feed(&intent, width: 60, height: 2, scrolling: false))
    }

    @Test func eachTouchIsDecidedOnItsOwn() {
        var intent = WatchBackSwipe.Intent()
        _ = feed(&intent, width: 2, height: 40, scrolling: false)
        intent.reset()
        #expect(intent.verdict == .undecided)
        #expect(feed(&intent, width: 30, height: 3, scrolling: false))
    }

    // MARK: stable complete bubbles

    @MainActor @Test func bubbleEqualityIncludesAllVisibleMessageFieldsAndRouting() {
        let host = WatchRichHost()
        let message = WatchMessage(id: "row-1", isUser: false, text: "A reply")
        let chat = WatchOpenTarget(gateway: "account-a", profile: "otto", session: nil, row: nil)
        func bubble(_ value: WatchMessage, speaker: String = "Otto", target: WatchOpenTarget? = nil,
                    presenter: WatchRichHost? = nil) -> WatchStableBubble<EmptyView> {
            WatchStableBubble(message: value, speaker: speaker, chat: target ?? chat, host: presenter ?? host) { EmptyView() }
        }
        let original = bubble(message)
        #expect(original == bubble(message))
        var edited = message; edited.text = "Changed"
        #expect(original != bubble(edited))
        edited = message; edited.liveTail = "Still arriving"
        #expect(original != bubble(edited))
        edited = message; edited.attachments = [.file("notes.txt")]
        #expect(original != bubble(edited))
        edited = message; edited.threadID = "thread-1"; edited.replies = 2
        #expect(original != bubble(edited))
        #expect(original != bubble(message, speaker: "Wren"))
        #expect(original != bubble(message, target: WatchOpenTarget(gateway: "account-b", profile: "otto", session: nil, row: nil)))
        #expect(original != bubble(message, presenter: WatchRichHost()))
    }

    // MARK: rows' heights

    @Test func aSwapMovesTheOffsetByWhatTheContentGrewBy() {
        // 15 000 pt of parsed text came in above the person, who is 12 pt up from the end of a 4 365 pt chat.
        let target = WatchSwapHold.target(oldOffset: 4_022, newOffset: 4_022, oldHeight: 4_365, newHeight: 25_827,
                                          sinceSwap: 0.05, atEnd: false, following: false, touching: false, olderPageWaiting: false)
        #expect(target == CGFloat(4_022 + 21_462))
    }

    @Test func aSwapLeavesTheOffsetWhenThePersonIsAtTheEndOrAFingerIsDownOrTheEndIsAskedFor() {
        func hold(atEnd: Bool = false, following: Bool = false, touching: Bool = false, older: Bool = false, since: Double? = 0.05) -> CGFloat? {
            WatchSwapHold.target(oldOffset: 100, newOffset: 100, oldHeight: 1_000, newHeight: 2_000, sinceSwap: since,
                                 atEnd: atEnd, following: following, touching: touching, olderPageWaiting: older)
        }
        #expect(hold() == CGFloat(1_100))
        #expect(hold(atEnd: true) == nil)       // the bottom anchor keeps the end
        #expect(hold(following: true) == nil)   // the ask for the end scrolls
        #expect(hold(touching: true) == nil)    // the finger wins
        #expect(hold(older: true) == nil)       // `holdOlderPage` keeps that
        #expect(hold(since: 5) == nil)          // growth that is not a swap's (a reply at the end, a card)
        #expect(hold(since: nil) == nil)
    }

    @Test func aSwapAlreadyKeptInPlaceByTheScrollViewIsNotMovedAgain() {
        let target = WatchSwapHold.target(oldOffset: 100, newOffset: 1_100, oldHeight: 1_000, newHeight: 2_000,
                                          sinceSwap: 0.05, atEnd: false, following: false, touching: false, olderPageWaiting: false)
        #expect(target == nil)
    }
}

@MainActor @Suite("Watch chat scroll: what waits for the finger") struct WatchChatScrollGateTests {
    @Test func aSwapWaitsWhileTheScrollViewIsTouchedAndGoesWhenItIsReleased() async {
        let gate = WatchScrollGate()
        gate.setBusy(true)
        var swapped = false
        let task = Task { await gate.untilIdle(); swapped = true }
        try? await Task.sleep(for: .milliseconds(40))
        #expect(!swapped)
        gate.setBusy(false)
        await task.value
        #expect(swapped)
    }

    @Test func oneSwapIsBlamedForOneHeightChange() {
        let gate = WatchScrollGate()
        #expect(gate.takeSwap() == nil)
        gate.noteSwap(now: 100)
        #expect(abs((gate.takeSwap(now: 100.8) ?? -1) - 0.8) < 1e-6)   // the layout of a swap can arrive late on a watch
        #expect(gate.takeSwap(now: 101) == nil)
    }

    @Test func aSwapGoesAtOnceWhenNothingTouchesTheScrollView() async {
        let gate = WatchScrollGate()
        await gate.untilIdle()
        #expect(!gate.busy)
    }

    @Test func everySwapWaitingIsReleasedTogether() async {
        let gate = WatchScrollGate()
        gate.setBusy(true)
        let tasks = (0..<5).map { _ in Task { await gate.untilIdle() } }
        gate.setBusy(false)
        for task in tasks { await task.value }
        #expect(!gate.busy)
    }

    @Test func theBarsSlideReportsOnceNotOncePerFrame() async {
        let reports = WatchLandingReports(quiet: .milliseconds(30))
        var told: [CGRect] = []
        // The slide of the bottom bar: 18 frames of a face moving down 90 pt.
        for frame in 0..<18 {
            reports.later(.face, CGRect(x: 85, y: 200 + CGFloat(frame) * 5, width: 34, height: 34)) { _, rect in told.append(rect) }
            try? await Task.sleep(for: .milliseconds(2))
        }
        #expect(told.isEmpty)   // still moving
        try? await Task.sleep(for: .milliseconds(120))
        #expect(told.count == 1)
        #expect(told.first?.minY == CGFloat(200 + 17 * 5))
    }

    @Test func aReportWhileTheChatFliesGoesAtOnceAndEndsAWaitingOne() async {
        let reports = WatchLandingReports(quiet: .milliseconds(30))
        var told: [CGRect] = []
        reports.later(.face, CGRect(x: 1, y: 1, width: 34, height: 34)) { _, rect in told.append(rect) }
        reports.direct(.face, CGRect(x: 2, y: 2, width: 34, height: 34)) { _, rect in told.append(rect) }
        #expect(told.count == 1)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(told.count == 1)
        #expect(told.first?.minX == CGFloat(2))
    }

    @Test func aFrameThatDidNotMoveIsNotToldAgain() async {
        let reports = WatchLandingReports(quiet: .milliseconds(10))
        var told = 0
        let rect = CGRect(x: 10, y: 20, width: 34, height: 34)
        reports.direct(.keyboard, rect) { _, _ in told += 1 }
        reports.later(.keyboard, rect.offsetBy(dx: 0.2, dy: 0)) { _, _ in told += 1 }
        try? await Task.sleep(for: .milliseconds(60))
        #expect(told == 1)
    }
}
