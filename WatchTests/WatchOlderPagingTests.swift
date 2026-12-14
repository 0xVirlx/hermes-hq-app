import Foundation
import Testing
@testable import HermesWatch

// When the watch chat reads the next older page: one per reach of the top. Made-up data only.

@Suite("Watch older pages") struct WatchOlderPagingTests {
    @Test func reachingTheTopAsksOnce() {
        var paging = WatchOlderPaging()
        #expect(paging.topChanged(true, settled: true, more: true, waiting: false))
        // The page is on its way: the status is not `.more`, nothing more is asked.
        #expect(!paging.topChanged(true, settled: true, more: false, waiting: true))
    }

    @Test func aPageArrivingOverTheTopAsksForNoOtherPage() {
        var paging = WatchOlderPaging()
        #expect(paging.topChanged(true, settled: true, more: true, waiting: false))
        paging.requested()
        // The page's rows are in, the status is `.more` again and the view still shows the top (the cascade).
        #expect(!paging.statusChanged(more: true, settled: true, waiting: false))
        paging.pageEnded()
        #expect(!paging.statusChanged(more: true, settled: true, waiting: false))
        // A second look at the same top (the scroll view says it again) asks for nothing either.
        #expect(!paging.topChanged(true, settled: true, more: true, waiting: false))
    }

    @Test func leavingTheTopAndReachingItAgainAsksForTheNextPage() {
        var paging = WatchOlderPaging()
        #expect(paging.topChanged(true, settled: true, more: true, waiting: false))
        paging.requested()
        // The page is held in place: the top is out of view while the read still counts as under way …
        #expect(!paging.topChanged(false, settled: true, more: false, waiting: true))
        paging.pageEnded()
        // … and the person scrolls back up.
        #expect(paging.topChanged(true, settled: true, more: true, waiting: false))
    }

    @Test func aTopThatStayedInViewIsRearmedByLeavingIt() {
        var paging = WatchOlderPaging()
        #expect(paging.topChanged(true, settled: true, more: true, waiting: false))
        paging.requested()
        paging.pageEnded()                                  // still at the top: not armed
        #expect(!paging.statusChanged(more: true, settled: true, waiting: false))
        #expect(!paging.topChanged(false, settled: true, more: true, waiting: false))   // scrolled down a little
        #expect(paging.topChanged(true, settled: true, more: true, waiting: false))     // and up again
    }

    @Test func theTopReachedBeforeTheChatSettledIsReadWhenThePageComes() {
        var paging = WatchOlderPaging()
        // The top is in view while the first page is still loading (the status is not `.more`, the chat not settled).
        #expect(!paging.topChanged(true, settled: false, more: false, waiting: false))
        #expect(!paging.statusChanged(more: true, settled: false, waiting: false))
        #expect(paging.statusChanged(more: true, settled: true, waiting: false))
        #expect(!paging.statusChanged(more: true, settled: true, waiting: false))      // once
    }

    @Test func contentShorterThanTheScreenReadsPagesUntilItFillsIt() {
        var paging = WatchOlderPaging()
        #expect(paging.layoutChanged(fits: true, settled: true, more: true, waiting: false))
        paging.requested()
        #expect(!paging.layoutChanged(fits: true, settled: true, more: true, waiting: true))     // under way
        #expect(paging.layoutChanged(fits: true, settled: true, more: true, waiting: false))     // still short: the next
        paging.requested()
        #expect(!paging.layoutChanged(fits: false, settled: true, more: true, waiting: false))   // it fills the screen
        #expect(!paging.layoutChanged(fits: true, settled: false, more: true, waiting: false))   // not placed yet
        #expect(!paging.layoutChanged(fits: true, settled: true, more: false, waiting: false))   // nothing older
    }

    @Test func theLoadEarlierButtonCountsAsARead() {
        var paging = WatchOlderPaging()
        paging.requested()                                  // the button
        paging.pageEnded()                                  // the page is in, the top is out of view
        #expect(paging.topChanged(true, settled: true, more: true, waiting: false))
    }
}
