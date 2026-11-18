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
