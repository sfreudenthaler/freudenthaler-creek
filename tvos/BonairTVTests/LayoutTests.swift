import CoreGraphics
import Testing
@testable import BonairTV

// Pure helpers behind the Mac app's layout and input. They build on both platforms, so they're tested on both.

@Test func canvasScaleFitsTheWindow() {
    #expect(canvasScale(CGSize(width: 1920, height: 1080)) == 1)
    #expect(abs(canvasScale(CGSize(width: 1280, height: 720)) - 2.0 / 3) < 0.001)
    #expect(abs(canvasScale(CGSize(width: 1470, height: 956)) - 1470.0 / 1920) < 0.001) // full screen on a 16:10 MacBook: width-bound
}

@Test func keyCodesMapToRemoteKeys() {
    #expect([123, 124, 125, 126, 36, 76, 49].map { remoteKey(keyCode: $0) } == [.left, .right, .down, .up, .select, .select, .menu])
    #expect(remoteKey(keyCode: 53) == nil) // Esc goes on to SwiftUI
}

/// Directions follow the content, as a scroll view would: content moving up (dy < 0) means going down the list.
@Test func trackpadStepsOncePerStep() {
    var s = ScrollStepper()
    #expect(s.feed(dx: 0, dy: -70, precise: true) == nil)
    #expect(s.feed(dx: 0, dy: -70, precise: true) == .down)
    #expect(s.feed(dx: 130, dy: 0, precise: true) == .left)
    #expect(s.feed(dx: 0, dy: 1, precise: false) == .up) // a mouse-wheel notch
}

@Test func focusMovesAlongAndExitsAtTheEnds() {
    let k = ["a", "b", "c"]
    #expect(nextFocus(k, from: nil, .down) == .to("a"))
    #expect(nextFocus(k, from: "a", .down) == .to("b"))
    #expect(nextFocus(k, from: "a", .up) == .exit(.up))
    #expect(nextFocus(k, from: "c", .down) == .exit(.down))
    #expect(nextFocus(k, from: "b", .right) == .exit(.right))
    #expect(nextFocus(k, from: "a", .right, horizontal: true) == .to("b"))
    #expect(nextFocus([String](), from: nil, .down) == .stay)
}

@Test func clicksFindTheirTile() {
    #expect(multiTile(at: CGPoint(x: 0.2, y: 0.2), pip: false) == 0)
    #expect(multiTile(at: CGPoint(x: 0.8, y: 0.8), pip: false) == 3)
    #expect(multiTile(at: CGPoint(x: 0.8, y: 0.8), pip: true) == 1)
    #expect(multiTile(at: CGPoint(x: 0.5, y: 0.5), pip: true) == 0)
    #expect(multiTile(at: CGPoint(x: 0.99, y: 0.99), pip: true) == 0) // in the inset's 32 pt margin
}

@Test func clicksFindTheirGuideRow() {
    #expect(guideRow(y: 30, scrollY: 0, count: 50) == nil) // the time header
    #expect(guideRow(y: 52 + 10, scrollY: 0, count: 50) == 0)
    #expect(guideRow(y: 52 + 92 * 2 + 1, scrollY: 0, count: 50) == 2)
    #expect(guideRow(y: 52 + 10, scrollY: 92 * 10, count: 50) == 10)
    #expect(guideRow(y: 52 + 92 * 5, scrollY: 0, count: 3) == nil) // below the last row
}

/// Review Focus 3: opening the lid at the lock screen stays silent until unlock.
@Test func pauseHoldsUntilUnlock() {
    var r = PauseReasons()
    #expect(r.set(.sleep, true) == .stop) // lid closed
    #expect(r.set(.locked, true) == nil)
    #expect(r.set(.sleep, false) == nil) // lid open, still at the lock screen: stay silent
    #expect(r.set(.locked, false) == .resume)
    #expect(r.set(.screensaver, true) == .stop)
    #expect(r.set(.screensaver, true) == nil) // a repeat notification changes nothing
    #expect(r.set(.screensaver, false) == .resume)
}
