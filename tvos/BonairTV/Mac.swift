#if os(macOS)
import AppKit
import SwiftUI

// The Mac's side of the Apple TV app: what tvOS gets from the Siri Remote and the focus engine.

/// The Apple TV's 1920×1080 layout, scaled to fit the window and centred on black, so every screen keeps its
/// tvOS sizes. Sets the tvOS body font and TV-style buttons as the defaults inside.
struct TVCanvas<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        GeometryReader { geo in
            content
                .frame(width: 1920, height: 1080)
                .font(Theme.body)
                .buttonStyle(TVButtonStyle())
                .scaleEffect(canvasScale(geo.size))
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(.black)
    }
}

/// tvOS's look for a plain button: a plate that lights up in the accent colour when focused.
struct TVButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Plate(configuration: configuration) }

    private struct Plate: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label
                .padding(.horizontal, 32)
                .padding(.vertical, 18)
                .foregroundStyle(focused ? Theme.onPrimary : Theme.onSurface)
                .background(focused ? Theme.primary : Theme.surfaceVariant, in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
                .scaleEffect(configuration.isPressed ? 0.97 : focused ? 1.03 : 1)
                .animation(.easeOut(duration: 0.12), value: focused)
        }
    }
}

/// The window's shape, title bar and level. The picture is 16:9, the shape of the TV layout, so it never letterboxes
/// outside full screen, and the title bar sits above it, never over it. Keep on Top (#10) floats the window above other
/// apps' windows, for a game in a corner while you work. Hide Title Bar gives the whole window to the picture, and the
/// bar comes back over it while the pointer is near the top. Full screen hides the bar on its own (it slides in on hover).
struct MacWindow: NSViewRepresentable {
    var keepOnTop = false
    var hideTitleBar = false

    func makeNSView(context: Context) -> MacWindowHook { MacWindowHook() }
    func updateNSView(_ v: MacWindowHook, context: Context) {
        v.keepOnTop = keepOnTop
        v.hideTitleBar = hideTitleBar
    }
}

final class MacWindowHook: NSView {
    var keepOnTop = false {
        didSet { applyLevel() }
    }
    var hideTitleBar = false {
        didSet { if hideTitleBar != oldValue { applyChrome() } }
    }
    /// The pointer is in the band along the top where a hidden bar comes back.
    var revealed = false {
        didSet { if revealed != oldValue { applyChrome() } }
    }
    private var fullScreen = false
    /// #31: in full screen the pointer hides after this long without moving, so it doesn't sit on the picture.
    var idleDelay: TimeInterval = 3
    var hidePointer: () -> Void = { NSCursor.setHiddenUntilMouseMoves(true) } // back on the next move
    private var idleTimer: Timer?

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        NotificationCenter.default.removeObserver(self)
        guard let newWindow else { return }
        NotificationCenter.default.addObserver(
            self, selector: #selector(enterFullScreen), name: NSWindow.willEnterFullScreenNotification, object: newWindow)
        NotificationCenter.default.addObserver(
            self, selector: #selector(exitFullScreen), name: NSWindow.didExitFullScreenNotification, object: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.contentAspectRatio = NSSize(width: 16, height: 9)
        applyChrome()
        applyLevel()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        let band: CGFloat = 60 // the title bar with its toolbar, and a little more
        addTrackingArea(NSTrackingArea(rect: NSRect(x: 0, y: bounds.height - band, width: bounds.width, height: band),
                                       options: [.mouseEnteredAndExited, .activeAlways], owner: self))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { revealed = true }
    override func mouseExited(with event: NSEvent) { revealed = false }
    override func mouseMoved(with event: NSEvent) { restartIdleTimer() }

    @objc private func enterFullScreen() {
        fullScreen = true
        applyChrome()
        restartIdleTimer()
    }

    @objc private func exitFullScreen() {
        fullScreen = false
        applyChrome()
        restartIdleTimer()
    }

    private func restartIdleTimer() {
        idleTimer?.invalidate()
        idleTimer = nil
        guard fullScreen else { return }
        idleTimer = Timer.scheduledTimer(withTimeInterval: idleDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.hidePointer() }
        }
    }

    private func applyChrome() {
        guard let window else { return }
        let show = fullScreen || !hideTitleBar || revealed
        window.titlebarAppearsTransparent = !show
        window.titleVisibility = show ? .visible : .hidden
        window.toolbar?.isVisible = show
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(button)?.isHidden = !show
        }
        if !fullScreen, window.styleMask.contains(.fullSizeContentView) != hideTitleBar {
            // SwiftUI puts the content under the title bar. While the bar shows, the picture goes below it instead, so
            // the bar never hides the top of it. Either way the picture keeps its width and stays 16:9. After the bar's
            // parts above: showing the toolbar changes the window's size.
            window.styleMask.formSymmetricDifference(.fullSizeContentView)
            window.setContentSize(NSSize(width: window.frame.width, height: window.frame.width * 9 / 16))
        }
    }

