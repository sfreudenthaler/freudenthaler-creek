# BonairTV

An Xtream Codes IPTV client for Amazon Fire TV and Apple TV. It has live TV, an EPG guide, multi-view (2×2 quad, or picture-in-picture), and movies and shows on demand (Fire TV and Android TV only). There's no store listing and no DVR. The Fire TV app is a sideloaded APK; the Apple TV app is installed from a Mac (see [Apple TV](#apple-tv)), which can also run it as a Mac app (see [Mac](#mac)).

[docs/spec.md](docs/spec.md) covers the design. The research behind it is in [docs/research/](docs/research/).

## Requirements

- A Fire OS device: Fire TV Stick 4K Max, 4K, Lite, or a Cube. Vega OS sticks can't install APKs. Those are the 4K Select (2025), HD 2nd gen (2026) and 4K 3rd gen (2026).
- To build on macOS (Apple Silicon), nothing needs sudo:

```bash
brew install openjdk@25
```

```bash
brew install --cask android-commandlinetools android-platform-tools
```

```bash
export JAVA_HOME=$(brew --prefix openjdk@25)/libexec/openjdk.jdk/Contents/Home
export ANDROID_HOME=$(brew --prefix)/share/android-commandlinetools
yes | sdkmanager --sdk_root=$ANDROID_HOME --licenses
sdkmanager --sdk_root=$ANDROID_HOME "platforms;android-37.0" "build-tools;37.0.0"
echo "sdk.dir=$ANDROID_HOME" > local.properties
```

## Build

```bash
./gradlew :app:assembleRelease
```

The APK is written to `app/build/outputs/apk/release/app-release.apk`. Release builds are signed with the debug key, which is fine for sideloading.

Run the unit tests with:

```bash
./gradlew :app:testDebugUnitTest
```

## Test without a real server

`tools/fake_xtream.py` is a fake Xtream panel. It serves 40 channels, a generated guide, 60,000 movies, 6,000 series, and streams that redirect to public test videos. The login is `demo` / `demo`.

1. Start the fake server:

```bash
python3 tools/fake_xtream.py
```

2. Install the Android TV emulator image and create an emulator with the stick's screen and RAM:

```bash
sdkmanager --sdk_root=$ANDROID_HOME "emulator" "system-images;android-31;android-tv;arm64-v8a"
echo no | avdmanager create avd -n bonair_tv -k "system-images;android-31;android-tv;arm64-v8a" -d tv_1080p
```

3. Start the emulator:

```bash
$ANDROID_HOME/emulator/emulator -avd bonair_tv
```

4. Install the debug build:

```bash
./gradlew :app:installDebug
```

5. In the app, sign in with server `http://10.0.2.2:8080` and `demo` / `demo`. Inside the emulator, `10.0.2.2` is the Mac.

## Sideload to the Fire TV

1. On the Fire TV, open **Settings → My Fire TV → About**. Click the device name 7 times to unlock Developer Options.
2. In **Settings → My Fire TV → Developer Options**, turn on **ADB debugging**.
3. Find the stick's IP address under **Settings → My Fire TV → About → Network**.
4. From the Mac, connect, then accept the prompt that appears on the TV:

```bash
adb connect <fire-tv-ip>:5555
```

5. Install the APK:

```bash
adb install -r app/build/outputs/apk/release/app-release.apk
```

The app shows up under **Apps** on the Fire TV home screen as "BonairTV".

## Remote controls

Most Android TV remotes (Bell Fibe, Google TV, Shield) have no ☰ button. Hold OK wherever this table says ☰.

| Where | Key | Does |
|---|---|---|
| Guide | D-pad | Move around the grid. Left from the first programme opens the category rail |
| Guide | OK | Play the channel |
| Guide | ☰ or hold OK | Favorite, or add to multi-view |
| Player | Up/Down, or CH+/CH− | Change channel |
| Player | OK | Show the info banner |
| Player | ☰ or hold OK | Favorite, picture-in-picture, or add to multi-view |
| Multi-view | D-pad | Move focus; the focused tile plays sound |
| Multi-view | OK | Watch the focused tile full screen, or pick a channel for an empty tile |
| Multi-view | ☰ or hold OK | Change channel, remove, switch Quad/PiP, or swap (PiP only) |
| On Demand | Left from a row's first poster | "See all" for that folder |
| On Demand | ☰ or hold OK on a Continue watching poster | Remove it from the row |
| Movie or episode | OK | Show the controls: pause, seek, subtitles, audio track, next episode |
| Anywhere | Back | Go back |

## Apple TV

The Apple TV app lives in [tvos/](tvos/). It has the same screens and features as the Fire TV app, with these differences:

- **No On Demand yet.** Apple's player can't open MKV, a common movie format.
- **HLS only.** Apple's player can't play raw `.ts`, so there's no Stream format setting. If a stream fails it reloads once, then retries with backoff.
- **Per Apple TV.** The account, favorites and recents are stored on each Apple TV. Syncing them would need iCloud, which needs a paid developer account.
- **Allow invalid certificates** covers sign-in, the guide and logos. Video always checks certificates.

### One-time setup on the Mac

