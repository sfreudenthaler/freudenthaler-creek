import SwiftUI
#if os(tvOS)
import UIKit

typealias PlatformImage = UIImage

extension Image {
    init(platformImage: PlatformImage) { self.init(uiImage: platformImage) }
}
#else
import AppKit

typealias PlatformImage = NSImage

extension Image {
    init(platformImage: PlatformImage) { self.init(nsImage: platformImage) }
}
#endif

// Port of Ui.kt plus the theme from MainActivity.kt: shared colours, the action menu, time labels and channel logos.

/// CreekColors from the Fire TV app.
enum Theme {
    static let primary = Color(hex: 0x3FA7D6)
    static let onPrimary = Color(hex: 0x00202E)
    static let primaryContainer = Color(hex: 0x0D3B52)
    static let onPrimaryContainer = Color(hex: 0xCDEBF9)
    static let secondaryContainer = Color(hex: 0x1C2B34)
    static let background = Color(hex: 0x080B0D)
    static let surface = Color(hex: 0x11171B)
    static let onSurface = Color(hex: 0xE3E8EC)
    static let surfaceVariant = Color(hex: 0x1B242A)
    static let onSurfaceVariant = Color(hex: 0xA3B0B9)
    static let error = Color(hex: 0xFF8A80)
    static let border = Color(hex: 0x3A4852)

    // Text styles. The Mac lays the screens out on the Apple TV's 1920×1080 canvas, and its own styles are about a
    // third the size, so it uses tvOS's point sizes.
    #if os(tvOS)
    static let title = Font.title
    static let title2 = Font.title2
    static let title3 = Font.title3
    static let headline = Font.headline
    static let body = Font.body
    static let callout = Font.callout
    static let caption = Font.caption
    #else
    static let title = Font.system(size: 76, weight: .medium)
    static let title2 = Font.system(size: 57, weight: .medium)
    static let title3 = Font.system(size: 48, weight: .medium)
    static let headline = Font.system(size: 38, weight: .semibold)
    static let body = Font.system(size: 29)
    static let callout = Font.system(size: 31)
    static let caption = Font.system(size: 25, weight: .medium)
    #endif
}

/// How much the Mac scales the Apple TV's 1920×1080 layout to fit a window of this size.
nonisolated func canvasScale(_ size: CGSize) -> CGFloat { min(size.width / 1920, size.height / 1080) }

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

struct MenuAction {
    let label: String
    let run: () -> Void
}

/// A modal list of actions over the current screen. Focus starts on the first action and stays inside;
/// Back dismisses. Choosing an action runs it, then dismisses.
struct ActionMenu: View {
    let title: String
    let actions: [MenuAction]
    let onDismiss: () -> Void
    @FocusState private var focused: Int?

    var body: some View {
        ZStack {
            Color.black.opacity(0.65).ignoresSafeArea()
            #if os(macOS)
                .onTapGesture(perform: onDismiss) // a click outside the menu closes it
            #endif
            VStack(alignment: .leading, spacing: 12) {
                Text(title)
                    .font(Theme.title3)
                    .foregroundStyle(Theme.onSurface)
                    .lineLimit(2)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
                ForEach(actions.indices, id: \.self) { i in
                    Button {
                        actions[i].run()
                        onDismiss()
                    } label: {
                        Text(actions[i].label).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .macFocusable()
                    .focused($focused, equals: i)
                }
            }
            .padding(32)
            .frame(width: 880)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 32))
            .overlay(RoundedRectangle(cornerRadius: 32).stroke(Theme.border, lineWidth: 2))
            .focusSection()
            .keyList(Array(actions.indices), focus: $focused) { i in
                actions[i].run()
                onDismiss()
            }
        }
        .onExitCommand(perform: onDismiss)
        .defaultFocus($focused, 0)
        .onAppear { focused = 0 }
    }
}

// MARK: Mac keyboard focus