    private func applyLevel() { window?.level = keepOnTop ? .floating : .normal }
}

/// keyList on the Mac. It reads key events itself: SwiftUI's onKeyPress never sees the arrows or Return while a
/// focusable list button has focus (found in Mac UI testing). Esc is left alone (onExitCommand); Space is swallowed.
struct KeyList<K: Hashable>: ViewModifier {
    let keys: [K]
    let focus: FocusState<K?>.Binding
    let horizontal: Bool
    let onExit: ((MoveDirection) -> Void)?
    let activate: (K) -> Void
    @State private var monitor = KeyListMonitor<K>()

    func body(content: Content) -> some View {
        // A reference the event monitor reads at key time, so it always has this render's list and closures.
        monitor.keys = keys
        monitor.horizontal = horizontal
        monitor.onExit = onExit
        monitor.activate = activate
        monitor.getFocus = { focus.wrappedValue }
        monitor.setFocus = { focus.wrappedValue = $0 }
        return content
            .onAppear { monitor.start() }
            .onDisappear { monitor.stop() }
    }
}

final class KeyListMonitor<K: Hashable> {
    var keys: [K] = []
    var horizontal = false
    var onExit: ((MoveDirection) -> Void)?
    var activate: (K) -> Void = { _ in }
    var getFocus: () -> K? = { nil }
    var setFocus: (K) -> Void = { _ in }
    private var token: Any?

    func start() {
        if token == nil { token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in self?.handle(e) ?? e } }
    }

    func stop() {
        if let token { NSEvent.removeMonitor(token) }
        token = nil
    }

    /// nil when the key was used; the event, to pass it on, otherwise.
    func handle(_ e: NSEvent) -> NSEvent? {
        // The guide grid or a text field (its field editor) has the keyboard, say after a click, even if SwiftUI
        // hasn't cleared this list's focus (#21): the keys are theirs.
        if let r = e.window?.firstResponder, r is RemoteInputView || r is NSText { return e }
        // A focus that isn't one of today's keys is stale (the list just changed): leave it alone.
        guard let current = getFocus(), keys.contains(current), e.modifierFlags.isDisjoint(with: [.command, .option, .control]) else {
            return e
        }
        let d: MoveDirection
        switch remoteKey(keyCode: e.keyCode) {
        case .select:
            if !e.isARepeat { activate(current) }
            return nil
        case .up: d = .up
        case .down: d = .down
        case .left: d = .left
        case .right: d = .right
        case .menu: return nil // Space: tvOS's Play/Pause does nothing in a list, and here it would press the focused button
        case nil: return e
        }
        switch nextFocus(keys, from: current, d, horizontal: horizontal) {
        case .to(let k):
            setFocus(k)
            return nil
        case .exit(let d):
            guard let onExit else { return e }
            onExit(d)
            return nil
        case .stay:
            return e
        }
    }
}

/// Sleep, the lock screen and the screensaver as one `paused` for the video surfaces (see PauseReasons).
@Observable
final class MacLifecycle {
    static let shared = MacLifecycle()
    private(set) var paused = false
    @ObservationIgnored private var reasons = PauseReasons()
    @ObservationIgnored private var observers: [AnyObject] = []

    init(workspace: NotificationCenter = NSWorkspace.shared.notificationCenter,
         distributed: NotificationCenter = DistributedNotificationCenter.default()) {
        let watch: [(NotificationCenter, Notification.Name, PauseReason, Bool)] = [
            (workspace, NSWorkspace.willSleepNotification, .sleep, true),
            (workspace, NSWorkspace.didWakeNotification, .sleep, false),
            (distributed, Notification.Name("com.apple.screenIsLocked"), .locked, true),
            (distributed, Notification.Name("com.apple.screenIsUnlocked"), .locked, false),
            (distributed, Notification.Name("com.apple.screensaver.didstart"), .screensaver, true),
            (distributed, Notification.Name("com.apple.screensaver.didstop"), .screensaver, false),
        ]
        for (center, name, reason, on) in watch {
            // Both centres deliver on the main thread, where this was made.
            let fire: () -> Void = { [weak self] in MainActor.assumeIsolated { self?.update(reason, on) } }
            if let distributed = center as? DistributedNotificationCenter {
                observers.append(DistributedObserver(distributed, name, block: fire))
            } else { // NSWorkspace's centre, or a test's
                observers.append(center.addObserver(forName: name, object: nil, queue: nil) { _ in fire() })
            }
        }
    }

