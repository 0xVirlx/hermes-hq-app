#if DEBUG && targetEnvironment(macCatalyst)
// [all-gateways] Phase 1a (spec 3x-all-gateways §5): opening a chat on another gateway makes the tab controller set its
// places again (`MainTabController.refreshToolTabsForFocusedGateway`). The Mac sidebar must not be made again for
// that, nor glide its bots while the focus settles; it is made again only when the places look different.

import Testing
import UIKit
@testable import HermesHQNative

@MainActor
@Suite(.serialized)
struct AllGatewaysSidebarTests {
    @Test func aGatewayFocusSetsThePlacesAgainWithoutRebuildingTheSidebar() {
        let tabs = MainTabController(services: FakeAppServices()) { _ in UIViewController() }
        let sidebar = MacSidebar(tabs: tabs)
        sidebar.rebuild()
        let before = tabs.placedTabs.map { ObjectIdentifier($0) }
        let rebuilds = MacSidebar.debugRebuilds

        // The focus hop's own path: new page controllers, the same places.
        tabs.refreshToolTabsForFocusedGateway()
        sidebar.placesChanged()
        #expect(MacSidebar.debugRebuilds == rebuilds, "the same places: the rows stay, pointed at their new controllers")
        sidebar.placesChanged()
        #expect(MacSidebar.debugRebuilds == rebuilds)
        #expect(tabs.placedTabs.count == before.count)
    }

    @Test func placesThatLookDifferentStillRebuildTheSidebar() {
        let tabs = MainTabController(services: FakeAppServices()) { _ in UIViewController() }
        let sidebar = MacSidebar(tabs: tabs)
        sidebar.rebuild()
        let rebuilds = MacSidebar.debugRebuilds
        guard let first = tabs.placedTabs.first else {
            Issue.record("the tab controller placed nothing")
            return
        }
        let title = first.tabBarItem.title
        defer { first.tabBarItem.title = title }
        first.tabBarItem.title = (title ?? "") + " renamed"
        sidebar.placesChanged()
        #expect(MacSidebar.debugRebuilds == rebuilds + 1, "a place named differently is drawn again")
    }

    @Test func aGatewayFocusHoldsTheBotsGlideAndDoesntRebuild() {
        let tabs = MainTabController(services: FakeAppServices()) { _ in UIViewController() }
        let sidebar = MacSidebar(tabs: tabs)
        sidebar.rebuild()
        let rebuilds = MacSidebar.debugRebuilds
        #expect(!sidebar.glidesHeldForFocus)
        sidebar.gatewayFocusChanged()
        #expect(sidebar.glidesHeldForFocus, "the new gateway's rows arrive without a glide")
        #expect(MacSidebar.debugRebuilds == rebuilds)
    }
}
#endif