/// The stack for a focusable list inside a ScrollView: lazy on tvOS, where the focus engine scrolls and only visible
/// rows need to exist; every row built on the Mac, where keyList moves focus itself and a row not built yet can't
/// take it.
struct ListStack<Content: View>: View {
    var spacing: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: spacing) { content }
        #else
        LazyVStack(alignment: .leading, spacing: spacing) { content }
        #endif
    }
}

nonisolated enum MoveDirection { case up, down, left, right }

nonisolated enum FocusStep<K: Hashable>: Equatable { case to(K), exit(MoveDirection), stay }

/// Where focus goes from `from` in a list of `keys` laid out in order, down (or right when horizontal): the
/// neighbour along the list, or out of it past either end or sideways. Nothing focused yet: the first key.
nonisolated func nextFocus<K: Hashable>(_ keys: [K], from: K?, _ d: MoveDirection, horizontal: Bool = false) -> FocusStep<K> {
    guard let first = keys.first else { return .stay }
    guard let from, let i = keys.firstIndex(of: from) else { return .to(first) }
    switch d {
    case horizontal ? .left : .up: return i > 0 ? .to(keys[i - 1]) : .exit(d)
    case horizontal ? .right : .down: return i < keys.count - 1 ? .to(keys[i + 1]) : .exit(d)
    default: return .exit(d)
    }
}

extension View {
    /// The Mac's stand-in for tvOS's focus engine in a list of buttons. The arrow keys move `focus` through `keys`
    /// (Up/Down, or Left/Right when horizontal) and Return activates the focused key. A move out of the list goes to
    /// `onExit` when there is one; otherwise the key goes on. It acts only while one of its keys has focus, so a text
    /// field keeps its own keys. tvOS's focus engine already does all this, so there it changes nothing.
    @ViewBuilder
    func keyList<K: Hashable>(_ keys: [K], focus: FocusState<K?>.Binding, horizontal: Bool = false,
                              onExit: ((MoveDirection) -> Void)? = nil, activate: @escaping (K) -> Void) -> some View {
        #if os(macOS)
        modifier(KeyList(keys: keys, focus: focus, horizontal: horizontal, onExit: onExit, activate: activate))
        #else
        self
        #endif
    }

    /// Mac: keeps this ScrollView's keyboard-focused row in view (tvOS's focus engine scrolls by itself). Rows need
    /// an `.id` equal to their focus value.
    @ViewBuilder
    func scrollsToFocus<K: Hashable>(_ focus: K?) -> some View {
        #if os(macOS)
        ScrollViewReader { proxy in
            onChange(of: focus) { _, k in
                if let k { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(k) } }
            }
        }
        #else
        self
        #endif
    }

    /// Lets a button take keyboard focus on the Mac without the system's Full Keyboard Access setting, showing focus
    /// the tvOS way (TVButtonStyle, RailStyle) instead of a focus ring. tvOS buttons are always focusable.
    @ViewBuilder
    func macFocusable() -> some View {
        #if os(macOS)
        focusable(interactions: .activate).focusEffectDisabled()
        #else
        self
        #endif
    }
}

private nonisolated let hhmmFormat: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm"
    return f
}()

private nonisolated let dayFormat: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "EEE d MMM"
    return f
}()

nonisolated func hhmm(_ ms: Int64) -> String { hhmmFormat.string(from: Date(timeIntervalSince1970: Double(ms) / 1000)) }
nonisolated func dayLabel(_ ms: Int64) -> String { dayFormat.string(from: Date(timeIntervalSince1970: Double(ms) / 1000)) }

/// A channel logo loaded through the app's session, so the "Allow invalid certificates" setting applies to logos too.
struct Logo: View {
    let url: String?
    let session: URLSession
    @State private var image: PlatformImage?

    var body: some View {
        ZStack {
            if let image { Image(platformImage: image).resizable().scaledToFit() }
        }
        .task(id: url) { image = await LogoCache.load(url, session) }
    }
}

private enum LogoCache {
    static let cache: NSCache<NSString, PlatformImage> = {
        let c = NSCache<NSString, PlatformImage>()
        c.countLimit = 600
        return c
    }()

