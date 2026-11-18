#if os(macOS)
import AppKit
import SwiftUI

// The Mac's side of the Apple TV app: what tvOS gets from the Siri Remote and the focus engine.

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
