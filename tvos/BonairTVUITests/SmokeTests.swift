import XCTest

/// End-to-end checks against the fake panel: `python3 tools/fake_xtream.py` must be running on localhost:8080.
final class SmokeTests: XCTestCase {
    let remote = XCUIRemote.shared

    override func setUp() {
        continueAfterFailure = false
    }

    /// Fresh state, with the login form prefilled through launch arguments (they land in UserDefaults' argument domain).
    func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-resetForUITests", "-loginServer", "http://localhost:8080", "-loginUser", "demo", "-loginPass", "demo"]
        app.launch()
        return app
    }

    /// Presses [direction] until [element] has focus.
    func focus(_ element: XCUIElement, by direction: XCUIRemote.Button = .down, max: Int = 12) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(element) never appeared")
        for _ in 0..<max where !element.hasFocus { remote.press(direction) }
        XCTAssertTrue(element.hasFocus, "couldn't focus \(element)")
    }

    func signIn(_ app: XCUIApplication) {
        focus(app.buttons["Sign in"])
        remote.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["guide"].waitForExistence(timeout: 20), "guide never appeared")
    }

    func testSignInShowsGuide() {
        signIn(launch())
    }

    /// Review Focus 3: Up/Down/Right never pull focus out of the grid; only Left at the first block reaches the rail.
    func testGuideFocusStaysInGrid() {
        let app = launch()
        signIn(app)
        let all = app.buttons["All channels"]
        XCTAssertTrue(all.waitForExistence(timeout: 10))
        for key: XCUIRemote.Button in [.down, .down, .down, .right, .right, .up] { remote.press(key) }
        XCTAssertFalse(app.buttons.allElementsBoundByIndex.contains { $0.hasFocus }, "a rail button took focus from the grid")
        focus(all, by: .left)
    }

    /// Select on the guide plays the focused channel; Down zaps to the next one and the banner follows.
    func testZapFromGuide() {
        let app = launch()
        signIn(app)
        remote.press(.select)
        let name = app.staticTexts["bannerName"]
        XCTAssertTrue(name.waitForExistence(timeout: 10), "player banner never appeared")
        XCTAssertEqual(name.label, "Channel 1")
        remote.press(.down)
        wait(for: [expectation(for: NSPredicate(format: "label == 'Channel 2'"), evaluatedWith: name)], timeout: 5)
        remote.press(.menu)
        XCTAssertTrue(app.descendants(matching: .any)["guide"].waitForExistence(timeout: 5), "Back didn't return to the guide")
    }
}