    static func load(_ url: String?, _ session: URLSession) async -> PlatformImage? {
        guard let url, let u = URL(string: url), u.scheme?.hasPrefix("http") == true else { return nil }
        if let hit = cache.object(forKey: url as NSString) { return hit }
        guard let data = try? await fetch(session, u, timeout: 15), let img = PlatformImage(data: data) else { return nil }
        cache.setObject(img, forKey: url as NSString)
        return img
    }
}

// MARK: Siri Remote input

nonisolated enum RemoteKey { case up, down, left, right, select, menu }

/// One focusable UIKit view that turns Siri Remote input into keys, for screens that own their focus state
/// (guide grid, player, multi-view), the way the Fire TV screens read raw D-pad keys:
/// - clickpad / arrow presses and touch-surface swipes → up/down/left/right
/// - select → .select on release; holding select 0.5 s or pressing Play/Pause → .menu (the Fire TV ☰ button)
/// - Back is passed on, so SwiftUI's onExitCommand handles it.
/// Focus only leaves in a direction [canLeave] allows (e.g. Left from the first guide cell to the rail).
/// SwiftUI owns focus placement and ignores UIKit focus requests, so a screen brings focus here by making
/// this the only focusable view (see GuideScreen's railEnabled). The focus engine also skips views covered by
/// another UIKit view, so keep this above any video layer.
struct RemoteInput {
    var enabled = true
    var canLeave: (RemoteKey) -> Bool = { _ in false }
    var onFocus: (Bool) -> Void = { _ in }
    // Mac only (tvOS's focus engine and remote cover these):
    /// Called after focus leaves in a direction `canLeave` allowed.
    var onLeave: (RemoteKey) -> Void = { _ in }
    /// A click at a point in the view, from 0 to 1 on each axis with y growing down, and whether it was a right-click.
    var onClick: (CGPoint, Bool) -> Void = { _, _ in }
    /// Each change takes keyboard focus back to this view.
    var takeFocus = 0
    let onKey: (RemoteKey) -> Void
}

/// The Mac's keys for the remote's buttons. Esc isn't here: it goes on to SwiftUI's onExitCommand, which is Back.
nonisolated func remoteKey(keyCode: UInt16) -> RemoteKey? {
    switch keyCode {
    case 123: .left
    case 124: .right
    case 125: .down
    case 126: .up
    case 36, 76: .select // Return, keypad Enter
    case 49: .menu // Space, like the remote's Play/Pause
    default: nil
    }
}

/// Turns trackpad and mouse-wheel scrolling into direction keys, the way RemoteInputView's pan turns swipes into them.
/// Directions follow the content: content moving up (dy < 0) means going down the list, whatever the user's
/// natural-scrolling setting, because scrollingDelta already accounts for it.
nonisolated struct ScrollStepper {
    var step: CGFloat = 120
    private var travel = CGPoint.zero

    mutating func reset() { travel = .zero }

    /// A key once a precise (trackpad) scroll has travelled `step`; one key per notch for a mouse wheel.
    mutating func feed(dx: CGFloat, dy: CGFloat, precise: Bool) -> RemoteKey? {
        if !precise {
            if dy != 0, abs(dy) >= abs(dx) { return dy > 0 ? .up : .down }
            if dx != 0 { return dx > 0 ? .left : .right }
            return nil
        }
        travel.x += dx
        travel.y += dy
        var k: RemoteKey?
        if abs(travel.y) >= step, abs(travel.y) > abs(travel.x) { k = travel.y > 0 ? .up : .down }
        if abs(travel.x) >= step, abs(travel.x) >= abs(travel.y) { k = travel.x > 0 ? .left : .right }
        if k != nil { travel = .zero }
        return k
    }
}

#if os(tvOS)
extension RemoteInput: UIViewRepresentable {
    func makeUIView(context: Context) -> RemoteInputView { RemoteInputView() }

