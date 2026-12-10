import UIKit
@testable import HermesHQNative

@MainActor final class QueueThreadHost: ChatThreadsHost {
    var onChange: (() -> Void)?
    var tint: ThreadTint { .label2 }
    var received: QueuedMessage?
    var anchor: ChatMessage?
    var accepted = true
    var routesWhileBusy = false
    func busyRoutingBanner() -> ThreadBusyBanner? {
        routesWhileBusy ? ThreadRules.proactiveBanner(botName: "Otto", activeTitle: nil, threadKey: nil, reason: .backgroundTask) : nil
    }
    func optOutBusyRouting() { routesWhileBusy = false; onChange?() }
    func threads() -> [ChatThread] { [] }
    func start(text: String, under anchor: ChatMessage?) -> String? { nil }
    func startQueued(_ item: QueuedMessage, under anchor: ChatMessage?) async -> Bool {
        received = item
        self.anchor = anchor
        return accepted
    }
    func open(_ key: String, from screen: ChatViewController) {}
    func markSeen(_ keys: [String]) {}
}
