#if targetEnvironment(macCatalyst)
import Testing
import UIKit
@testable import HermesHQNative

@MainActor
@Suite(.serialized)
struct MacPageBarTests {
    private final class MissingViewPage: UIViewController {
        var loadAttempts = 0
        override func loadView() { loadAttempts += 1 }
    }

    @Test func navigationCompletionDoesNotLoadAMissingView() {
        let page = MissingViewPage()
        page.title = "Demo task"
        let theme = ThemeResolver.resolve(.default)
        ThemeTable.$testSet.withValue(theme) {
            MacWindow.pageBar(page)
            MacWindow.pageBar(page, again: false)
        }
        #expect(page.loadAttempts == 0)
        #expect(page.viewIfLoaded == nil)
        #expect(page.navigationItem.standardAppearance == nil)
    }

    @Test func deferredRetryDoesNotReloadAReleasedView() async throws {
        let page = MissingViewPage()
        page.title = "Demo task"
        page.view = UIView()
        let theme = ThemeResolver.resolve(.default)
        try await ThemeTable.$testSet.withValue(theme) {
            // No list or solid backing yet: the normal first pass schedules its one deferred retry.
            MacWindow.pageBar(page)
            #expect(page.navigationItem.standardAppearance == nil)
            page.view = nil
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(page.loadAttempts == 0)
        #expect(page.viewIfLoaded == nil)
        #expect(page.navigationItem.standardAppearance == nil)
    }

    @Test func loadedPageStillGetsItsBar() {
        let page = MissingViewPage()
        page.title = "Demo task"
        let list = UIScrollView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        list.backgroundColor = .systemGroupedBackground
        page.view = list
        let theme = ThemeResolver.resolve(.default)
        ThemeTable.$testSet.withValue(theme) { MacWindow.pageBar(page) }
        #expect(page.loadAttempts == 0)
        #expect(page.navigationItem.standardAppearance != nil)
        #expect(page.navigationItem.scrollEdgeAppearance != nil)
        #expect(page.navigationItem.compactAppearance != nil)
    }
}
#endif