    func updateUIView(_ v: RemoteInputView, context: Context) {
        v.onKey = onKey
        v.canLeave = canLeave
        v.onFocus = onFocus
        v.enabled = enabled
    }
}

final class RemoteInputView: UIView {
    var onKey: (RemoteKey) -> Void = { _ in }
    var canLeave: (RemoteKey) -> Bool = { _ in false }
    var onFocus: (Bool) -> Void = { _ in }
    var enabled = true {
        didSet {
            // Disabled while an action menu is up: let focus go to it.
            if oldValue && !enabled && isFocused { setNeedsFocusUpdate() }
        }
    }

    private var handled = Set<UIPress>()
    private var longPress: Timer?
    private var longFired = false
    private var swipe = CGPoint.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
        addGestureRecognizer(pan)
    }

    required init?(coder: NSCoder) { fatalError("unused") }

    override var canBecomeFocused: Bool { enabled }

    override func shouldUpdateFocus(in context: UIFocusUpdateContext) -> Bool {
        guard enabled, context.previouslyFocusedItem === self, context.nextFocusedItem != nil else { return true }
        switch context.focusHeading {
        case .left: return canLeave(.left)
        case .right: return canLeave(.right)
        case .up: return canLeave(.up)
        case .down: return canLeave(.down)
        default: return false
        }
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        if context.nextFocusedItem === self { onFocus(true) } else if context.previouslyFocusedItem === self { onFocus(false) }
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var rest = Set<UIPress>()
        for p in presses {
            switch p.type {
            case .upArrow, .downArrow, .leftArrow, .rightArrow:
                let k = Self.key(p.type)
                // A direction we may leave in goes to the focus engine, which moves focus out.
                if canLeave(k) { rest.insert(p) } else { handled.insert(p); onKey(k) }
            case .select:
                handled.insert(p)
                longFired = false
                longPress = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
                    self?.longFired = true
                    self?.onKey(.menu)
                }
            case .playPause:
                handled.insert(p)
                onKey(.menu)
            default:
                rest.insert(p) // Back, and anything else, goes up to SwiftUI
            }
        }
        if !rest.isEmpty { super.pressesBegan(rest, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        finish(presses, event, cancelled: false)
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        finish(presses, event, cancelled: true)
    }

    private func finish(_ presses: Set<UIPress>, _ event: UIPressesEvent?, cancelled: Bool) {
        var rest = Set<UIPress>()
        for p in presses {
            guard handled.remove(p) != nil else { rest.insert(p); continue }
            if p.type == .select {
                longPress?.invalidate()
                // Act on release, so the next screen never gets half a press.
                if !longFired && !cancelled { onKey(.select) }
            }
        }
        if rest.isEmpty { return }
        if cancelled { super.pressesCancelled(rest, with: event) } else { super.pressesEnded(rest, with: event) }
    }

    /// Touch-surface swipes: one key per `step` of travel, so a long swipe moves several rows.
    @objc private func pan(_ g: UIPanGestureRecognizer) {
        if g.state == .began { swipe = .zero }
        // The remote's touches reach this view even while an action menu has focus: those swipes are the menu's.
        guard enabled, g.state == .changed else { return }
        let t = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        swipe.x += t.x
        swipe.y += t.y
        let step: CGFloat = 240 // ponytail: 160 was twitchy on a real Siri Remote; 240 felt right in beta
        var k: RemoteKey?
        if abs(swipe.y) >= step, abs(swipe.y) > abs(swipe.x) { k = swipe.y > 0 ? .down : .up }
        if abs(swipe.x) >= step, abs(swipe.x) >= abs(swipe.y) { k = swipe.x > 0 ? .right : .left }
        guard let k else { return }
        swipe = .zero
        // When we may leave in this direction, the focus engine is already moving focus with the same swipe.
        if !canLeave(k) { onKey(k) }
    }

    private static func key(_ t: UIPress.PressType) -> RemoteKey {
        switch t {
        case .upArrow: .up
        case .downArrow: .down
        case .leftArrow: .left
        default: .right
        }
    }
}
#endif
