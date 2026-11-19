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

private func keyDown(_ code: UInt16) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                     characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
}

/// Final review: Space in an open ☰ menu pressed the focused item (toggling a favourite, or "Change channel" stopping
/// every stream). On tvOS Play/Pause does nothing in a menu or list, so Space does nothing in a list here.
@MainActor @Test func spaceInAListDoesNothing() {
    var activated: [Int] = []
    let m = KeyListMonitor<Int>()
    m.keys = [0, 1, 2]
    m.getFocus = { 0 }
    m.activate = { activated.append($0) }
    #expect(m.handle(keyDown(49)) == nil) // swallowed, so the focused button never sees it
    #expect(activated == [])
}

/// Final review: if search results shrink before SwiftUI clears the focus, Return indexed past the end and crashed.
/// A focus that isn't one of the list's keys is left alone.
@MainActor @Test func staleFocusIsLeftAlone() {
    var activated: [Int] = []
    var moved: [Int] = []
    let m = KeyListMonitor<Int>()
    m.keys = [0, 1, 2]
    m.getFocus = { 5 }
    m.setFocus = { moved.append($0) }
    m.activate = { activated.append($0) }
    #expect(m.handle(keyDown(36)) != nil)
    #expect(m.handle(keyDown(125)) != nil)
    #expect(activated == [])
    #expect(moved == [])
}

/// #21: clicking the guide grid gives the keyboard to its RemoteInputView, but SwiftUI may leave the rail's focus set.
/// The rail must not take the arrows (switching categories) while the grid or a text field has the keyboard.
@MainActor @Test func keyListLeavesKeysToTheGridAndTextFields() {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false // made in code: otherwise freed on close, then again by ARC
    var moved: [Int] = []
    let m = KeyListMonitor<Int>()
    m.keys = [0, 1, 2]
    m.getFocus = { 0 } // stale: SwiftUI never cleared it
    m.setFocus = { moved.append($0) }
    let down = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 125)!
    for view in [RemoteInputView(), NSTextField()] {
        window.contentView = view
        window.makeFirstResponder(view)
        #expect(window.firstResponder !== window)
        #expect(m.handle(down) != nil)
    }
    #expect(moved == [])
    window.makeFirstResponder(nil) // nothing else has the keyboard: the list does
    #expect(m.handle(down) == nil)
    #expect(moved == [1])
}

/// #10: Keep on Top floats the window above other apps' windows (while BonairTV plays in a corner), and turning it
/// off puts the window back with the others.
@MainActor @Test func keepOnTopFloatsTheWindow() {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 180), styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false // made in code: otherwise freed on close, then again by ARC
    let hook = MacWindowHook()
    hook.keepOnTop = true
    window.contentView?.addSubview(hook) // moving into the window applies it
    #expect(window.level == .floating)
    #expect(window.contentAspectRatio == NSSize(width: 16, height: 9))
    hook.keepOnTop = false
    #expect(window.level == .normal)
}

/// The title bar hid the top of the picture, more so in a small window: SwiftUI's window puts its content under the
/// title bar, so the 16:9 lock held for the whole window and the TV layout was squeezed under the bar. The app's own
/// window: the picture's area must start below the title bar.
@MainActor @Test func titleBarSitsAboveThePicture() throws {
    let window = try #require(NSApp.windows.first { $0.title == "BonairTV" })
    #expect(window.contentLayoutRect == window.contentView?.bounds)
    #expect(window.contentAspectRatio == NSSize(width: 16, height: 9))
}
#endif
