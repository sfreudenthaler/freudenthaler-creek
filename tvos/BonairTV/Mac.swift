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

/// Keeps the window 16:9, the shape of the TV layout, so it never letterboxes outside full screen.
struct MacWindow: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { WindowHook() }
    func updateNSView(_ v: NSView, context: Context) {}

    private final class WindowHook: NSView {
        override func viewDidMoveToWindow() {
            window?.contentAspectRatio = NSSize(width: 16, height: 9)
        }
    }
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
        v.enabled = enabled
    }
}

/// The Mac twin of tvOS's RemoteInputView: keyboard, trackpad and clicks become RemoteKeys.
final class RemoteInputView: NSView {
    var onKey: (RemoteKey) -> Void = { _ in }
    var canLeave: (RemoteKey) -> Bool = { _ in false }
    var onFocus: (Bool) -> Void = { _ in }
    var enabled = true
}
#endif
