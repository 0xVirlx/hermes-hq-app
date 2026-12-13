import Foundation
import Testing
@testable import HermesHQNative

struct MacTasksPanelTests {
    private var bookmark: MacTasksPanelState.Bookmark { .init(view: "list:work", offset: CGPoint(x: 0, y: 450)) }

    @Test(arguments: ["X", "Escape"])
    func overviewTaskAndEitherCloseActionRestoreBookmark(_ action: String) {
        var state = MacTasksPanelState()
        #expect(state.isWide)
        state.open(.task("first"), from: bookmark)
        #expect(!state.isWide)
        #expect(state.content == .task("first"))
        #expect(state.close() == bookmark)
        #expect(state.isWide)
        #expect(state.content == nil)
        #expect(state.close() == nil)
    }

    @Test func botKeepsTasksContextAndBookmarkAcrossSwaps() {
        var state = MacTasksPanelState()
        state.open(.bot("otto"), from: bookmark)
        #expect(!state.isWide)
        #expect(state.bookmark?.view == "list:work")
        state.open(.task("first"), from: .init(view: "today", offset: .zero))
        state.open(.task("second"), from: .init(view: "inbox", offset: .zero))
        #expect(state.content == .task("second"))
        #expect(state.close() == bookmark)
    }

    @Test func changedContextDoesNotRestorePreviousViewsScroll() {
        var state = MacTasksPanelState()
        state.open(.task("first"), from: bookmark)
        state.contextChanged()
        #expect(state.close() == nil)
        #expect(state.isWide)
    }

    @Test func navigationRetainsOnlyTasksStillInTheNewView() {
        // Evaluate calls before #expect: this toolchain can select its Void-call overload for the direct static call.
        let sameTask = MacTasksPanelState.keepsPanel(.task("first"), visibleTaskIDs: ["first", "second"])
        let unrelatedTask = MacTasksPanelState.keepsPanel(.task("first"), visibleTaskIDs: ["second"])
        let bot = MacTasksPanelState.keepsPanel(.bot("otto"), visibleTaskIDs: [])
        let empty = MacTasksPanelState.keepsPanel(nil, visibleTaskIDs: [])
        #expect(sameTask == true)
        #expect(unrelatedTask == false)
        #expect(bot == true)
        #expect(empty == true)
    }

    @Test func narrowWindowsKeepAllColumns() {
        for width: CGFloat in [800, 900, 1100, 1440] {
            let panel = MacTasksPanelState.panelWidth(in: width)
            #expect(panel >= 300)
            #expect(width - panel >= 500)
            #expect(panel <= 560)
        }
    }
}
