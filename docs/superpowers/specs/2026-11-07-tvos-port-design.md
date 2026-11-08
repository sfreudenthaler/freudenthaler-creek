# BonairTV for Apple TV: design

## Why

There's only one Fire TV stick, but there are Apple TVs on the other TVs in the house. Today, watching in another room means carrying the stick there. An Apple TV build of BonairTV removes that. Having all 4 quad tiles work is a bonus, since the stick stalls on the 4th tile (issue #3), but it isn't the reason for the port.

## What

A native tvOS port of the Fire TV app as of v1.1.0. **[docs/spec.md](../../spec.md) is the feature spec.** Every screen, control and behaviour it describes carries over, including show search from #2 and stopping streams in the background from #1, except for the differences listed below.

## Goals
- Feature parity with the Fire TV app: sign-in, guide (rail, search, favorites, recents, pick mode), full-screen player (banner, zapping, menu), multi-view (quad and PiP, focused-tile audio, connection cap), and settings.
- It runs on every Apple TV in the house and reinstalls to all of them with one command.
- All 4 quad tiles play when `max_connections` allows it.

## Non-goals
- DVR, catch-up, VOD and series, the same as on Fire TV.
- Playing `.ts` streams, and any third-party player such as VLCKit.
- iCloud sync of the account, favorites or recents. That needs a paid developer account.
- App Store or TestFlight distribution.
- Changes to the Android app.

## Anti-goals (it fails even if it works)
- Screens or controls that act differently from Fire TV for no reason. The user moves between the two.
- A lingering stream after leaving a screen or the app. That eats into the 4-connection limit.
- A build that needs extra tools beyond Xcode, or `sudo`.

## Constraints
- **Device:** every Apple TV in the house is an Apple TV 4K (3rd gen, 2022, A15) on current tvOS. There are several, so the install script handles N paired devices and skips any that are asleep or unreachable.
- **Account:** free Apple ID (personal team) only. Builds expire after 7 days, so a reinstall is part of normal use.
- **Toolchain:** Xcode 27.2 from the App Store. `xcode-select` isn't switched because that needs sudo, so scripts set `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.
- **Provider:** HTTPS with a username and password, 4 connections. The stick already plays HLS on Auto.
  - **Checked 2026-11-07** with an AVFoundation probe on the Mac using the `BonairTV/0.1` user agent. "US: NESN" played steadily at **1920×1080**, with H.264 video, AAC audio and CEA-608 captions.
  - So Apple's player handles this provider's HLS. Earlier notes said this provider's HLS was 720p; that varies by channel.
  - A Safari test got a 404 at the time, most likely because every connection was in use on other devices.

## Decisions made with the user
1. **Player:** Apple's own player (AVFoundation/AVKit), HLS (`.m3u8`) only.
   - The **Stream format setting is removed.**
   - On Fire TV, Auto falls back to TS once on a source error. Here that one switch becomes **one immediate HLS reload**. The rest of `recover()` in `Players.kt` carries over: up to 5 retries with 2–16 s backoff, and rejoining the live edge when playback falls behind. AVPlayer has no equivalent of Media3's own load retries, so the backoff retries matter more here.
   - If `allowed_output_formats` lacks `m3u8`, show a clear error rather than trying TS.
2. **Distribution:** free account, installed from the Mac.
   - Each Apple TV pairs with Xcode once, under Settings → Remotes and Devices → Remote App and Devices.
   - A single script rebuilds the app and installs it on every paired Apple TV, to be run about weekly.
3. **Storage is per device:** sign-in, favorites, recents and settings live on each Apple TV.
4. **Siri Remote mapping:**

   | Fire TV | Apple TV |
   |---|---|
   | D-pad | Clickpad directions |
   | OK | Click |
   | Back | Back (`<`) |
   | ☰ (Menu) | **Long-press the clickpad or press Play/Pause**. Both open the same menu |

   The menu is the app's own overlay, a port of `ActionMenu`, not a `.contextMenu`, so that Play/Pause can open it too.
