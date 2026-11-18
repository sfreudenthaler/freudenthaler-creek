# BonairTV for Mac: design

## Why
The user wants to watch BonairTV on their MacBook (Apple Silicon, macOS 27) when the laptop is the only screen they have. The Fire TV and Apple TV apps cover the rooms with TVs.

## What
The Apple TV app (`tvos/`, see `2026-11-07-tvos-port-design.md`), running in a Mac window. It has the same guide grid, full-screen player, quad and picture-in-picture multi-view, ☰ menus, search, settings and sign-in, and it looks the same. It's driven with the keyboard, the mouse or trackpad clicks, and trackpad scrolling, instead of the Siri Remote.

## Goals
- Everything the Apple TV app does, at the same layout, in a resizable window or in full screen.
- Usable with the keyboard alone. Watching also works with the trackpad alone: browsing the guide, playing, zapping, multi-view, ☰ menus and Back. Typing at sign-in and in search needs the keyboard, as do the settings' EPG offset (Left/Right) and the other settings rows.
- Install once from this Mac and keep it. There's no 7-day expiry and no weekly reinstall.
- Fixes to the shared screens land in the Apple TV and Mac apps together.

## Non-goals
- A Mac-style interface (sidebar, channel list, floating video window). The user considered this and chose the TV app in a window.
- macOS's own picture-in-picture or always-on-top window. The app's own PiP stays.
- Menu-bar commands for channels or playback.
- Distribution to other Macs: no notarization, no App Store, no download on the release.
- iPhone or iPad.
- Syncing favorites, recents or sign-in with the Apple TVs. The Mac signs in once on its own.
- Anything other than HLS. Playback is the same as on the Apple TV.

## Anti-goals (it fails even if it works)
- Any change in how the Apple TV app looks or behaves. All 9 tvOS UI tests and 37 unit tests must still pass.
- A Mac app that stops opening after 7 days, or that asks for Keychain access on every launch or after every reinstall.
- Streams that keep running after the window is closed. They would hold provider slots, and the plan allows 4.
- Text that's too small to read at the default window size.

## Constraints
- No sudo, and `xcode-select` is never switched. Scripts set `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.
- Signing uses the user's free Personal Team (in the git-ignored `tvos/Local.xcconfig`). The paid team has expired.
- Logs and errors never contain stream URLs or field text, because they carry the credentials.
- Swift 5 mode with MainActor default isolation and a `nonisolated` data layer, as in the tvOS app.
- The provider is plain HTTP on an IP address, so the shared `Info.plist`'s `NSAllowsArbitraryLoads` applies to the Mac too.

## Approaches
1. **The TV app in a window (chosen by the user).** Share the screens and add Mac input. Almost all code is shared, and it feels like a TV app on a laptop.
2. **A Mac-style app.** Share only the data layer and player, and write new Mac screens. That's more work and two interfaces to keep in step. The user rejected it.

How to share the code (my call): make the existing `BonairTV` target and its unit-test target **multiplatform** (tvOS + macOS) in `tvos/BonairTV.xcodeproj`, with `#if os(macOS)` / `#if os(tvOS)` only where the platforms differ. The other option, a second target listing the same files, means two sets of build settings to keep in step. The folder stays `tvos/` to avoid a rename across the repo, the README and the scripts.

## Decisions made with the user
- It's the Apple TV app in a window, not a Mac-style app.
- It's a native Mac app built from this repo.

## Builder's calls (my defaults; change if needed)
**Layout and size.** Every screen keeps laying out on a fixed 1920×1080-point canvas, the Apple TV's, scaled to fit the window. That way none of the 47 fixed sizes need retuning. macOS's built-in text styles are about a third of tvOS's, so on the Mac the fonts the screens use (`.callout`, `.title3`, `.title2`, `.caption`, `.headline`, `.title`) map to the tvOS point sizes through one small helper. On tvOS they stay as they are. The window keeps 16:9 (default 1280×720, minimum 960×540), and full screen works through the green button or ⌃⌘F. At 1280 wide, `.callout` text renders at about 21 pt.

**Keyboard.** The Mac twin of `RemoteInputView` is an `NSView` that takes key focus and sends the same `RemoteKey`s:

