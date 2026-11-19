#if os(tvOS)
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

    /// Four "Add to multi-view"s from the guide fill the quad; all four play (the fake panel allows 4) and focus moves.
    func testQuadPlaysFourAndFocusMoves() {
        let app = launch()
        signIn(app)
        let names = app.staticTexts.matching(identifier: "tileName")
        for row in 0..<4 {
            if row > 0 {
                remote.press(.menu) // back to the guide, which kept its row
                XCTAssertTrue(app.descendants(matching: .any)["guide"].waitForExistence(timeout: 5))
                remote.press(.down)
            }
            remote.press(.playPause) // the channel menu (Fire TV's ☰)
            focus(app.buttons["Add to multi-view"])
            remote.press(.select)
            wait(for: [expectation(for: NSPredicate(format: "count == \(row + 1)"), evaluatedWith: names)], timeout: 5)
        }
        XCTAssertFalse(app.staticTexts["Connection limit"].exists)
        XCTAssertEqual(names.element(boundBy: 3).value as? String, "focused") // the last one added
        remote.press(.left)
        wait(for: [expectation(for: NSPredicate(format: "value == 'focused'"), evaluatedWith: names.element(boundBy: 2))], timeout: 3)
    }

    /// Settings from the rail: Right on the EPG offset row adjusts it, and Sign out (confirmed) returns to the login form.
    func testSettingsOffsetAndSignOut() {
        let app = launch()
        signIn(app)
        remote.press(.left) // grid -> rail
        focus(app.buttons["Settings"], by: .up)
        remote.press(.select)
        let offset = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'EPG time offset'")).firstMatch
        focus(offset)
        XCTAssertTrue(offset.label.contains("0 h"), offset.label)
        remote.press(.right)
        wait(for: [expectation(for: NSPredicate(format: "label CONTAINS '+1 h'"), evaluatedWith: offset)], timeout: 3)
        remote.press(.left) // back to 0, so later runs start clean
        focus(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sign out'")).firstMatch)
        remote.press(.select)
        focus(app.buttons["Sign out"]) // the confirm menu's button (the row's label also has its detail line)
        remote.press(.select)
        XCTAssertTrue(app.textFields["Server URL"].waitForExistence(timeout: 5), "didn't return to the login form")
    }

    /// Player menu -> Picture-in-picture opens the picker for the inset; picking shows both, and Swap swaps them.
    func testPipFromPlayer() {
        let app = launch()
        signIn(app)
        remote.press(.select) // play Channel 1
        XCTAssertTrue(app.staticTexts["bannerName"].waitForExistence(timeout: 10))
        remote.press(.playPause)
        focus(app.buttons["Picture-in-picture"])
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["Pick a channel"].waitForExistence(timeout: 5), "picker didn't open")
        remote.press(.down)
        remote.press(.select) // Channel 2 into the inset
        let names = app.staticTexts.matching(identifier: "tileName")
        wait(for: [expectation(for: NSPredicate(format: "count == 2"), evaluatedWith: names)], timeout: 5)
        // The main tile's label is bottom-left of the screen; the inset's is further right.
        func main() -> String { names.allElementsBoundByIndex.min { $0.frame.minX < $1.frame.minX }!.label }
        XCTAssertEqual(main(), "Channel 1")
        remote.press(.playPause)
        focus(app.buttons["Swap"])
        remote.press(.select)
        sleep(1)
        XCTAssertEqual(main(), "Channel 2")
    }

    /// Beta bug: PiP tile menu -> Change channel left the remote dead. The picker must take focus, and picking must
    /// come back to a multi-view that still answers the remote.
    func testPipChangeChannel() {
        let app = launch()
        signIn(app)
        remote.press(.select) // play Channel 1
        XCTAssertTrue(app.staticTexts["bannerName"].waitForExistence(timeout: 10))
        remote.press(.playPause)
        focus(app.buttons["Picture-in-picture"])
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["Pick a channel"].waitForExistence(timeout: 5))
        remote.press(.down)
        remote.press(.select) // Channel 2 into the inset
        let names = app.staticTexts.matching(identifier: "tileName")
        wait(for: [expectation(for: NSPredicate(format: "count == 2"), evaluatedWith: names)], timeout: 5)

        remote.press(.select, forDuration: 1) // tile menu for the main tile, by holding the clickpad as on the TV
        focus(app.buttons["Change channel"])
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["Pick a channel"].waitForExistence(timeout: 5), "picker didn't open")
        remote.press(.down) // the picker kept its row (Channel 2), so one down is Channel 3
        remote.press(.select) // Channel 3 into the main tile
        wait(for: [expectation(for: NSPredicate(format: "count == 2"), evaluatedWith: names)], timeout: 5)
        XCTAssertTrue(names.allElementsBoundByIndex.contains { $0.label == "Channel 3" }, "the pick didn't land: \(names.allElementsBoundByIndex.map(\.label))")
        remote.press(.right) // the remote still works: focus moves to the inset
        wait(for: [expectation(for: NSPredicate(format: "label == 'Channel 2' AND value == 'focused'"),
                               evaluatedWith: names.matching(NSPredicate(format: "label == 'Channel 2'")).firstMatch)], timeout: 3)
    }

    /// Review fix: going Left into the rail and back keeps the category and row (the rail item the focus engine
    /// lands on first must not switch category).
    func testRailRoundTripKeepsPlace() {
        let app = launch()
        signIn(app)
        for _ in 0..<3 { remote.press(.down) }
        XCTAssertTrue(app.staticTexts["4  Channel 4"].waitForExistence(timeout: 3))
        focus(app.buttons["All channels"], by: .left)
        remote.press(.right)
        XCTAssertTrue(app.staticTexts["4  Channel 4"].waitForExistence(timeout: 3), "lost the row going through the rail")
    }

    /// Review fix: browsing down the rail past an empty category keeps focus in the rail.
    func testRailBrowsingKeepsFocus() {
        let app = launch()
        signIn(app)
        focus(app.buttons["All channels"], by: .left)
        focus(app.buttons["Favorites"], by: .up)
        remote.press(.select) // an empty category: no grid to go to
        remote.press(.down) // Recents, also empty
        remote.press(.down) // All channels, which has a grid
        sleep(1)
        XCTAssertTrue(app.buttons["All channels"].hasFocus, "focus jumped out of the rail")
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
#endif