    private func update(_ r: PauseReason, _ on: Bool) {
        switch reasons.set(r, on) {
        case .stop: paused = true
        case .resume: paused = false
        case nil: break
        }
    }
}

/// Calls `block` on a distributed notification, even while the app isn't in front: AppKit holds distributed
/// notifications back from inactive apps by default, and a screen locked while BonairTV plays behind another app
/// must still stop its streams.
final class DistributedObserver: NSObject {
    private let center: DistributedNotificationCenter
    private let block: () -> Void

    init(_ center: DistributedNotificationCenter, _ name: Notification.Name, block: @escaping () -> Void) {
        self.center = center
        self.block = block
        super.init()
        center.addObserver(self, selector: #selector(fire), name: name, object: nil, suspensionBehavior: .deliverImmediately)
    }

    deinit { center.removeObserver(self) }

    @objc private func fire(_ n: Notification) { block() }
}

/// One window, and closing it quits: that stops every stream, which frees the provider's connection slots.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

extension RemoteInput: NSViewRepresentable {
    func makeNSView(context: Context) -> RemoteInputView { RemoteInputView() }

    func updateNSView(_ v: RemoteInputView, context: Context) {
        v.onKey = onKey
        v.canLeave = canLeave
        v.onFocus = onFocus
        v.onLeave = onLeave
        v.onClick = onClick
        v.enabled = enabled
        v.takeFocus = takeFocus
    }
}

/// The Mac twin of tvOS's RemoteInputView: the keyboard, trackpad scrolling and clicks become the same RemoteKeys.
/// - Arrows, Return and Space (see remoteKey) while it has keyboard focus. Unmapped keys, Esc included, go on.
/// - Trackpad or mouse-wheel scrolling: a direction per step of travel. The glide after a flick is ignored,
///   because each zap opens a provider stream.
/// - Clicks are reported to the screen, which knows what's under the pointer. ⌃-click is a right-click.
/// It takes keyboard focus when it appears, when re-enabled and when `takeFocus` changes, and gives it up when
/// disabled (an action menu is up), so the menu can have it.
final class RemoteInputView: NSView {
    var onKey: (RemoteKey) -> Void = { _ in }
    var canLeave: (RemoteKey) -> Bool = { _ in false }
    var onFocus: (Bool) -> Void = { _ in }
    var onLeave: (RemoteKey) -> Void = { _ in }
    var onClick: (CGPoint, Bool) -> Void = { _, _ in }
    var enabled = true {
        didSet {
            guard enabled != oldValue else { return }
            if enabled { focus() } else if window?.firstResponder === self { window?.makeFirstResponder(nil) }
        }
    }
    var takeFocus = 0 {
        didSet { if takeFocus != oldValue { focus() } }
    }

    private var stepper = ScrollStepper()

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { enabled }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focus()
    }

    private func focus() {
        if enabled, let window, window.firstResponder !== self { window.makeFirstResponder(self) }
    }

    override func becomeFirstResponder() -> Bool {
        onFocus(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        onFocus(false)
        return true
    }

    override func keyDown(with e: NSEvent) {
        guard enabled, let k = remoteKey(keyCode: e.keyCode) else { return super.keyDown(with: e) }
        if e.isARepeat && (k == .select || k == .menu) { return } // holding Return or Space: once
        send(k)
    }

    override func scrollWheel(with e: NSEvent) {
        guard enabled, e.momentumPhase.isEmpty else { return }
        if e.phase == .began { stepper.reset() }
        if let k = stepper.feed(dx: e.scrollingDeltaX, dy: e.scrollingDeltaY, precise: e.hasPreciseScrollingDeltas) { send(k) }
    }

    /// A key for the screen, or, in a direction we may leave in, focus moves out (tvOS's focus engine does this).
    private func send(_ k: RemoteKey) {
        if canLeave(k) {
            window?.makeFirstResponder(nil)
            onLeave(k)
        } else {
            onKey(k)
        }
    }

    override func mouseDown(with e: NSEvent) { click(e, right: e.modifierFlags.contains(.control)) }
    override func rightMouseDown(with e: NSEvent) { click(e, right: true) }

    private func click(_ e: NSEvent, right: Bool) {
        guard enabled, bounds.width > 0, bounds.height > 0 else { return }
        focus()
        let p = convert(e.locationInWindow, from: nil)
        onClick(CGPoint(x: p.x / bounds.width, y: p.y / bounds.height), right)
    }
}
#endif