1. Install Xcode from the App Store, open it once, and accept the license. Under **Xcode → Settings → Components**, install **tvOS**.
2. Under **Xcode → Settings → Accounts**, click **+** and sign in with your Apple ID. A free account works.
3. Put your team ID in `tvos/Local.xcconfig` (it's git-ignored). The ID is shown under **Xcode → Settings → Accounts** when you select your team:

```bash
echo "DEVELOPMENT_TEAM = ABCDE12345" > tvos/Local.xcconfig
```

### Pair each Apple TV once

1. On the Apple TV, open **Settings → Remotes and Devices → Remote App and Devices**.
2. On the Mac, open Xcode's **Window → Devices and Simulators**. The Apple TV shows up under **Discovered**. Click **Pair** and type the code shown on the TV.

### Install and reinstall

```bash
tvos/install.sh
```

It builds the app and installs it on every paired Apple TV that's awake. Apps signed with a free account stop opening after 7 days, so run it about once a week. An Apple TV that's asleep or off the network is skipped and listed.

### Test without a real server

Start `python3 tools/fake_xtream.py`, then run the unit and UI tests in the Apple TV simulator. The UI tests sign in to the fake server at `http://localhost:8080`.

```bash
xcodebuild test -project tvos/BonairTV.xcodeproj -scheme BonairTV -destination 'platform=tvOS Simulator,name=Apple TV 4K (3rd generation)'
```

To try the app yourself, open `tvos/BonairTV.xcodeproj` in Xcode and run it on the Apple TV simulator. Sign in with server `http://localhost:8080` and `demo` / `demo`. The Mac's arrow keys, Return and Escape act as the remote.

### Siri Remote

The Siri Remote has no ☰ button. Hold the clickpad down (or press Play/Pause) wherever the Fire TV app uses ☰.

| Where | Button | Does |
|---|---|---|
| Guide | Clickpad / swipe | Move around the grid. Left from the first programme goes to the category rail |
| Guide | Click | Play the channel |
| Guide | Hold click, or Play/Pause | Favorite, or add to multi-view |
| Player | Up/Down | Change channel |
| Player | Click | Show the info banner |
| Player | Hold click, or Play/Pause | Favorite, picture-in-picture, or add to multi-view |
| Multi-view | Clickpad / swipe | Move focus; the focused tile plays sound |
| Multi-view | Click | Watch the focused tile full screen, or pick a channel for an empty tile |
| Multi-view | Hold click, or Play/Pause | Change channel, remove, switch Quad/PiP, or swap (PiP only) |
| Anywhere | Back | Go back |

## Mac

The Apple TV app also runs on the Mac, for when a laptop is the only screen around. It's the same app in a window: the same guide, player, multi-view, menus and settings, at the same layout, scaled to the window. It's built from the same code in [tvos/](tvos/), so a fix to one is a fix to both.

### Install

Do the Apple TV section's one-time setup first (Xcode and `tvos/Local.xcconfig`), then:

```bash
tvos/install-mac.sh
```

It builds the app and puts it in `/Applications`. Unlike the Apple TV install, it doesn't expire, so there's no weekly reinstall. Run it again after an update. The account stays signed in. If BonairTV is open it's asked to quit; if it's still open after 20 seconds, the script stops and leaves the installed app as it was.

### Share with another Mac

```bash
tvos/install-mac.sh --dmg
```

It makes `tvos/build-mac/BonairTV-<version>.dmg` (about 2 MB) to send by AirDrop, email or USB stick. Whoever opens it drags BonairTV onto Applications. It runs on Apple silicon and Intel Macs with macOS 15 or later.

It isn't notarized (that needs a paid developer account), so the first time it's opened macOS may say it can't check it for malicious software. The fix, which is also in a note inside the DMG: click **Done**, open **System Settings → Privacy & Security**, click **Open Anyway** next to BonairTV, and enter the Mac's password. After that it opens normally, and it doesn't expire.

The app in the DMG is signed anonymously, because your own certificate would show your Apple ID email to anyone who downloads it. The cost: after an update, macOS may ask for the Mac's password so the new version can read the saved account. Choose **Always Allow**.

Each Mac signs in with its own account. Check your provider's limits before sharing one: many allow only so many connections or IP addresses.

### Keyboard and trackpad

| Key or gesture | Does |
|---|---|
| Arrow keys, or two-finger scroll | Move, like the clickpad |
| Return, or click | Select (a click on a guide row plays it) |
| Space, or right-click | The ☰ menu |
| Esc, or **‹ Back** in the title bar | Go back |
| ⇧⌘T, or the pin in the title bar | Keep on Top: the window stays above other apps' windows (View menu too; remembered) |

In multi-view, a click focuses a tile and a second click opens it. A click outside a menu closes it. In search, type, then press Return to go to the results.

### Differences from the Apple TV

- **One window.** Closing it quits, which stops every stream and frees the provider's connections.
- **Keeps playing** when minimized, hidden or behind another app. Playback stops when the Mac sleeps, locks or starts the screensaver, and resumes when you're back.
- **Per Mac.** The Mac signs in on its own, with its own favorites and recents.

### Test

The unit tests run on the Mac too. Mac UI tests need `python3 tools/fake_xtream.py` running, and macOS asks for your password before each run:

```bash
xcodebuild test -project tvos/BonairTV.xcodeproj -scheme BonairTV -destination 'platform=macOS' -only-testing:BonairTVTests
xcodebuild test -project tvos/BonairTV.xcodeproj -scheme BonairTV -destination 'platform=macOS' -only-testing:BonairTVUITests
```

## License

[CC BY-NC-SA 4.0](LICENSE). You can use, change and share BonairTV for noncommercial purposes, as long as you give credit and share any changed version under the same license.
