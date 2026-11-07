# Fire TV sideloaded IPTV client: research brief (as of 2026-11-07)

Confidence key: [V] verified from a primary source I fetched; [S] secondary or anecdotal; [U] unverified, must be tested on-device.

## 1. Device / OS matrix and Vega OS

Source tables: https://developer.amazon.com/docs/fire-tv/fire-os-overview.html, https://developer.amazon.com/docs/device-specs/device-specifications-fire-tv-streaming-media-player.html, https://developer.amazon.com/docs/device-specs/device-specifications-fire-tv-cube.html, https://developer.amazon.com/docs/device-specs/device-specifications-comparison-table.html, https://developer.amazon.com/docs/fire-tv/whats-new.html

| Device | OS | API | SoC | RAM |
|---|---|---|---|---|
| **TARGET: Stick 4K Max 2nd gen (2023)** | Fire OS 8 | 30 | MediaTek MT8696T, GE9215 GPU up to 850 MHz | 2 GB LPDDR4 |
| Stick 4K Max 1st gen (2021) | Fire OS 7 | 28 | MT8696 | 2 GB |
| Stick 4K 2nd gen / 4K Plus | Fire OS 8 | 30 | MT8696D | 2 GB |
| Stick Lite / 3rd gen / HD (2024) | Fire OS 7 | 28 | MT8695D | 1 GB |
| Cube 2nd / 3rd gen | Fire OS 7 | 28 | Amlogic S922X / POP1-G | 2 GB |
| Fire TV 2/4-Series, Omni | Fire OS 8 | 30 | Amlogic T963D4Z | 2 to 2.5 GB |

