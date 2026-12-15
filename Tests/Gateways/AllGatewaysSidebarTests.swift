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

    @Test(arguments: [false, true], ["quick-actions", "tasks"])
    func toolsClickAfterGatewayFocusReplacesTheOpenBotChat(otherGateway: Bool, page: String) async throws {
        let wasOn = AllGatewaysMode.isOn
        defer { AllGatewaysMode.isOn = wasOn }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = try #require(scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first)
        let root = window.rootViewController
        let tabs = AllGatewaysDemo.install(in: window, openInitialChat: false)
        defer { window.rootViewController = root }
        let model = try #require(tabs.services as? AppModel)
        let split = try #require(tabs.split)
        let first = try #require(model.account)
        let second = try #require(model.signIn.store.accounts.first(where: { $0.label == "Home Server" }))
        split.setDebugSize(width: 1366, height: 1024)
        defer { split.setDebugSize(width: nil, height: nil) }
        // Wait for the in-memory roster, without scheduling the tour's delayed chat open.
        for _ in 0..<100 {
            if !model.bots.isEmpty { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let initialBot = try #require(model.bots.first)
        tabs.sessionsViewController.openChat(model: model.chat(for: initialBot))
        try #require(tabs.chatOnShow != nil)
        #expect(split.isDouble)
        #expect(model.isAllGatewaysActive)
        let tag = PagesTabs.placeTag(page)
        weak var oldPlace = tabs.placedTab(tagged: tag)
        try #require(oldPlace != nil)
        let rebuilds = MacSidebar.debugRebuilds
        // Open a bot on the other gateway, and optionally return to the original
        // focused gateway: both leave the sidebar's existing row actions in place.
        let targets = otherGateway ? [second] : [second, first]
        for account in targets {
            var opened = false
            model.focusGatewayForUnifiedOpen(accountId: account.id, from: tabs) {
                if let bot = model.bots.first {
                    tabs.sessionsViewController.openChat(model: model.chat(for: bot))
                    opened = true
                }
            }
            for _ in 0..<100 {
                if opened { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            try #require(opened, "the fixture's focus hop must actually open a bot")
            #expect(model.account?.id == account.id)
        }
        let place = try #require(tabs.placedTab(tagged: tag))
        #expect(place !== oldPlace)
        #expect(MacSidebar.debugRebuilds == rebuilds)
        let index = try #require(tabs.placedTabs.firstIndex(where: { $0 === place }))
        let sessions = try #require(tabs.controller(for: .sessions))
        for alreadySelected in [false, true] {
            tabs.show(alreadySelected ? place : sessions)
            let bot = try #require(model.bots.first)
            tabs.sessionsViewController.openChat(model: model.chat(for: bot))
            let chat = try #require(tabs.chatOnShow)
            split.macSidebar.debugClick(index)
            #expect(tabs.selectedViewController === place)
            #expect(tabs.chatOnShow == nil)
            #expect(split.detail.viewControllers.contains(where: { $0 === chat }) == false)
        }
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
