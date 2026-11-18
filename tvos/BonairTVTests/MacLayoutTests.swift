#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import BonairTV

/// An AppKit view that fills whatever SwiftUI gives it, so tests can find it in the window.
private struct Probe: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ v: NSView, context: Context) {}
}

/// The spec's first risk: the video layer and the key-catching view are AppKit views. Inside the scaled 1920×1080
/// canvas they must sit, and be clicked, where the scaled layout puts them.
@MainActor @Test func appKitViewsScaleWithTheCanvas() {
    let probe = NSView()
    let hosting = NSHostingView(rootView: TVCanvas { Probe(view: probe).frame(width: 1920, height: 1080) })
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 540), styleMask: [.borderless], backing: .buffered, defer: false)
    window.contentView = hosting
    hosting.frame = NSRect(x: 0, y: 0, width: 960, height: 540)
    hosting.layoutSubtreeIfNeeded()

    #expect(abs(probe.convert(probe.bounds, to: nil).width - 960) < 1)
    #expect(hosting.hitTest(NSPoint(x: 480, y: 270))?.isDescendant(of: probe) == true)
}

/// The Mac's list navigation, driven straight from key events: batch A found SwiftUI's onKeyPress never saw the arrows
/// or Return while a list button had focus.
@MainActor @Test func keyListMonitorMovesAndActivates() {
    var focus: Int? = 0
    var activated: [Int] = []
    var exits: [MoveDirection] = []
    let m = KeyListMonitor<Int>()
    m.keys = [0, 1, 2]
    m.getFocus = { focus }
    m.setFocus = { focus = $0 }
    m.activate = { activated.append($0) }
    let key = { (code: UInt16) in
        m.handle(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                  characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!)
    }
    #expect(key(125) == nil) // Down: handled
    #expect(focus == 1)
    #expect(key(36) == nil) // Return
    #expect(activated == [1])
    #expect(key(124) != nil) // Right, with no onExit: passed on
    m.onExit = { exits.append($0) }
    #expect(key(124) == nil)
    #expect(exits == [.right])
    focus = nil // a text field has focus, not the list
    #expect(key(125) != nil)
    #expect(key(36) != nil)
    #expect(activated == [1])
}
#endif
