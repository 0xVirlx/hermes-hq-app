// [all-gateways] A focus hop (opening a chat on another gateway) keeps the Kanban place and opens its target only when
// it landed.

import Foundation
import Testing
@testable import HermesHQNative

@MainActor
@Suite(.serialized)
struct AllGatewaysFocusHopTests {
    @Test func aFocusHopOpensTheTargetOnlyOnTheGatewayItAskedFor() {
        let a = "https://mac.example.com|user-a", b = "https://cloud.example.com|user-b"
        #expect(AppModel.focusLanded(on: b, current: b))
        #expect(!AppModel.focusLanded(on: b, current: a), "another hop was running: the switch returned without moving")
        #expect(!AppModel.focusLanded(on: b, current: nil), "signed out under the hop")
    }

    @Test func aGatewayNeverProbedForKanbanStartsFromTheLastGatewaysAnswer() {
        let account = GatewayAccount(id: "https://home.example.com|kanban-\(UUID().uuidString)", baseURL: URL(string: "https://home.example.com")!,
                                     kind: .password, username: "demo", label: "Home Server")
        let defaults = UserDefaults.standard
        defer { for key in [PagesTabs.overrideKey(account), PagesTabs.availabilityKey(account)] { defaults.removeObject(forKey: key) } }
        // Never probed: the hop keeps the Kanban place the last gateway had, rather than dropping it until the probe.
        #expect(PagesTabs.decision(account) == .absent)
        #expect(PagesTabs.decision(account, unprobed: .on) == .on)
        // Once probed, the gateway's own answer decides.
        defaults.set(KanbanAvailability.absent.rawValue, forKey: PagesTabs.availabilityKey(account))
        #expect(PagesTabs.decision(account, unprobed: .on) == .absent)
        // The person's Kanban Tab choice still wins over the carried answer.
        defaults.removeObject(forKey: PagesTabs.availabilityKey(account))
        defaults.set("on", forKey: PagesTabs.overrideKey(account))
        #expect(PagesTabs.decision(account, unprobed: .absent) == .on)
        defaults.set("off", forKey: PagesTabs.overrideKey(account))
        #expect(PagesTabs.decision(account, unprobed: .on) == .absent)
    }
}
