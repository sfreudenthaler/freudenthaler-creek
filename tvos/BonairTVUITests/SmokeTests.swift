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
}
