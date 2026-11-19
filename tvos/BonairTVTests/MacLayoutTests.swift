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

/// The app's own window. Hide Title Bar is on until the user turns it off, so the picture fills the window. Turned
/// off, the bar sits above the picture, never over it (#20): SwiftUI's window puts its content under the title bar.
/// Checks the window's layout, not the bar's visibility, which also depends on where the pointer is.
@MainActor @Test func appWindowHidesTheTitleBarUntilTurnedOff() async throws {
    let window = try #require(NSApp.windows.first { $0.title == "BonairTV" })
    let defaults = UserDefaults.standard
    let saved = defaults.object(forKey: "hideTitleBar")
    defer { defaults.set(saved, forKey: "hideTitleBar") }

    defaults.removeObject(forKey: "hideTitleBar")
    try await Task.sleep(for: .milliseconds(200)) // SwiftUI applies it on its next update
    #expect(window.styleMask.contains(.fullSizeContentView))

    defaults.set(false, forKey: "hideTitleBar")
    try await Task.sleep(for: .milliseconds(200))
    #expect(window.contentLayoutRect == window.contentView?.bounds)
    #expect(window.contentAspectRatio == NSSize(width: 16, height: 9))
}
/// A window like SwiftUI's: titled, with traffic lights and a toolbar. Made in code, so it mustn't be freed on close.
@MainActor private func titledWindow(width: CGFloat) -> NSWindow {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: width * 9 / 16),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.toolbar = NSToolbar(identifier: "test")
    return window
}

@MainActor private func barShows(_ window: NSWindow) -> Bool {
    window.toolbar?.isVisible == true && window.titleVisibility == .visible && !window.titlebarAppearsTransparent
        && window.standardWindowButton(.closeButton)?.isHidden == false
}

/// Hide Title Bar: the picture fills the whole 16:9 window and the bar is gone, until the pointer comes near the top.
/// Turning it off puts the bar back above the picture, the same width, still 16:9.
@MainActor @Test func hiddenTitleBarLeavesTheWholeWindowToThePicture() throws {
    let window = titledWindow(width: 640)
    let hook = MacWindowHook()
    hook.hideTitleBar = true
    window.contentView?.addSubview(hook)
    let content = try #require(window.contentView)

    #expect(window.styleMask.contains(.fullSizeContentView))
    #expect(content.bounds.size == NSSize(width: 640, height: 360))
    #expect(!barShows(window))

    hook.revealed = true
    #expect(barShows(window))
    hook.revealed = false
    #expect(!barShows(window))

    hook.hideTitleBar = false
    #expect(!window.styleMask.contains(.fullSizeContentView))
    #expect(window.contentLayoutRect.size == NSSize(width: 640, height: 360))
    #expect(barShows(window))
}

/// The pointer reveals the hidden bar in a band along the top of the window, as tall as the bar with its toolbar.
@MainActor @Test func pointerNearTheTopRevealsTheBar() throws {
    let hook = MacWindowHook(frame: NSRect(x: 0, y: 0, width: 640, height: 360))
    hook.updateTrackingAreas()
    let area = try #require(hook.trackingAreas.first { $0.options.contains(.mouseEnteredAndExited) })
    #expect(area.rect == NSRect(x: 0, y: 300, width: 640, height: 60))
}

/// Full screen hides the bar by itself (it slides in on hover), so a hidden bar comes back for it; the window hides it
/// again on the way out.
@MainActor @Test func fullScreenGetsTheBarBack() {
    let window = titledWindow(width: 640)
    let hook = MacWindowHook()
    hook.hideTitleBar = true
    window.contentView?.addSubview(hook)

    NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: window)
    #expect(barShows(window))
    NotificationCenter.default.post(name: NSWindow.didExitFullScreenNotification, object: window)
    #expect(!barShows(window))
}
/// #31: in full screen the pointer hides after a few seconds without moving, so it doesn't sit on the picture. A move
/// starts the count again; in a window it never hides.
@MainActor @Test func fullScreenHidesAnIdlePointer() async throws {
    let window = titledWindow(width: 640)
    let hook = MacWindowHook()
    var hidden = 0
    hook.idleDelay = 0.05
    hook.hidePointer = { hidden += 1 }
    window.contentView?.addSubview(hook)
    let move = try #require(NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0,
                                               windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))

    hook.mouseMoved(with: move)
    try await Task.sleep(for: .milliseconds(150))
    #expect(hidden == 0) // in a window

    NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: window)
    try await Task.sleep(for: .milliseconds(150))
    #expect(hidden == 1)

    hook.mouseMoved(with: move) // the pointer is back; count again
    #expect(hidden == 1)
    try await Task.sleep(for: .milliseconds(150))
    #expect(hidden == 2)

    NotificationCenter.default.post(name: NSWindow.didExitFullScreenNotification, object: window)
    hook.mouseMoved(with: move)
    try await Task.sleep(for: .milliseconds(150))
    #expect(hidden == 2)
}
#endif
