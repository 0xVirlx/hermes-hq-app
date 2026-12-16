import XCTest

/// Real UIKit scope menu over the in-memory multi-gateway AppModel, no private accounts or network fixture.
final class AllGatewaysSessionsUITests: XCTestCase {
    @MainActor func testSessionsFilterShowsBotsFromTwoGateways() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-HQDemoAllGateways", "YES", "-HQDebugNoDrag", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let sessions = app.tabBars.buttons["tab-sessions"]
        XCTAssertTrue(sessions.waitForExistence(timeout: 20), app.debugDescription)
        sessions.tap()
        let scope = app.buttons["pages.scope"].firstMatch
        XCTAssertTrue(scope.waitForExistence(timeout: 15), app.debugDescription)
        scope.tap()
        let juno = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Juno'")).firstMatch
        XCTAssertTrue(juno.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Home Server"].exists || app.buttons.matching(NSPredicate(format: "label CONTAINS 'Home Server'")).firstMatch.exists,
                      "secondary owner is visible in the menu: \(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["Mac Studio"].exists || app.buttons.matching(NSPredicate(format: "label CONTAINS 'Mac Studio'")).firstMatch.exists,
                      "focused owner is visible too: \(app.debugDescription)")
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "sessions-two-gateway-bot-filter"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
