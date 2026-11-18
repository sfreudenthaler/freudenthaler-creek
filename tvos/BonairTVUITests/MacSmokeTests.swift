#if os(macOS)
import XCTest

/// Mac end-to-end checks against the fake panel: `python3 tools/fake_xtream.py` must be running on localhost:8080.
/// macOS asks for the user's password before each UI test run, so these run only when the user is at the Mac.
/// They drive the Debug build, whose own bundle id keeps -resetForUITests away from the installed app.
final class MacSmokeTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func launch() -> XCUIApplication {
        let app = XCUIApplication()
        // Every flag gets a value: a word left over after `-flag -next` is taken as a file to open, and an app
        // launched to open a file shows no window.
        app.launchArguments = ["-resetForUITests", "YES", "-loginServer", "http://localhost:8080", "-loginUser", "demo", "-loginPass", "demo"]
        app.launch()
        return app
    }

    func signIn(_ app: XCUIApplication) {
        let button = app.buttons["Sign in"]
        XCTAssertTrue(button.waitForExistence(timeout: 10), "no Sign in button")
        button.click()
        XCTAssertTrue(guide(app).waitForExistence(timeout: 20), "guide never appeared")
    }

    func guide(_ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)["guide"] }

    func press(_ app: XCUIApplication, _ key: XCUIKeyboardKey) { app.typeKey(key, modifierFlags: []) }

    /// On the Mac a Text's words are its accessibility value (tvOS puts them in the label).
    func text(_ app: XCUIApplication, _ predicate: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: predicate)).firstMatch
    }

    /// Keyboard only: arrows, Return plays, Space opens the ☰ menu, Esc closes it, Esc goes back.
    func testMacSmoke() {
        let app = launch()
        signIn(app)
        press(app, .downArrow)
        press(app, .return)
        let banner = app.staticTexts["bannerName"]
        XCTAssertTrue(banner.waitForExistence(timeout: 10), "player never appeared")
        XCTAssertEqual(banner.value as? String, "Channel 2")
        press(app, .space)
        let pip = app.buttons["Picture-in-picture"]
        XCTAssertTrue(pip.waitForExistence(timeout: 5), "Space didn't open the menu")
        press(app, .escape)
        XCTAssertTrue(pip.waitForNonExistence(timeout: 5), "Esc didn't close the menu")
        press(app, .escape)
        XCTAssertTrue(guide(app).waitForExistence(timeout: 5), "Esc didn't go back to the guide")
    }

    /// Review Focus 1: a space typed in search is text, not the ☰ menu. Return goes to the results; Return plays one.
    func testMacSearchTyping() {
        let app = launch()
        signIn(app)
        app.buttons["Search"].click()
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.typeText("Channel 1")
        XCTAssertEqual(field.value as? String, "Channel 1")
        XCTAssertFalse(app.buttons["Add to favorites"].exists, "the space opened the menu")
        press(app, .return)
        press(app, .return)
        let banner = app.staticTexts["bannerName"]
        XCTAssertTrue(banner.waitForExistence(timeout: 10), "Return, Return didn't play the first result")
        XCTAssertEqual(banner.value as? String, "Channel 1")
    }

    /// Trackpad only: a click on a guide row plays it, a right-click opens the menu, a click outside closes it.
    func testMacClicks() {
        let app = launch()
        signIn(app)
        // The rows sit under the click-catching view, so click by position rather than by element.
        text(app, "value == 'Channel 2'").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        let banner = app.staticTexts["bannerName"]
        XCTAssertTrue(banner.waitForExistence(timeout: 10), "clicking a row didn't play it")
        XCTAssertEqual(banner.value as? String, "Channel 2")
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).rightClick()
        let pip = app.buttons["Picture-in-picture"]
        XCTAssertTrue(pip.waitForExistence(timeout: 5), "right-click didn't open the menu")
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.15)).click() // the dimmed backdrop
        XCTAssertTrue(pip.waitForNonExistence(timeout: 5), "clicking outside didn't close the menu")
    }

    /// Settings by keyboard: Left/Right reach the EPG offset row, and Up/Down and Return still work around it.
    func testMacSettingsOffset() {
        let app = launch()
        signIn(app)
        app.buttons["Settings"].click()
        // Each row is one button whose label joins its texts.
        let offset = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'EPG time offset'")).firstMatch
        XCTAssertTrue(offset.waitForExistence(timeout: 5))
        press(app, .downArrow) // Account -> EPG time offset
        press(app, .rightArrow)
        wait(for: [expectation(for: NSPredicate(format: "label CONTAINS '+1 h'"), evaluatedWith: offset)], timeout: 3)
        press(app, .leftArrow) // back to 0, so later runs start clean
        wait(for: [expectation(for: NSPredicate(format: "label CONTAINS ' 0 h'"), evaluatedWith: offset)], timeout: 3)
        for _ in 0..<3 { press(app, .downArrow) } // -> Sign out
        press(app, .return)
        let confirm = app.buttons["Cancel"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "Return on Sign out didn't ask to confirm")
        press(app, .escape)
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 3))
        press(app, .return) // focus is back on Sign out, so the keyboard still works after the prompt
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "keyboard focus was lost after the sign-out prompt")
        press(app, .escape)
        press(app, .escape)
        XCTAssertTrue(guide(app).waitForExistence(timeout: 5))
    }

    /// The title bar's Back does what Esc does.
    func testMacBackButton() {
        let app = launch()
        signIn(app)
        press(app, .return) // play Channel 1
        XCTAssertTrue(app.staticTexts["bannerName"].waitForExistence(timeout: 10))
        app.toolbars.buttons["Back"].click()
        XCTAssertTrue(guide(app).waitForExistence(timeout: 5), "Back didn't return to the guide")
    }

    /// Closing the window quits (stopping every stream), and the next launch opens the window again.
    func testMacCloseQuitsAndReopens() {
        let app = launch()
        XCTAssertTrue(app.buttons["Sign in"].waitForExistence(timeout: 10))
        app.windows.firstMatch.buttons[XCUIIdentifierCloseWindow].click()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10), "closing the window didn't quit")
        app.launch()
        XCTAssertTrue(app.buttons["Sign in"].waitForExistence(timeout: 10), "no window after relaunch")
    }

    /// A long category rail scrolls with keyboard focus, and Right goes back to the grid.
    func testMacRailScrollsWithFocus() {
        let app = launch()
        signIn(app)
        press(app, .leftArrow) // grid -> rail, on All channels
        for _ in 0..<20 { press(app, .downArrow) } // past Sports, News, Movies and well into the empty "More" ones
        let far = app.buttons["More 17"]
        XCTAssertTrue(far.waitForExistence(timeout: 3))
        XCTAssertTrue(far.isHittable, "the focused category scrolled out of view")
        for _ in 0..<20 { press(app, .upArrow) } // back to All channels, which has a grid
        press(app, .rightArrow)
        press(app, .return)
        XCTAssertTrue(app.staticTexts["bannerName"].waitForExistence(timeout: 10), "Right didn't go back to the grid")
    }
}
#endif
