import Testing
import UIKit
@testable import HermesHQNative

@MainActor @Suite("Reply and busy-thread routing accessories", .serialized)
struct ReplyRoutingBannerTests {
    private func screen() async throws -> (ChatHarness, ChatViewController, QueueThreadHost, String) {
        let h = try ChatHarness()
        h.setPage("24", rows: [
            ["id": 1, "role": "user", "content": "Review the blue kite plan.", "timestamp": 1_790_000_000],
            ["id": 2, "role": "assistant", "content": "The blue kite plan is ready.", "timestamp": 1_790_000_001]
        ])
        let session = h.make()
        #expect(await h.open())
        let host = QueueThreadHost()
        host.routesWhileBusy = true
        session.shouldRouteToBusyThread = { [weak host] in host?.routesWhileBusy == true }
        let screen = ChatViewController(session: session)
        screen.threadsHost = host
        screen.loadViewIfNeeded()
        ChatMenus.install(on: screen, account: h.client.account, info: {})
        screen.updateBusyThreadBanner()
        let id = try #require(session.messages.last(where: { $0.role == .assistant })?.id)
        return (h, screen, host, id)
    }

    private func layout(_ composer: ComposerView, width: CGFloat) {
        // The controller owns edge constraints; detach for an explicit-width layout probe.
        composer.removeFromSuperview()
        composer.translatesAutoresizingMaskIntoConstraints = true
        composer.frame = CGRect(x: 0, y: 0, width: width, height: composer.intrinsicContentSize.height)
        composer.setNeedsLayout()
        composer.layoutIfNeeded()
        composer.frame.size.height = composer.intrinsicContentSize.height
        composer.setNeedsLayout()
        composer.layoutIfNeeded()
    }

    @Test func replyingKeepsBothAndDismissingOnlySpendsReply() async throws {
        let (_, screen, host, id) = try await screen()
        let routing = try #require(screen.composer.routingBanner)
        screen.menus?.beginReply(id)
        let reply = try #require(screen.composer.replyBanner)
        #expect(screen.composer.routingBanner === routing)
        #expect(!routing.isHidden)
        #expect(screen.replyQuote == "> The blue kite plan is ready.")
        screen.updateBusyThreadBanner()
        #expect(screen.composer.replyBanner === reply)
        reply.onCancel?()
        #expect(screen.replyQuote == nil)
        #expect(screen.composer.replyBanner == nil)
        #expect(screen.composer.routingBanner === routing)
        #expect(!routing.isHidden)
        #expect(host.routesWhileBusy)
    }

    @Test func choosingMainOnlySpendsRouting() async throws {
        let (_, screen, host, id) = try await screen()
        screen.menus?.beginReply(id)
        let reply = try #require(screen.composer.replyBanner)
        let quote = screen.replyQuote
        (screen.composer.routingBanner as? ComposerEditBanner)?.onCancel?()
        #expect(!host.routesWhileBusy)
        #expect(screen.composer.routingBanner == nil)
        #expect(screen.composer.replyBanner === reply)
        #expect(screen.replyQuote == quote)
    }

    @Test(arguments: [CGFloat(320), 402, 656, 1032])
    func stackFitsWithAttachmentTray(width: CGFloat) async throws {
        let (_, screen, _, id) = try await screen()
        let composer = screen.composer
        composer.text = "A follow-up"
        composer.topAccessory = UIView()
        composer.topAccessoryHeight = 88
        layout(composer, width: width)
        let before = composer.intrinsicContentSize.height
        screen.menus?.beginReply(id)
        layout(composer, width: width)
        let routing = try #require(composer.routingBanner)
        #expect(composer.bounds.width == width)
        #expect(routing.frame.width > 0)
        let reply = try #require(composer.replyBanner)
        let tray = try #require(composer.topAccessory)
        let replyFrame = reply.convert(reply.bounds, to: composer)
        let trayFrame = tray.convert(tray.bounds, to: composer)
        #expect(replyFrame.minY >= routing.frame.maxY + 8)
        #expect(trayFrame.minY >= replyFrame.maxY + 8)
        #expect(replyFrame.height > 0)
        #expect(routing.frame.height >= 44)
        #expect(replyFrame.minX >= routing.frame.minX)
        #expect(replyFrame.maxX <= routing.frame.maxX)
        #expect(composer.intrinsicContentSize.height >= before + replyFrame.height)
    }

    @Test func explicitEditHidesRoutingWithoutDiscardingIt() async throws {
        let (_, screen, _, _) = try await screen()
        let routing = try #require(screen.composer.routingBanner)
        screen.composer.editBanner = ComposerEditBanner()
        #expect(routing.isHidden)
        screen.composer.editBanner = nil
        #expect(screen.composer.routingBanner === routing)
        #expect(!routing.isHidden)
    }

    @Test(arguments: [false, true])
    func composerSendsQuoteToChosenDestination(mainChosen: Bool) async throws {
        let (h, screen, _, id) = try await screen()
        var threaded: [BusyThreadPayload] = []
        h.session.onBusyThreadSend = { payload in threaded.append(payload); return true }
        h.client.onCall { method, _ in method == "prompt.submit" ? ["status": "streaming", "user_row_id": 93] : [:] }
        screen.menus?.beginReply(id)
        if mainChosen { (screen.composer.routingBanner as? ComposerEditBanner)?.onCancel?() }
        screen.composer.text = "Could you expand on that plan?"
        screen.composer.submit()
        let expected = "> The blue kite plan is ready.\n\nCould you expand on that plan?"
        if mainChosen {
            #expect(await waitUntil { !h.client.calls("prompt.submit").isEmpty })
            #expect(h.client.calls("prompt.submit").last?.params["text"]?.string == expected)
            #expect(threaded.isEmpty)
        } else {
            #expect(threaded.map(\.text) == [expected])
            #expect(threaded.first?.proactive == true)
            #expect(h.client.calls("prompt.submit").isEmpty)
        }
        #expect(screen.replyQuote == nil)
        #expect(screen.composer.replyBanner == nil)
    }
}
