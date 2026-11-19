#if os(tvOS)
import Testing
import UIKit
@testable import BonairTV

/// A pan that is always mid-swipe with a fixed translation, so tests can drive RemoteInputView's swipe handler.
private final class FakePan: UIPanGestureRecognizer {
    var t = CGPoint.zero
    override var state: UIGestureRecognizer.State { get { .changed } set {} }
    override func translation(in view: UIView?) -> CGPoint { t }
    override func setTranslation(_ translation: CGPoint, in view: UIView?) { t = translation }
}

/// Beta bug: with the player's menu up, swiping to move through the menu also zapped the channel behind it.
/// The Siri Remote's touches reach this view's pan even when the menu has focus, so a disabled view must drop them.
@MainActor @Test func swipesIgnoredWhileDisabled() {
    let v = RemoteInputView()
    var keys: [RemoteKey] = []
    v.onKey = { keys.append($0) }
    let pan = FakePan()
    let swipeDown = { pan.t = CGPoint(x: 0, y: 300); v.perform(NSSelectorFromString("pan:"), with: pan) }

    swipeDown()
    #expect(keys == [.down]) // enabled: one step of travel is one Down

    keys = []
    v.enabled = false // an action menu is up
    swipeDown()
    #expect(keys == [])
}
#endif