5. **Background:** when the app leaves the foreground (TV button, screensaver), every player is released. Returning resumes the current screen's streams, matching #1.
6. **Allow invalid certificates:**
   - It must cover the API, `xmltv.php` and logos.
   - For video, apply it as far as AVFoundation allows.
   - If it can't fully cover redirected stream hosts, the Settings warning line says so and so does the README. It isn't a blocker.
   - **Checked 2026-11-07:** the real provider's API host has a valid certificate, and `/live` redirects to plain HTTP on an IP address. So for this provider the toggle never comes into play for video.
7. **Repo:** a `tvos/` folder in this repo. Shared pieces:
   - `tools/fake_xtream.py`, at `http://localhost:8080` from the simulator.
   - `docs/`.
   - the README, which gets an Apple TV section.
8. **Versions:** the tvOS app has its own version (`MARKETING_VERSION`, build number +1 each release) and tags `tvos-vX.Y.Z`. There's no GitHub release asset. The PR and conventional-commit flow is the same as Android.

## Builder's calls (my defaults; change if needed)
- **Language and UI:** Swift and SwiftUI, with **no third-party dependencies**. The platform covers everything:

  | Need | Platform piece |
  |---|---|
  | Network | `URLSession`, one shared session with the UA and the TLS toggle |
  | Guide store | `SQLite3` |
  | XMLTV | `XMLParser` (streaming) |
  | Password | Keychain |
  | Prefs, favorites, recents | `UserDefaults` |
  | Logos | `AsyncImage`, or a tiny loader on the shared session so the TLS toggle applies |

- **Minimum version:** tvOS 18.
- **Bundle ID:** `com.sfreudenthaler.bonairtv`. Display name: BonairTV.
- **Signing:** the team ID is not committed. It comes from a git-ignored `tvos/Local.xcconfig`, or from the install script's environment.
- **Storage location:** the EPG SQLite lives in the Caches directory. tvOS may purge it, and that's fine because it's re-downloaded through the existing 12-hour refresh rule.
- **App Transport Security:** `NSAllowsArbitraryLoads = YES`, the equivalent of `usesCleartextTraffic`. Many panels redirect to HTTP.
- **Code layout:** mirrors the Kotlin files one to one (`Xtream.swift`, `Epg.swift`, `Store.swift`, `App.swift`, `Players.swift`, `PlayerScreen.swift`, `MultiViewScreen.swift`, `LoginScreen.swift`, `GuideScreen.swift`, `SettingsScreen.swift`, `Ui.swift`, plus the app entry point). That keeps the two ports easy to diff.
- **Guide focus:** as on Fire TV, the grid owns its (row, time) focus state and handles `onMoveCommand` itself, instead of relying on the tvOS focus engine to hop between cells of different widths. Moving left off the first cell hands focus to the rail.
- **PiP:** this is the in-app layout from the spec (inset at about 30%, bottom-right), not tvOS system picture-in-picture.
- **Multi-view tuning:** tiles start about 300 ms apart. The background-tile resolution and bitrate caps are optional. The A15 should handle 4×720p without them.
- **Tests:** a unit test target that ports `ParsingTest.kt` case for case: account parsing and validity, lenient channels and categories, URL normalization and encoding, XMLTV time and window filtering, and the search-pattern escaping that `escapeLike` covers. Programme text is plain, as in `Epg.kt`. There's no base64 decoding, despite the line in `spec.md`.
- **Project file:** a committed `.xcodeproj` that builds with plain `xcodebuild`. Use Xcode's synchronized folder groups so new files don't need project edits.
- **Icons:** a simple tvOS app icon and top-shelf image based on the Android banner and icon.

## Done means
- In the tvOS simulator against `tools/fake_xtream.py`, all of the following work:
  - sign in
  - the guide grid and search
  - zapping
  - quad view with 4 tiles playing and audio following focus
  - PiP, and swapping its tiles
  - settings, sign-out included
  - leaving the app stops every stream
- The parsing tests pass with `xcodebuild test`.
- The README covers the one-time Xcode sign-in, pairing an Apple TV, and the weekly reinstall command.
- On a real Apple TV, against the real provider: the user installs it and watches. That part is the user's to check.
