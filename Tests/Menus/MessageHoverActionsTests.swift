import Testing
import UIKit
@testable import HermesHQNative

@Suite("Mac hover quick actions · React, Reply and ⋯ beside a message (#774)")
struct MessageHoverActionsTests {
    // MARK: Which buttons

    @Test func eachButtonIsThereOnlyWhenItsActionIs() {
        func offered(_ react: Bool, _ reply: Bool, _ menu: Bool) -> [MessageHoverAction] {
            MessageHoverActions.available(canReact: react, canReply: reply, hasMenu: menu)
        }
        #expect(offered(true, true, true) == [.react, .reply, .more])
        #expect(offered(false, true, true) == [.reply, .more])      // Message Reactions off (the default)
        #expect(offered(true, false, true) == [.react, .more])
        #expect(offered(false, false, true) == [.more])
        #expect(offered(false, true, false) == [.reply])
        #expect(offered(false, false, false).isEmpty)               // an unquotable, menu-less row shows nothing
    }

    @Test func everyButtonHasAWordForVoiceOverAndATooltip() {
        #expect(MessageHoverAction.allCases.map(\.title) == ["React", "Reply", "More"])
        #expect(Set(MessageHoverAction.allCases.map(\.identifier)).count == 3)
        #expect(Set(MessageHoverAction.allCases.map(\.symbol)).count == 3)
    }

    // MARK: Where

    private let bounds = CGRect(x: 0, y: 0, width: 600, height: 80)
    private let bar = CGSize(width: 96, height: 36)

    @Test func theRowStandsInTheGapOnTheSideFacingTheEmptyPartOfTheLine() {
        let yours = CGRect(x: 400, y: 10, width: 180, height: 50)
        let mine = MessageHoverActions.frame(bubble: yours, bar: bar, mine: true, bounds: bounds)
        #expect(mine.maxX <= yours.minX)                    // left of your bubble
        #expect(mine.minY == yours.minY)
        let theirs = CGRect(x: 20, y: 10, width: 180, height: 50)
        let bot = MessageHoverActions.frame(bubble: theirs, bar: bar, mine: false, bounds: bounds)
        #expect(bot.minX >= theirs.maxX)                    // right of the bot's
        #expect(bot.minY == theirs.minY)
        #expect(mine.size == bar && bot.size == bar)
    }

    @Test func aWideBubbleKeepsTheRowInsideTheLineOnItsTopEdge() {
        let wide = CGRect(x: 16, y: 20, width: 568, height: 50)
        for mine in [false, true] {
            let frame = MessageHoverActions.frame(bubble: wide, bar: bar, mine: mine, bounds: bounds)
            #expect(bounds.contains(frame))
            #expect(frame.midY == wide.minY)                // straddles the bubble's top edge
            #expect(mine ? frame.minX < wide.midX : frame.maxX > wide.midX)
        }
        // At the very top of the row it is held inside rather than cut off.
        let top = MessageHoverActions.frame(bubble: CGRect(x: 16, y: 0, width: 568, height: 50), bar: bar, mine: false, bounds: bounds)
        #expect(top.minY >= bounds.minY)
    }

    // MARK: In a cell

    @MainActor @Test func hoverShowsLabelledButtonsAndLeavesTheLayoutAlone() throws {
        for mine in [false, true] {
            let delegate = HoverDelegate()
            let cell = try makeCell(mine: mine, delegate: delegate)
            let bubble = try #require(cell.contentView.subviews.first)
            let before = (bubble.frame, cell.frame.size, cell.contentView.subviews.count)
            #expect(cell.hoverActionsOffered == [.react, .reply, .more])

            cell.showHoverActions(animated: false)
            let bar = try #require(cell.contentView.subviews.compactMap { $0 as? MessageHoverBar }.first)
            #expect(!bar.isHidden && bar.alpha == 1)
            #expect(bar.visibleButtons.map(\.accessibilityLabel) == ["React", "Reply", "More"])
            bar.layoutIfNeeded()
            #expect(bar.visibleButtons.allSatisfy { $0.bounds.width >= 28 })
            #expect(bubble.frame == before.0 && cell.frame.size == before.1)   // no layout change
            #expect(cell.contentView.subviews.count == before.2 + 1)
            #expect(bar.button(.react)?.showsMenuAsPrimaryAction == true)
            #expect(bar.button(.more)?.showsMenuAsPrimaryAction == true)

            cell.hideHoverActions(animated: false)
            #expect(bar.isHidden && bar.alpha == 0)
            #expect(bubble.frame == before.0)
        }
    }

