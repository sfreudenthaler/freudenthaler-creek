# Freudenthaler Creek

An Xtream Codes IPTV client for Amazon Fire TV. It has live TV, an EPG guide, and multi-view (2×2 quad, or picture-in-picture). It's a sideloaded APK; there's no store listing and no DVR.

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

The app shows up under **Apps** on the Fire TV home screen as "Freudenthaler Creek".

## Remote controls

| Where | Key | Does |
|---|---|---|
| Guide | D-pad | Move around the grid. Left from the first programme opens the category rail |
| Guide | OK | Play the channel |
| Guide | ☰ | Favorite, or add to multi-view |
| Player | Up/Down | Change channel |
| Player | OK | Show the info banner |
| Player | ☰ | Favorite, picture-in-picture, or add to multi-view |
| Multi-view | D-pad | Move focus; the focused tile plays sound |
| Multi-view | OK | Watch the focused tile full screen, or pick a channel for an empty tile |
| Multi-view | ☰ | Change channel, remove, switch Quad/PiP, or swap (PiP only) |
| Anywhere | Back | Go back |