Fire OS to Android mapping [V]: Fire OS 5 = API 22; 6 = API 25; 7 = Android 9 / API 28; 8 = Android 10-11 / API 29-30; **Fire OS 14 = Android 14 (API 34)** (it exists on new partner TVs; Amazon's overview also lists Fire OS 16 = API 35-36, no devices yet). Amazon's table is internally inconsistent about the Cube 3rd gen and the 4K Max 2nd gen (one page lists them under Fire OS 7/8 differently); the per-device spec pages above are the reference I used. Vendor listings that say "Stick 4K Max 2nd gen = MT8696" differ from Amazon's "MT8696T"; treat the SoC name as approximate.

### Vega OS (Linux/React Native, cannot run APKs)
Per https://www.aftvnews.com/these-are-the-fire-tvs-that-dont-support-sideloading-or-downloader-due-to-vega-os/ [S, matches Amazon spec table [V]]:
- **Fire TV Stick 4K Select** (Oct 2025), MT8698, 1 GB: Vega OS.
- **Fire TV Stick HD, 2nd gen** (Apr 2026), MT8698D, 1 GB: Vega OS 2.0.
- **Fire TV Stick 4K, 3rd gen** (Sep 30 2026), MT8698E, 1 GB: Vega OS 2.0.
- Amazon's spec table shows "N/A" Android API for these three. Sideloading and the Downloader app are not available; only Amazon Appstore apps, or developer devices via the Vega SDK (React Native/JS, not APK). See also https://www.t3.com/tech/tvs/amazon-chooses-nuclear-option-for-fire-tv-sticks-no-android-no-sideloading-no-installing-apps
- Still Android-based Fire OS: Stick HD 1st gen (2024), Stick Lite, Stick 4K (2nd gen), Stick 4K Plus, Stick 4K Max (1st/2nd gen), Cube, all Fire TV-branded smart TVs. Caution: names are reused across generations ("Stick HD", "Stick 4K"); check the generation. A user on Vega cannot run the app at all; show a note in docs/README.

### minSdk / targetSdk recommendation
- Fire OS 7 = API 28, Fire OS 8 = API 30. **minSdk = 28** covers every currently sold Android-based Fire TV (and Cube/Lite/4K Max 1st gen). Media3 1.11.1 itself supports minSdk 23 (1.12 alphas move to 24), so minSdk 25 would add the 2018 Stick 4K / Fire OS 6 if you care; 28 is simpler.
- **compileSdk = 36**; **targetSdk = 34** (sideloaded, no store policy; 34 matches Fire OS 14 and avoids Android 15+ edge-to-edge enforcement surprises). Fire OS 8 behaves like Android 11 regardless of targetSdk.

## 2. UI toolkit

Sources: https://developer.android.com/jetpack/androidx/releases/tv, https://developer.android.com/jetpack/androidx/releases/compose
- `androidx.tv:tv-material` **1.1.0 stable (May 6 2026)** [V]; `tv-foundation` 1.0.0 stable (May 6 2026) [V]. tv-material 1.0.0 went stable Aug 2024. Fix in 1.0.1: ExoPlayer not rendering on Surface composables on lower API levels (relevant to Fire OS 7).
- TV lazy layouts (`TvLazyRow/Column/Grid`) were **deprecated and removed from tv-foundation** (alpha11/alpha12); use standard `androidx.compose.foundation` lazy layouts with focus APIs (`focusRestorer`, `FocusRequester`, `BringIntoViewSpec`/pivot). Compose foundation is currently 1.12.1 stable (1.13.0-rc01 in RC) [V].
- Known tv-material issues in release notes [V]: carousel focus bugs (fixed in 1.1.0-alpha01), text field focus/IME issues (alpha era known issue), lazy column of lazy rows perf. I found no Amazon doc explicitly recommending or blessing Compose for TV on Fire OS [U]; Fire OS 7/8 are standard Android 9/11 so Compose works. Plan to test D-pad focus on a real Fire OS 7 device (Stick Lite class, 1 GB RAM) since low-RAM devices are the performance risk.
- Compare: **Leanback** is in maintenance (no new features; Google steers to Compose for TV), good for browse rows, poor for a custom 2D EPG anyway. **Plain Compose** gives full control; tv-material mainly adds ready-made focus-aware cards/buttons/tabs/nav-drawer and indication styling.
- **Recommendation**: Compose (BOM-less explicit versions: compose-ui/foundation 1.12.1) + `tv-material 1.1.0` for buttons/cards/theme/nav only. EPG grid: a custom composable, not tv-foundation. Practical design: `LazyColumn` for channel rows (only visible rows composed), each row a non-lazy `Box`/`Layout` placing program cells by `(start - windowStart) * dpPerMinute` offset, all rows sharing one horizontal `ScrollState` (or a single outer `horizontalScroll`) plus a pinned channel-name column and time ruler. Handle D-pad yourself with `onPreviewKeyEvent`/`focusProperties` and a single "selected cell" state (focus-by-state, scroll to keep it visible) rather than relying on automatic 2D focus search across hundreds of cells, which is what is fragile on Fire OS. Compose 1.9+ also ships 2D scroll APIs (https://android-developers.googleblog.com/2025/08/whats-new-in-jetpack-compose-august-25-release.html) but you do not need them. Limit visible window to e.g. 3 to 6 hours and virtualize in time as well.

## 3. Playback (Media3)

Sources: https://developer.android.com/jetpack/androidx/releases/media3, https://developer.android.com/media/media3/exoplayer/supported-formats, https://developer.android.com/media/media3/exoplayer/live-streaming, https://www.developer.amazon.com/docs/fire-tv/fire-os-14.html, https://developer.amazon.com/docs/fire-tv/audio-video-synchronization.html, https://developer.amazon.com/docs/fire-tv/4k-tunnel-mode-playback.html
- Media3 **1.11.1 stable (Sep 10 2026)** [V]; 1.12.0-alpha02 (Oct 26) is alpha. minSdk 23 for 1.11.x (24 in 1.12 alphas) [V].
- Dependencies (all same version): `media3-exoplayer`, `media3-exoplayer-hls`, `media3-ui` (PlayerView; or skip UI and draw your own overlay), optionally `media3-datasource-okhttp` (only if you want OkHttp for cookies/custom headers/HTTP2; default `DefaultHttpDataSource` is fine, and IPTV providers often need custom User-Agent/headers, set via `DefaultHttpDataSource.Factory().setUserAgent(...)`/`setDefaultRequestProperties`). Raw MPEG-TS URLs (Xtream `/live/user/pass/id.ts`) work as **progressive** MPEG-TS via the core module (TsExtractor), no extra module [V]; HLS needs `exoplayer-hls` (TS segments supported) [V]. MPEG-TS inside DASH not supported. Use `DefaultExtractorsFactory` with `FLAG_ALLOW_NON_IDR_KEYFRAMES`/`FLAG_DETECT_ACCESS_UNITS` (`DefaultTsPayloadReaderFactory`) for faster/more robust IPTV TS starts [U, from general ExoPlayer practice].
- Live config [V]: `MediaItem.LiveConfiguration` (`targetOffsetMs`, `min/maxOffsetMs`, `min/maxPlaybackSpeed`); `DefaultMediaSourceFactory.setLiveTargetOffsetMs`. For IPTV (non-low-latency) set min=max speed 1.0 to disable speed catch-up, or leave a 1.02 max. Handle `ERROR_CODE_BEHIND_LIVE_WINDOW` by `seekToDefaultPosition(); prepare()` [V, official snippet]. Add retries: custom `LoadErrorHandlingPolicy` (`DefaultLoadErrorHandlingPolicy(minimumLoadableRetryCount=Int.MAX or high)`), and on `onPlayerError` for IO errors re-`prepare()` with exponential backoff (provider reconnect limits matter: many providers allow 1 to 2 concurrent connections per account; see multiview).
- Amazon-specific [V from Amazon docs, via search snippets]: Amazon's fork of ExoPlayer is "highly recommended" on Fire OS and works on all generations (older ExoPlayer 2.x line). For **Fire OS 14**, ExoPlayer 2.x has fluidity issues; Amazon recommends **Media3 >= 1.5.1 with MediaCodec asynchronous queueing enabled** in `DefaultRenderersFactory` (`forceEnableMediaCodecAsynchronousQueueing()`; in recent Media3 it is already default on API 31+, check). Tunneled playback is suggested for 4K60 frame-drop cases (single-stream only; don't tunnel in multiview). Old Amazon forum reports of black screens/hangs when a second ExoPlayer is initialized (https://forums.developer.amazon.com/questions/179114/problem-with-exoplayer-on-amazon-firetv-stick-3.html) are unresolved and relevant to multiview.
- Known gotcha: dual HDR10+/Dolby Vision Profile 8.1 files can black-screen on 4K Max (MediaCodec-level); irrelevant to typical H.264 IPTV.

## 4. Multi-view (hardest part)

### TARGET DEVICE: Fire TV Stick 4K Max 2nd gen (MT8696T, 2 GB, Fire OS 8 / API 30)
Amazon spec [V]: H.264 hardware decode up to 4K60, 20 Mbps, High 10 Profile up to Level 5.2; GPU GE9215 up to 850 MHz; 2 GB LPDDR4. Source: https://developer.amazon.com/docs/device-specs/device-specifications-fire-tv-streaming-media-player.html
- **Throughput (arithmetic from the spec, not measured):** 4Kp60 is about 498 Mpix/s. 4x1080p30 = 249 Mpix/s (about 50% of rated capacity); 4x1080p60 = 498 Mpix/s (100%, no headroom); 4x720p30 = 111 Mpix/s (about 22%); 4x720p60 = 221 Mpix/s. Bitrate is not the constraint (4 x 8 Mbps is trivial for the decoder; Wi-Fi 6E).
- **Instance limit [U]:** nobody publishes `getMaxSupportedInstances` for MT8696T, and I found no public dump of this device's `media_codecs.xml`. MediaTek AVC decoders on Android TV commonly allow more than 4 instances in the XML, but the real limit is often lower because of secure-memory/buffer pools and the media resource manager (which can reclaim a codec from a background app). Treat 4 concurrent HW AVC decoders as likely-but-unproven. First task on the device: `adb shell dumpsys media.codec | grep -iA3 avc` plus `MediaCodecList` / `getMaxSupportedInstances()` in a debug screen, then a real 4-player test.
- **RAM:** 2 GB total, roughly 1 GB usable to apps after Fire OS. Each 1080p decoder holds about 8 to 12 output buffers (about 3 MB each as NV12) plus ExoPlayer buffers. Four 1080p tiles is about 100 to 150 MB of codec memory plus 4 x ~4 MB network buffers: feasible; 4 x 4K is not (do not allow). Keep Java heap use small (cap Coil/image cache; the EPG logos are the real heap risk) and avoid `largeHeap` reliance.
- **Verdict:** 4x720p H.264 live: realistic (my expectation: works). 4x1080p30: plausible but unproven and may hit instance/memory/thermal limits; 4x1080p60: not realistic. HEVC/AV1 sources: the 2nd gen supports HEVC in HW; treat each as costlier and cap to 2 to 3 tiles. Thermal: a stick throttles after sustained load; expect to need the ladder below after 10 to 30 min.
- **Concrete plan for this device:**
  1. Default 2x2 = 1 focused tile + 3 background tiles. Background tiles: audio track disabled, `setMaxVideoSize(1280,720)`, `setMaxVideoBitrate(3_000_000)`, `setMaxVideoFrameRate` not available so prefer provider SD/HD variant; small `DefaultLoadControl` (min 2 s, max 6 s). Focused tile: up to 1080p30.
  2. Start tiles sequentially (focused first, then one every ~500 ms), `SurfaceView` each, one ExoPlayer each, MediaCodecSelector excluding `c2.android.*`/`OMX.google.*` software decoders so failure is explicit.
  3. Stage 0 (4 tiles) -> if any tile errors with decoder-init/decoding failure, or dropped frames exceed about 10% over 30 s on any tile, or free memory (`ActivityManager.MemoryInfo.availMem`/`onTrimMemory` RUNNING_LOW) trips: Stage 1: all 4 tiles but background tiles forced to 480p and background tile frame updates reduced by pausing off-focus tiles' rendering (keep audio-less, or snapshot-freeze) ; Stage 2: 3 tiles (1 big + 2 small); Stage 3: 2 tiles; Stage 4: single view. Persist the achieved stage for `Build.MODEL` (AFTMM etc.) and retry up-stage only on user request.
  4. Never exceed the provider's connection limit: read it from the Xtream `user_info.max_connections` and cap tiles to it (plus the one used by the guide, which has none).
  5. Release all tiles in `onStop`; on resume rebuild sequentially.
  6. Ship a hidden "stream stress test" screen that opens N tiles of a user-chosen URL and shows decoder names, dropped frames and `availMem`, so the limits are measured on the actual stick before tuning thresholds.

**Honest status: I could not find any published decoder-instance numbers, any Fire TV multiview benchmark, or documentation of how TiviMate or other apps implement multiview on Fire TV. Everything below marked [U] must be measured on your device.**

Evidence found:
- Amazon spec pages list **no** simultaneous-decode figure for any Fire TV [V].
- Android: `CodecCapabilities.getMaxSupportedInstances()` is a per-codec value the OEM sets in `media_codecs.xml` (CTS-checked); there is no universal number (https://source.android.com/docs/core/media/oem). On-device you can query it and also run `adb shell dumpsys media.resource_manager` / `adb shell dumpsys media.codec`. No MediaTek MT8696/MT8695 or Amlogic values were found online [U].
- Mozilla bug noting limited gfx memory devices (cites Fire TV Cube) can't allocate many decoders: https://bugzilla.mozilla.org/show_bug.cgi?id=1533252 [S].
- Bitmovin on single-decoder devices (some streamers/TVs allow only one active decode pipeline): https://developer.bitmovin.com/playback/docs/understanding-single-decoder-device-limitations [S].
- Old ExoPlayer issue: >4 simultaneous MediaCodec instances fail on some devices, or fall back to software decoders: https://github.com/google/ExoPlayer/issues/273 [S, 2015].
- TiviMate has a Premium "Multiview" feature on Android TV/Fire TV (sideloaded, not in Amazon store) [S]; user anecdotes: one budget Android TV box ran 3 streams in a multiview app, an NVIDIA Shield ran 4 (https://community.getchannels.com/t/multiview-on-android-tv-google-tv-why-is-this-not-being-looked-at/45748) [S]. Third-party blog on TiviMate multiview limits: https://www.indiehackers.com/post/tivimate-multi-view-not-working-box-requirements-provider-limits-the-truth-2fb2a362c4 [S, unread detail].

Reasoned expectations [U]:
- Fire OS 7/8 sticks use MediaTek MT8695/MT8696 with a hardware AVC decoder rated for 1080p60 (Lite/HD/3rd gen: High L4) or 4Kp60 (4K/4K Max). A decoder rated 1080p60 is nominally ~1 x 1080p60 of pixel throughput, i.e. roughly 4 x 720p30 or 2 x 1080p30 if instance limits allow. Four 720p30 H.264 streams (about 110 Mpix/s) is plausible on 4K Max and Stick 4K; four 1080p30 (about 250 Mpix/s) is plausible only on the 4K-class SoCs and is risky. 1 GB devices (Lite, Stick 3rd/HD) are RAM-constrained; expect 2 simultaneous at best.
- Amlogic Cube (S922X/POP1-G) has stronger CPU/GPU and probably handles 4 streams better.
- Bandwidth/provider: most IPTV accounts limit concurrent connections (often 1 to 3); 4 tiles may need 4 connections, so multiview may be blocked server-side even if the hardware copes. Surface this in the UI.

Techniques and recommendation:
1. **One ExoPlayer per tile, `SurfaceView` per tile** (hardware overlay path, lowest memory/CPU). `TextureView` costs extra GPU copies and memory per tile; only use if you need to animate/rotate/overlap tiles. In Compose use `AndroidView { PlayerView(...) }` with `surfaceView` type and avoid putting SurfaceViews inside scrolling/animated containers (z-order/clipping bugs; set `setZOrderMediaOverlay(true)` only if tiles overlap). Do not use the Compose-wrapped Surface composables around video on API 28 (see tv-material 1.0.1 note).
2. **Only the focused tile has audio** (`volume = 0` on the others; or detach audio renderer via track-selection `setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, true)` so those tiles don't even decode audio).
3. **Cap non-focused tiles**: `TrackSelectionParameters.Builder().setMaxVideoSize(1280, 720)` (or 854x480 / 640x360) and `setMaxVideoBitrate`; for non-adaptive TS streams you cannot downscale server-side, so you must either pick a lower-quality channel variant (many providers expose SD/HD/FHD duplicates) or accept full-rate decode. Focused tile may be promoted to full size by re-preparing or via a track-selection change if HLS multi-variant.
4. Reduce memory: small `DefaultLoadControl` buffers per tile (e.g. min 2000 ms, max 5000 ms, `setTargetBufferBytes` ~2 to 4 MB) and a shared `OkHttpClient`/cache; keep a single shared `DefaultBandwidthMeter` or fixed bitrate caps per tile so adaptive tiles don't all grab the top variant.
5. **Probe at runtime** before offering layouts: enumerate AVC decoders via `MediaCodecList`, read `getMaxSupportedInstances()` and `videoCapabilities.getSupportedPerformancePoints()/isSizeSupported`; but trust only an actual try, because reported numbers can be optimistic. Build a one-time "calibrate" step: start tiles sequentially and watch for `ERROR_CODE_DECODER_INIT_FAILED`/`DECODING_FAILED`, then persist the achieved max per device (`Build.MODEL`).
6. **Software fallback**: Media3 has a decoder extension for FFmpeg (https://github.com/androidx/media/tree/release/libraries/decoder_ffmpeg) but per the supported-formats doc it provides **audio** decoders only, not H.264 video; there are software extensions for AV1 and VP9 video but none for H.264. So there is no officially supported H.264 software decode path in Media3; a software H.264 fallback would require a custom FFmpeg/libavcodec video renderer (substantial build cost, NDK, and LGPL licensing obligations for shipping FFmpeg) and 1 GB sticks' quad A53 cores won't sustain it for several streams anyway. Do not plan on it for the MVP. Note ExoPlayer's default selector may already select the platform's software AVC decoder (`OMX.google.h264.decoder` / `c2.android.avc.decoder`) when hardware instances are exhausted (the 2015 issue reports this); detect via `onVideoDecoderInitialized` name starting with `c2.android`/`OMX.google` and treat as degraded; consider `MediaCodecSelector` that excludes software decoders so the tile fails fast instead of stuttering everyone.
7. **Degradation ladder (recommended)**: try 2x2 with 3 low-res tiles + 1 focused; if a tile fails to init or any tile reports a software decoder or sustained dropped frames (`AnalyticsListener.onDroppedVideoFrames`) then step down: 4 -> 3 tiles (1 big + 2 small) -> 2 tiles (side by side) -> 1 (single view). Persist per-device result; show toast "This device supports N streams". Use `Player.Listener.onPlayerError` per tile; never let one tile's failure kill the others; release failed tile, retry with backoff.
8. Use one `ExoPlayer` instance per tile with a shared factory; release on `onStop` (Fire OS kills or starves decoders in the background and an unreleased codec blocks the next one). Avoid creating a 5th decoder when switching channel (release old tile player before creating new, or reuse the player with `setMediaItem`).

## 5. Local toolchain (Apple Silicon, Homebrew, no sudo)

Verified from formulae.brew.sh APIs and Android docs.
- Versions that go together [V]: **AGP 9.5.0** (stable; page shows 9.5.0-rc02 then final 9.5.0; max API 37), requires **Gradle >= 9.6.0** (default 9.6.0), **JDK 17** minimum (default 17), SDK Build Tools **36.0.0**, NDK n/a. https://developer.android.com/build/releases/gradle-plugin . AGP 9.x has **built-in Kotlin** (no `org.jetbrains.kotlin.android` plugin; it is incompatible with the new DSL) with a runtime dependency on KGP 2.2.10 (https://developer.android.com/build/releases/agp-9-0-0-release-notes). Latest Kotlin is **2.4.21** (Oct 8 2026) (https://kotlinlang.org/docs/releases.html). For Compose you still apply `org.jetbrains.kotlin.plugin.compose` (Compose compiler plugin, versioned with Kotlin); I did not find an official AGP 9.5 + Kotlin 2.4.x compatibility statement [U]; safest is to let AGP's built-in KGP 2.2.10 and `org.jetbrains.kotlin.plugin.compose` 2.2.10 match, or bump both together and test. If you hit trouble, fall back to AGP 8.13 + Kotlin 2.2.x (AGP 9.x also needs `android.defaultTargetSdkToCompileSdkIfUnset` awareness: set targetSdk explicitly).
- JDK: use formula **`openjdk@17`** (stable 17.0.21, keg-only, deprecated 2027-09-30, disabled 2029-09-30 [V]). The formula's caveat about `sudo ln -sfn ... /Library/Java/JavaVirtualMachines` is optional: skip it and set JAVA_HOME yourself. `openjdk@21` is also fine for AGP 9.5 (JDK 17+), and has longer support; either works. Avoid cask `temurin` (pkg installer needs sudo); the cask caveat suggests it, don't.
- Gradle: Homebrew `gradle` is **9.8.2**, depends on latest `openjdk` formula (pulls a second JDK) [V]. Only needed once to run `gradle wrapper --gradle-version 9.6.0`; the wrapper then pins Gradle for the project (AGP 9.5 minimum/default is 9.6.0; 9.8.x produced some deprecation warnings with AGP 9.4.1 per AGP issue 565740572, so pin 9.6.0). Alternative without brew gradle: write `gradle/wrapper/gradle-wrapper.properties` and fetch the wrapper jar by hand.
- Android SDK: cask **`android-commandlinetools`** (build 15859902, arm64 zip, no sudo, SDK root `$HOMEBREW_PREFIX/share/android-commandlinetools`) [V]; cask **`android-platform-tools`** (adb 37.0.2) [V].

```
brew install openjdk@17
brew install --cask android-commandlinetools android-platform-tools
brew install gradle        # optional, only to generate the wrapper
# ~/.zshrc
export JAVA_HOME="$(brew --prefix openjdk@17)/libexec/openjdk.jdk/Contents/Home"
export ANDROID_HOME="$(brew --prefix)/share/android-commandlinetools"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export PATH="$JAVA_HOME/bin:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"
# non-interactive licenses + packages (note: the cask may place sdkmanager at $ANDROID_HOME/cmdline-tools/latest/bin or symlink it in brew bin; verify with `which sdkmanager`)
yes | sdkmanager --licenses
sdkmanager "platform-tools" "platforms;android-36" "build-tools;36.0.0"
```
Notes: `platform-tools` from sdkmanager duplicates the cask's adb; skip it if you use the cask. Set `sdk.dir=$ANDROID_HOME` in `local.properties` (or rely on ANDROID_HOME). If `--sdk_root` path is read-only/odd, pass `--sdk_root="$ANDROID_HOME"`. **Android Studio is not required**; CLI `./gradlew assembleDebug` is enough. AGP can also auto-download missing SDK components once licenses are accepted.
- Apple Silicon: cmdline-tools and build-tools 36 are native arm64/darwin; no emulator needed for Fire TV (use a real device).

## 6. Sideloading and launcher requirements

Sources: https://developer.amazon.com/docs/fire-tv/connecting-adb-to-device.html, https://developer.amazon.com/docs/fire-tv/developer-tools.html
- Fire TV: Settings > My Fire TV (or Device) > Developer Options > turn on **ADB Debugging** and **Apps from Unknown Sources** (newer Fire OS 8 builds also have an "Install unknown apps" per-app list for Downloader). If Developer Options is hidden: Settings > My Fire TV > About > tap the device name ("Your TV"/Fire TV Stick) 7 times [V].
- IP address: Settings > My Fire TV > About > Network (not the Network settings screen) [V].
- Commands [V]: `adb connect <ip>:5555` (any port 5555 to 5585); accept the "Allow USB debugging?" prompt on TV ("Always allow"); `adb devices`; `adb install -r app-debug.apk` (`-r` replaces; add `-d` for downgrade; use `adb shell am start -n <pkg>/.MainActivity` or `monkey -p <pkg> 1` to launch; `adb logcat` for logs).
- Alternative: the **Downloader** app (from Amazon Appstore) fetching an APK URL; requires per-app "install unknown apps" permission; fine for non-technical updates, host the APK on any HTTPS URL. Not available on Vega OS devices.
- Manifest for launcher visibility (standard Android TV; Amazon's `creating-media-streaming-app` page did not itself list these [U for Amazon-specific wording]):
  - `<uses-feature android:name="android.software.leanback" android:required="false"/>` and `<uses-feature android:name="android.hardware.touchscreen" android:required="false"/>` (also `android.hardware.faketouch` not required).
  - Main activity intent filter with `android.intent.action.MAIN` + `android.intent.category.LEANBACK_LAUNCHER` (add `LAUNCHER` too so it also appears on non-TV devices).
  - `android:banner="@drawable/banner"` on `<application>` or activity, **320 x 180 px** xhdpi drawable, include the app name in the image.
  - Declare `INTERNET`, `ACCESS_NETWORK_STATE`; use `android:usesCleartextTraffic="true"` if IPTV panels are plain HTTP (very common).
  - Handle D-pad/remote: no touch, back button, media keys.
