# BonairTV: spec

A client for an Xtream Codes server, for Android TV and Apple devices. It covers live TV, an EPG guide, multi-view (2×2 quad or picture-in-picture), and movies and shows on demand (Android only for now). There is no DVR or catch-up.

This spec defines behaviour for **both codebases**. A feature PR updates it, along with both apps or a note on why one doesn't need it (see the PR template). Research behind the decisions is in [research/xtream.md](research/xtream.md) and [research/firetv.md](research/firetv.md). The Apple port's own decisions are in [superpowers/specs/2026-11-07-tvos-port-design.md](superpowers/specs/2026-11-07-tvos-port-design.md).

## Platforms

| Codebase | Language | Devices |
|---|---|---|
| Android, in `app/` | Kotlin, Jetpack Compose | Fire TV Stick 4K Max 2nd gen (primary), Fire TV Stick 4K 1st gen, Bell Fibe TV box (Android TV 14) |
| Apple, in `tvos/` | Swift, SwiftUI | Apple TV 4K (tvOS 18+), Mac (macOS 15+) |

Both talk to the same panel and are tested against the same fake panel (`tools/fake_xtream.py`) and the same parsing fixtures (`fixtures/`).

### Platform differences

| | Android TV | Apple |
|---|---|---|
| Playback | Media3. Settings → Stream format: Auto (HLS, falling back to TS once), HLS or TS. A 503 is retried every 0.5 s up to 20 times before the fallback and backoff | AVFoundation, HLS only, so there's no Stream format setting. A 503 is retried every 0.5 s up to 20 times; otherwise a failed stream reloads once, then retries with backoff |
| On Demand | Yes | Not yet. AVFoundation can't open MKV, a common movie format, so it needs another player or an MP4-only version |
| ☰ menu | The ☰ button; on remotes without one (Bell), hold OK | Siri Remote: hold the clickpad, or press Play/Pause. Mac: Space or right-click |
| Moving and selecting | D-pad and OK. CH+ / CH− zap in the player | Siri Remote clickpad or swipes. Mac: arrow keys, two-finger scroll, Return or a click |
| Back | Back | Back. Mac: Esc, or ‹ Back in the title bar |
| Window | Full screen | Apple TV: full screen. Mac: a window whose picture, below the title bar, stays 16:9 at any size, down to 480×270. Keep on Top (View menu, ⇧⌘T, or the pin in the title bar) floats it above other apps. Hide Title Bar (View menu, ⌥⌘T; on until turned off) gives the whole window to the picture; the bar comes back over it while the pointer is near the top. Full screen hides the bar the same way, and hides the pointer after 3 s without moving |
| Settings and password | `SharedPreferences`; the password is AES-GCM with an Android Keystore key | `UserDefaults`; the password is in the Keychain |
| "Allow invalid certificates" | API, streams and logos | Sign-in, guide and logos. Video always checks certificates |
| Install | Sideloaded APK from the GitHub release | Apple TV: `tvos/install.sh` from a Mac, weekly (a free team's signature lasts 7 days). Mac: `tvos/install-mac.sh`, which doesn't expire |

## Android target

- **Primary device:** Fire TV Stick 4K Max 2nd gen. It runs Fire OS 8 (API 30), has a MediaTek MT8696T and 2 GB RAM.
- **SDK levels:** `minSdk 25` (Fire OS 6+, with core library desugaring for `java.time`), `targetSdk 34`, `compileSdk 37` (OkHttp 5.5 requires it).
- **Unsupported:** Vega OS sticks (4K Select, HD 2nd gen, 4K 3rd gen) cannot install APKs.
- **Server:** Xtream panel over HTTPS with username and password. The account allows 4 concurrent streams from 2 IPs.

## Stack

**Apple:** Swift 5 mode with main-actor default isolation, SwiftUI, AVFoundation (`AVPlayer`), `URLSession`, Foundation `XMLParser`, SQLite through `libsqlite3`, `UserDefaults` + Keychain, and Swift Testing / XCTest. No third-party packages. The Mac app is the same target built for macOS (Mac-only code in `tvos/BonairTV/Mac.swift`).

**Android:**

| Piece | Choice |
|---|---|
| Language/build | Kotlin 2.4.21 (AGP built-in Kotlin), AGP 9.5.1, Gradle wrapper 9.8.2, JDK 25 |
| UI | Jetpack Compose (BOM 2026.09.00) + `androidx.tv:tv-material` 1.1.0, plain `LazyColumn`/`LazyRow` |
| Playback | Media3 1.11.1: `exoplayer`, `exoplayer-hls`, `datasource-okhttp`, `ui` (PlayerView, SurfaceView) |
| Network | OkHttp 5.5.1, one shared client (UA + TLS setting) used by API, Media3 and Coil |
| JSON | Platform `org.json` (coerces string/int, which is what lenient Xtream parsing needs) |
| EPG storage | Platform SQLite (`SQLiteOpenHelper`) |
| Settings | Platform `SharedPreferences`; password encrypted with an Android Keystore AES-GCM key |
| Images | Coil 3.6.3 (`coil-compose`, `coil-network-okhttp`) |
| Tests | JUnit 4 on the JVM, plus `org.json` and `kxml2` test deps |

Deliberately left out: DI framework, navigation library, Room, kotlinx.serialization, DataStore, and appcompat.

Maven is not an option. The Android Gradle Plugin is the only maintained Android build. The old Maven plugin died in 2018 and can't handle AARs, Compose or D8/R8.

## Screens and controls

The Fire TV remote has D-pad, OK, Back, ☰ (Menu), Play/Pause, FF/RW and Home. It has **no number keys**, so there is no channel-number entry.

Most Android TV remotes (e.g. Bell Fibe) have no ☰, so **holding OK** opens the same menu everywhere ☰ does. In the guide and multi-view, OK acts on release, so a hold never also plays or opens the tile. The menu ignores the held OK that opened it. Remotes with **CH+ / CH−** change channel in the player.

### Login
- Fields: server URL, username, password (masked), and an "Allow invalid certificates" toggle. The toggle lives here because a bad certificate would otherwise block the first login.
- **Server URL normalization:** trim, default the scheme to `https://`, and strip a trailing `/` or `player_api.php`.
- On success, the app saves the account and shows the guide.
- On failure, it shows the server's reason: bad credentials, expired, banned, network, or TLS.

### Guide (home screen)
- **Left rail:** Settings, Search, On Demand (Android), Multi-view, Favorites, Recents, All, then server categories.
- **Detail header** for the focused programme: title, time range and description.
- **Grid:**
  - A channel column (logo, name) and a timeline in 30-minute slots, with about 2.5 hours visible.
  - The grid starts at now, rounded down to 30 minutes, and scrolls right to +36 hours.
  - A vertical "now" line marks the current time.
  - Cell width is proportional to duration.
  - A channel with no EPG gets a single "No information" cell.
- **Movement:**
  - Focus is the app's own state (row, time), not automatic focus search.
  - Left/right moves between programmes and scrolls time.
  - Up/down changes rows and keeps the time position.
  - Left at the first cell goes to the rail.
- **Keys:**
  - OK plays the focused channel. The zap list is the current category.
  - ☰ opens the channel menu: Favorite on/off, Add to multi-view.
- **Pick mode:** the same screen, reused to choose a channel for a multi-view tile. In pick mode OK returns the channel and the menu is hidden.
- **Search:** two sections of results.
  - **Channels:** channel names containing the text (case-insensitive substring).
  - **Shows:** current and upcoming programmes whose title or description contains the text (2+ characters, 300 ms debounce). Title matches come first, then soonest. Each row shows "On now / Today / Tomorrow / date", the time range and the channel. OK plays that channel.

### Player
- Full screen, with no transport controls.
- **Banner:** shown for 4 s on start, on each zap, and on OK/Left/Right. It has the logo, name, current programme with a progress bar, and the next programme.
- **Keys:**
  - Up/Down zaps through the zap list and wraps around.
  - ☰ opens a menu: Favorite on/off, Picture-in-picture, Add to multi-view.
  - Back returns to the guide.
- Each played channel is added to Recents (most recent first, max 20).

### Multi-view
`App.tiles` holds 4 slots that persist while the app runs. `App.layout` is `QUAD` or `PIP`.

- **QUAD:**
  - A 2×2 grid. Only the first `min(4, maxConnections)` tiles play; the others show "Connection limit".
  - The D-pad moves focus between tiles.
- **PIP:**
  - `tiles[0]` fills the screen and `tiles[1]` is an inset in the bottom-right at about 30% width.
  - The D-pad toggles focus between main and inset.
- **Focus and audio:** the focused tile has a white border and the **only unmuted audio** (volume 0 on the rest).
- **OK:**
  - An empty tile opens the picker.
  - A filled tile plays that channel full screen.
- **☰** opens a menu: Change channel, Remove, Switch to PiP/Quad, and Swap (PiP only).
- **Back** exits to the guide and keeps the tiles.
- **Entry points:**
  - Player ☰ → Picture-in-picture: sets `layout=PIP` and `tiles[0]=current`, opens the picker for `tiles[1]`, then shows multi-view.
  - ☰ → Add to multi-view (from the guide or player): sets `layout=QUAD`, puts the channel in the first empty playable tile (or replaces the last one), then shows multi-view.
- **Switching screens:** release every player before starting the next screen's players. Lingering connections count against the 4-stream limit.

### On Demand (Android)
A separate area with its own look (posters, warm colours), opened from the rail. It has no favorites, picture-in-picture or multi-view.

- **Tabs:** Movies, Shows and Search. Back goes up to the tabs, then to the guide.
- **Movies and Shows:** one row of posters per provider category, in the provider's order. "Netflix" and similar folders are simply the provider's categories.
  - A row loads when it scrolls into view and stays there 250 ms, and reads only the first 20 titles. "See all", left of the first poster, opens the whole category as a grid.
  - **Continue watching** is the first row once something is part-watched. ☰ or hold OK removes a title.
- **Search:** movies, shows and folder names containing every word typed, in any order, ignoring case, accents and punctuation (2+ characters).
- **Title page:** year, length, rating, genre and plot, then Play, or Resume and Start over. A series adds seasons and episodes, with progress on each, and offers the next episode to watch.
- **Player:** Media3's own controls (seek, ±10 s, subtitles, audio track, speed, previous and next episode). Episodes play on one after another. Back hides the controls, then leaves. Leaving the app stops the stream; coming back, it's paused at the same spot.
- **Progress** is saved every 10 s and on leaving. 95% counts as finished. Sign-out clears it, because ids differ between providers.

### Settings
- Account status, expiry date, and connections (active/max).
- Stream format: Auto, HLS or TS (Android only; Apple plays HLS).
- EPG time offset in hours, from -12 to +12.
- "Allow invalid certificates" toggle, with a warning line.
- Refresh guide now, showing when it was last refreshed.
- Sign out, which clears the account, EPG and in-memory lists.

## Data

Provider responses and guide files that both apps must parse the same way are shared fixtures in [`fixtures/`](../fixtures/README.md). A new provider or guide quirk gets a fixture there, and both apps' tests pick it up.

### Xtream API

All requests go to `{server}/player_api.php?username=&password=[&action=]`.

- **Login** (no action): the account is OK only if `user_info.auth == 1`, `status == "Active"`, and `exp_date` is blank or in the future.
  - Read `max_connections`, `active_cons` and `allowed_output_formats`.
  - A 401, an empty body, `[]` or HTML count as invalid credentials.
- **Categories:** `get_live_categories` returns `category_id` and `category_name`.
- **Channels:** `get_live_streams`, all of them in one call, grouped locally. Fields: `stream_id`, `name`, `stream_icon`, `epg_channel_id`, `category_id` and `num`.
  - Numbers and IDs may arrive as strings, ints or null. Blank strings become null.
  - A number out of range, like `1e20`, counts as missing, here and at login: `num` becomes 0 and `max_connections` 1.
- **Stream URL:** `{server}/live/{user}/{pass}/{stream_id}.{m3u8|ts}`, with the user and password URL-encoded. Apple always uses `m3u8` (see [Platform differences](#platform-differences)).
  - Android: Auto mode tries `m3u8` first and falls back to `ts` once on a source error.
  - Android: if `allowed_output_formats` doesn't list `m3u8`, Auto uses `ts`. Apple refuses the sign-in instead, because it can't play `ts`.
- **On Demand:** `get_vod_categories` / `get_series_categories`, `get_vod_streams` / `get_series` (with `category_id` for one category), `get_vod_info&vod_id=` and `get_series_info&series_id=`.
  - Streams are at `{server}/movie/{user}/{pass}/{stream_id}.{container_extension}` and `{server}/series/{user}/{pass}/{episode id}.{container_extension}`. A missing extension means `mp4`.
  - Libraries can pass 100,000 titles, so lists are parsed as a stream, never as one string.
  - Xtream has no search call. Opening Search copies all names into `titles.db`, at most once a day, in batches of 1,000, so the first run is searchable while it fills. Progress is in `watch.db`, a separate file so that saving it never waits for the index.
- **Guide:** `xmltv.php` is at `{server}/xmltv.php?username=&password=`.
- **Server errors (5xx):** each request (API and guide) is tried up to 8 times, 0.5 s apart, because an overloaded panel turns away most requests but not all. If loading channels still fails, the error screen offers an Auto-retry toggle (off by default, remembered) that retries every 30 s. Retry stays.
- **User agent:** the constant `BonairTV/0.1`. Make it configurable only if the panel rejects it.
- **Never log URLs.** The credentials are in the path.

### EPG
- `xmltv.php` is streamed through `XmlPullParser` on Android. On Apple it goes through Foundation's `XMLParser`.
- **HTML entities** in guide text are decoded the same way on both, from one table (`htmlEntities` in each `Epg`): all of Latin-1 plus HTML 4's punctuation. `&nbsp;` becomes a plain space, so search finds it. The `xmltv/html-entities` fixture lists every entity in the table.
  - An unknown entity is dropped when the feed has a DOCTYPE, as XMLTV feeds do. Without one, Android shows it as written.
- Keep only `<programme>` elements whose `channel` is a known `epg_channel_id` and that overlap `[now-2h, now+36h]`.
- On each refresh, replace the table in one transaction.
- **Time format:** `yyyyMMddHHmmss ±HHMM`. A missing offset means UTC.
- **Stored fields:** epoch milliseconds in UTC, title and description.
- `Epg.offsetMs` (from the settings offset) is added to start and end on read.
- **Refresh:** on launch when older than 12 hours, from Settings, and when the channel list changes after sign-in.
- Index on `(epg_id, start)`.

## Networking and security
- Cleartext is allowed (`usesCleartextTraffic="true"` on Android, `NSAllowsArbitraryLoads` on Apple). Many panels redirect `/live` to plain HTTP, and logos are often HTTP.
- "Allow invalid certificates" is **off by default**. What it covers differs by app (see [Platform differences](#platform-differences)).
  - Android: when on, the shared OkHttp client trusts any certificate and hostname. It covers the API, streams and logos, because streams are often redirected to load-balancer hosts.
  - Apple: it covers sign-in, the guide and logos. Video always checks certificates.
- The password is encrypted with the Keystore on Android and kept in the Keychain on Apple. Nothing sensitive goes to logs.
- No analytics and no third-party endpoints.

## Code layout

The two apps have the same files, by role.

| Role | Android: `app/src/main/java/com/sfreudenthaler/creek/` | Apple: `tvos/BonairTV/` |
|---|---|---|
| App-wide state, sign-in/load/EPG refresh glue, `MultiLayout` | `App.kt` | `App.swift` |
| Models, HTTP client, `Xtream` API client, pure parse functions | `Xtream.kt` | `Xtream.swift` |
| Settings, password storage, favorites/recents | `Store.kt` | `Store.swift` |
| XMLTV parser, SQLite store and queries | `Epg.kt` | `Epg.swift` |
| `LivePlayer` (fallback/retry/mute/cap), `VideoSurface` | `Players.kt` | `Players.swift` |
| Full-screen player, banner, zapping, player menu | `PlayerScreen.kt` | `PlayerScreen.swift` |
| Quad and PiP layouts, focus/audio, tile menu | `MultiViewScreen.kt` | `MultiViewScreen.swift` |
| Navigation, theme, startup | `MainActivity.kt` | `BonairTVApp.swift` |
| Login form | `LoginScreen.kt` | `LoginScreen.swift` |
| Rail, EPG grid, search, pick mode | `GuideScreen.kt` | `GuideScreen.swift` |
| Shared `ActionMenu`, remote input, theme helpers | `Ui.kt` | `Ui.swift` |
| On Demand data: parsing, search index, watch progress | `Vod.kt` | — |
| On Demand home, search, category grid, title page | `OnDemandScreen.kt` | — |
| Movie and episode player | `VodPlayerScreen.kt` | — |
| Settings screen | `SettingsScreen.kt` | `SettingsScreen.swift` |

**Tests:**
- Both apps run every case in [`fixtures/`](../fixtures/README.md): `app/src/test/.../FixtureTest.kt` and `tvos/BonairTVTests/FixtureTests.swift`. That covers lenient account, category and channel parsing, out-of-range numbers, the auth rules, server-URL cleanup, credential encoding in URLs, XMLTV times, window and channel filtering, gzipped guides, guides without a DOCTYPE, and search escaping.
- Platform-only tests stay with each app. On Apple, `tvos/BonairTVTests/` covers the SQLite store, sessions and remote input, and `tvos/BonairTVUITests/` holds the UI tests against the fake panel.

## Multi-view performance plan
- The research estimates 4×720p is realistic on the MT8696T and 4×1080p30 is plausible but unproven.
- Background tiles use `setMaxVideoSize(1280,720)`, `setMaxVideoBitrate(3_000_000)` and (Android only) smaller buffers. This only helps when HLS offers more than one variant.
- Tiles start one at a time, about 300 ms apart.
- Android: the PiP inset's SurfaceView uses `setZOrderMediaOverlay(true)` so it draws above the main video.
- If 4-up stutters on the device, the next step is an automatic tile-quality step-down. It is not built in v1.

## Test on the real device and panel
- Whether `/live` redirects, and HLS vs TS behaviour under Media3.
- XMLTV size, and how many channels have an `epg_channel_id`.
- Whether the EPG timezone is right, or the offset setting is needed.
- 4-up decode smoothness and memory use.
- How the panel reports going over the connection limit.

## Build and install
See the README: the Android build and sideload, the Apple TV section, and the Mac section.