| Key | Does |
|-----|------|
| Arrow keys | up / down / left / right |
| Return or Enter | select |
| Space | ☰ menu (the Play/Pause button on the Apple TV) |
| Esc | Back (reaches SwiftUI's `onExitCommand`) |

Holding Return doesn't open the menu: Space and right-click cover it.

**Trackpad.** A two-finger scroll gives direction keys with a step size, like Siri Remote swipes, and it ignores scrolls while a menu is up (the 1.0.1 fix). A click on a guide row focuses that row and plays it, the same as select. A right-click focuses the item under the pointer and opens its ☰ menu.

In multi-view:
- A click on an unfocused tile focuses it.
- A click on the focused tile selects it, as Return does.
- A right-click opens the tile's menu.

In the player, a click selects and a right-click opens the menu.

Back without a keyboard:
- A ‹ Back button sits in the window's title bar, outside the 16:9 canvas, so the TV layout stays as it is. It shows whenever there's a screen to go back to, and it does what Esc does.
- A click outside an open ☰ menu closes it.

**Focus outside the key-catching view.** The rail, settings, the error screen's buttons and the ☰ action menu rely on the tvOS focus engine, which macOS doesn't have. On the Mac they become focusable views moved with the arrow keys (`onMoveCommand` driving the existing `@FocusState`), and Return activates them. Left from the grid's first block moves focus to the rail, as on tvOS. Everything stays clickable. The action menu keeps the same overlay look rather than becoming a native `NSMenu`.

**Text fields.** Sign-in and search use the Mac's own text fields: typing, Tab between fields, Return to submit. While a text field has focus, the arrow keys and Return don't reach the guide.

**Video.** `PlayerLayer` gets an `NSView` twin hosting `AVPlayerLayer`. AVPlayer already keeps the display awake during playback on the Mac.

**Window and lifecycle.**
- The app has one window, and closing it quits the app, which stops every stream.
- Minimizing, hiding (⌘H) or switching apps keeps playing.
- When the Mac sleeps, the screen locks or the screensaver starts, streams stop. This matches the Apple TV, which stops on its screensaver, so a laptop left locked on a desk doesn't hold provider slots or play to an empty room.
- Streams resume on wake or unlock, through the same `background()` / `resume()` the Apple TV uses.
- The guide's 12-hour refresh check still runs when the app becomes active.
- macOS `scenePhase` doesn't mean the same as on tvOS, so the Mac uses window and sleep notifications for these instead of reusing the tvOS rule as-is.

**Logos.** `UIImage` becomes `NSImage` behind a small type alias.

**Signing and install.**
- A new `tvos/install-mac.sh` builds Release for macOS and quits a running BonairTV. It then replaces `/Applications/BonairTV.app` and prints the installed version.
- The build is signed with the Personal Team's Apple Development certificate and no provisioning profile. That means no App Sandbox and no entitlements that need a profile, so nothing expires after 7 days. The signature also stays the same across rebuilds, so the Keychain doesn't prompt again.
- If that combination turns out not to work, the builder picks another way that meets the same two goals and says why.

**Version and releases.** The Mac app shares the Apple TV app's version, because it's the same target. Releases keep the `tvos-vX.Y.Z` tags, and the release title becomes "BonairTV for Apple TV and Mac X.Y.Z (beta)". This one ships as 1.1.0.

**Deployment target.** macOS 15, which matches tvOS 18's SwiftUI APIs.

**Docs.** The README gets a short "Mac" section covering install, keys and what differs.

## Testing on this Mac
- Each Mac UI test run asks for the user's password. They chose to approve every run, so the password prompt stays on: nobody changes the device's automation setting.
- Mac UI test runs are grouped into a few batches, each started only when the user is at the Mac.
- Between batches, keep checking with the unit tests (on both platforms) and the tvOS UI tests.

## Risks to check early
- Whether `scaleEffect` (or whatever does the canvas scaling) scales `NSViewRepresentable` content (the video layer and the key view) and hit-tests clicks correctly. Check this first with a spike, because the layout plan depends on it.
- Whether macOS Buttons take keyboard focus without the system's Full Keyboard Access setting.
- Whether Esc reaches `onExitCommand` when the key view is first responder.
- That Return and the arrow keys typed into the search field don't move or play the guide.

## Done means
- `tvos/install-mac.sh` installs BonairTV in `/Applications` on this Mac. It signs in to the real provider and plays HLS live TV in a window and full screen.
- Guide, player zap, quad, PiP, ☰ menus, search, settings and sign-out all work with the keyboard alone and with the trackpad alone.
- A rebuild and reinstall needs no new sign-in and shows no Keychain prompt.
- Closing the window stops every stream.
- Tests pass on both platforms:
  - the 37 unit tests on tvOS and macOS
  - the 9 tvOS UI tests
  - a new Mac UI smoke test against `tools/fake_xtream.py`: sign in → guide → Return plays → Space opens the menu → Esc back to the guide
