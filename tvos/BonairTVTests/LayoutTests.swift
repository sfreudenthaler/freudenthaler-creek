import CoreGraphics
import Testing
@testable import BonairTV

// Pure helpers behind the Mac app's layout and input. They build on both platforms, so they're tested on both.

@Test func canvasScaleFitsTheWindow() {
    #expect(canvasScale(CGSize(width: 1920, height: 1080)) == 1)
    #expect(abs(canvasScale(CGSize(width: 1280, height: 720)) - 2.0 / 3) < 0.001)
    #expect(abs(canvasScale(CGSize(width: 1470, height: 956)) - 1470.0 / 1920) < 0.001) // full screen on a 16:10 MacBook: width-bound
}
