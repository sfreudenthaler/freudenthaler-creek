#if os(macOS)
import AppKit
import Testing
@testable import BonairTV

/// A RemoteInputView filling a borderless window, recording what it reports.
@MainActor private final class Rig {
    let view = RemoteInputView()
    let window: NSWindow
    var keys: [RemoteKey] = []
    var left: [RemoteKey] = []
    var clicks: [(CGPoint, Bool)] = []

    init(size: NSSize = NSSize(width: 200, height: 100)) {
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        view.onKey = { [unowned self] in keys.append($0) }
        view.onLeave = { [unowned self] in left.append($0) }
        view.onClick = { [unowned self] in clicks.append(($0, $1)) }
    }

    func key(_ code: UInt16, repeat r: Bool = false) {
        view.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                            context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: r, keyCode: code)!)
    }

    /// A trackpad scroll of dy points; with momentum, it's the glide after the fingers lift.
    func scroll(dy: Int32, momentum: Bool = false) {
        let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: 0, wheel3: 0)!
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        if momentum { cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 2) } // kCGMomentumScrollPhaseContinue
        view.scrollWheel(with: NSEvent(cgEvent: cg)!)
    }

    /// A click at a point in window coordinates (origin bottom-left).
    func click(_ type: NSEvent.EventType, at p: NSPoint) {
        let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                   context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        type == .rightMouseDown ? view.rightMouseDown(with: e) : view.mouseDown(with: e)
    }
}

/// Holding Return or Space must not play twice or flicker the menu; held arrows still repeat.
@MainActor @Test func selectAndMenuIgnoreKeyRepeat() {
    let r = Rig()
    r.key(36)
    r.key(36, repeat: true)
    r.key(49, repeat: true)
    r.key(125, repeat: true)
    #expect(r.keys == [.select, .down])
}

/// Each zap opens a provider stream: the glide after a flick must not keep zapping.
@MainActor @Test func momentumScrollIgnored() {
    let r = Rig()
    r.scroll(dy: -300, momentum: true)
    #expect(r.keys == [])
    r.scroll(dy: -300)
    #expect(r.keys == [.down])
}

/// With an action menu up, the menu owns input: nothing reaches the screen behind it.
@MainActor @Test func disabledViewIgnoresEverything() {
    let r = Rig()
    r.view.enabled = false
    r.key(125)
    r.scroll(dy: -300)
    r.click(.leftMouseDown, at: NSPoint(x: 10, y: 10))
    #expect(r.keys == [])
    #expect(r.clicks.isEmpty)
}

@MainActor @Test func leavingCallsOnLeave() {
    let r = Rig()
    r.view.canLeave = { $0 == .left }
    r.key(123)
    #expect(r.left == [.left])
    #expect(r.keys == [])
}

@MainActor @Test func rightClickReportsNormalizedPoint() {
    let r = Rig()
    r.click(.rightMouseDown, at: NSPoint(x: 50, y: 25)) // view point (50, 75) from the top
    #expect(r.clicks.count == 1)
    #expect(r.clicks.first?.0 == CGPoint(x: 0.25, y: 0.75))
    #expect(r.clicks.first?.1 == true)
}

@MainActor @Test func lifecycleFollowsLockNotifications() {
    let workspace = NotificationCenter(), distributed = NotificationCenter()
    let life = MacLifecycle(workspace: workspace, distributed: distributed)
    #expect(!life.paused)
    distributed.post(name: Notification.Name("com.apple.screenIsLocked"), object: nil)
    #expect(life.paused)
    workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
    workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
    #expect(life.paused) // woke at the lock screen
    distributed.post(name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
    #expect(!life.paused)
}

/// Records how observers register, instead of delivering anything.
private final class SpyCenter: DistributedNotificationCenter {
    var behaviors: [DistributedNotificationCenter.SuspensionBehavior] = []
    override func addObserver(_ observer: Any, selector: Selector, name: NSNotification.Name?, object: String?,
                              suspensionBehavior: DistributedNotificationCenter.SuspensionBehavior) {
        behaviors.append(suspensionBehavior)
    }
}

/// Final review: AppKit holds distributed notifications back from an app that isn't in front ("NSApplication
/// automatically suspends distributed notification delivery when the application is not active"), so the screen
/// locking while BonairTV played behind another app went unnoticed. The lock and screensaver observers must ask for
/// immediate delivery. (A process can't post itself a held-back notification, so this checks the registration.)
@MainActor @Test func lockObserversDeliverWhileInBackground() {
    let spy = SpyCenter()
    let life = MacLifecycle(workspace: NotificationCenter(), distributed: spy)
    #expect(spy.behaviors == Array(repeating: .deliverImmediately, count: 4))
    withExtendedLifetime(life) {}
}
#endif