    @MainActor @Test func replyIsTheSwipesOwnPathForBothAuthors() throws {
        for mine in [false, true] {
            let delegate = HoverDelegate()
            let cell = try makeCell(mine: mine, delegate: delegate)
            cell.showHoverActions(animated: false)
            let bar = try #require(cell.contentView.subviews.compactMap { $0 as? MessageHoverBar }.first)
            let reply = try #require(bar.button(.reply))
            reply.sendActions(for: .primaryActionTriggered)
            withExtendedLifetime(delegate) {}
            #expect(delegate.replied == [cell.rowId])             // the row id chatCellReply gets from a swipe
            #expect(bar.alpha == 0)                              // fading out (hidden once it has)
        }
    }

    @MainActor @Test func theMenuButtonsAskTheDelegateWhenTheyOpen() throws {
        let delegate = HoverDelegate()
        let cell = try makeCell(mine: false, delegate: delegate)
        cell.showHoverActions(animated: false)
        let bar = try #require(cell.contentView.subviews.compactMap { $0 as? MessageHoverBar }.first)
        #expect(delegate.menuAsks == 1)                         // the offer's check only
        #expect(delegate.reactAsks == 1)
        #expect(bar.button(.react)?.menu?.children.first is UIDeferredMenuElement)   // built when it opens, not stale
        #expect(bar.button(.more)?.menu?.children.first is UIDeferredMenuElement)
    }

    @MainActor @Test func nothingShowsWhereNothingIsOffered() throws {
        let cell = try makeCell(mine: false, delegate: nil)
        #expect(cell.hoverActionsOffered.isEmpty)
        cell.showHoverActions(animated: false)
        #expect(!cell.contentView.subviews.contains { $0 is MessageHoverBar })
    }

    @MainActor @Test func aReusedCellDropsTheButtons() throws {
        let delegate = HoverDelegate()
        let cell = try makeCell(mine: true, delegate: delegate)
        cell.showHoverActions(animated: false)
        let bar = try #require(cell.contentView.subviews.compactMap { $0 as? MessageHoverBar }.first)
        cell.prepareForReuse()
        #expect(bar.isHidden)
    }

    @MainActor @Test func onlyTheMacListensForThePointer() throws {
        let delegate = HoverDelegate()
        let cell = try makeCell(mine: false, delegate: delegate)
        let hovers = cell.contentView.gestureRecognizers?.filter { $0 is UIHoverGestureRecognizer } ?? []
        #if targetEnvironment(macCatalyst)
        #expect(hovers.count == 1)
        #else
        #expect(hovers.isEmpty)      // no hover UI on the iPhone or iPad's touch
        #endif
    }

    @MainActor private func makeCell(mine: Bool, delegate: ChatCellDelegate?) throws -> ChatBubbleCell {
        let message = ChatMessage(id: "demo-message", role: mine ? .user : .assistant,
                                  parts: [.text("Review option A.")], timestamp: Date(timeIntervalSince1970: 1_800_000_000))
        let input = ChatRowBuilder.Input(messages: [message], isRunning: false, botName: "Ivy", expanded: [], scope: "demo")
        let row = try #require(ChatRowBuilder.build(input).first { $0.isBubble })
        let layout = TextLayout.make(row, width: 402, style: ChatStyleCache.shared.style(for: .large))
        let cell = ChatBubbleCell(style: .default, reuseIdentifier: nil)
        cell.delegate = delegate
        cell.frame = CGRect(x: 0, y: 0, width: 402, height: layout.height)
        cell.configure(row, layout: layout)
        cell.layoutIfNeeded()
        return cell
    }
}

@MainActor private final class HoverDelegate: ChatCellDelegate {
    var replied: [String] = []
    var menuAsks = 0
    var reactAsks = 0
    func chatCellCanReply(rowId: String) -> Bool { true }
    func chatCellReply(rowId: String) { replied.append(rowId) }
    func chatCellMenu(rowId: String, source: UIView) -> UIMenu? { menuAsks += 1; return UIMenu(children: [UIAction(title: "Copy") { _ in }]) }
    func chatCellReactMenu(rowId: String) -> UIMenu? { reactAsks += 1; return UIMenu(children: [UIAction(title: "Thumbs Up") { _ in }]) }
    func chatCellToggle(rowId: String) {}
    func chatCellToggleCode(rowId: String, block: Int) {}
    func chatCellOpenStep(rowId: String, index: Int) {}
    func chatCellOpen(url: URL) {}
    func chatCellCheckDelivery(rowId: String) {}
    func chatCellDismissError(rowId: String) {}
    func chatCellErrorDetails(rowId: String, details: String) {}
    func chatCellRetry(rowId: String) {}
    func chatCellChooseModel() {}
}
