# Xtream Codes client reference (Android TV / Fire TV, live + EPG only)

Evidence labels: **[code]** = seen in open-source client source I read; **[doc]** = community API docs (the vendor's original docs are gone; the API is de facto, not specified); **[infer]** = my engineering judgment, NOT verified against a live panel. Verify the [infer] items against your own server early.

## Sources
- Kotlin/Compose-TV/Media3 Xtream client: https://github.com/SERFF/iptv-app (files read: `app/src/main/java/nl/vanvrouwerff/iptv/data/xtream/{XtreamApi,XtreamDtos,XtreamUrls}.kt`, `data/epg/XmltvParser.kt`, `data/remote/HttpClient.kt`)
- TS client with the most defensive parsing of EPG: https://github.com/kvnpyy/streamly (`src/lib/xtream.ts`, `xtream-types.ts`, `epg-time.ts`, `epg-text.ts`)
- Rust client types (lenient serde): https://docs.rs/crispy-xtream/latest/src/crispy_xtream/types.rs.html and `client.rs.html`
- Community endpoint reference: https://drm-free.duckdns.org/thegame_1980/xtream-codes-api-documentation/src/branch/master/ENDPOINT_REFERENCE.md and `.../XTREAM_CODES_API_DOCUMENTATION.md`
- Chillio: https://chillio.app and App Store listing https://apps.apple.com/us/app/chillio-iptv-smart-player-pro/id6478813450

## 1. Auth / account
`GET {base}/player_api.php?username=U&password=P` (no `action`).

```json
{
  "user_info": {
    "username": "U", "password": "P", "message": "",
    "auth": 1, "status": "Active",
    "exp_date": "1767225600", "is_trial": "0",
    "active_cons": "1", "created_at": "1600000000",
    "max_connections": "2",
    "allowed_output_formats": ["m3u8", "ts"]
  },
  "server_info": {
    "url": "host.example.com", "port": "80", "https_port": "443",
    "server_protocol": "http", "rtmp_port": "8880",
    "timezone": "Europe/London",
    "timestamp_now": 1730990000, "time_now": "2024-11-07 15:13:20"
  }
}
```
- Types are loose [code]: `auth` is int in most panels, `"1"` in some; `exp_date` is a unix-seconds *string*, or null/empty = never expires; `max_connections`/`active_cons`/`port`/`https_port` are strings (sometimes ints). crispy-xtream types them as `serde_json::Value` for exactly this reason. `server_info.url` is a bare host (no scheme) on most panels; `timestamp_now` is a number; `timezone` an IANA id.
- Bad credentials: [doc/infer] panels commonly return HTTP 200 with `user_info.auth = 0` (sometimes only `{"user_info":{"auth":0}}`, no `server_info`), others return 401/403 or an empty body/`[]`. Parser must tolerate missing `server_info` and non-object bodies. streamly treats `auth` of `0` or `"0"` as rejected.
- Expired/disabled [infer]: `auth=1` with `status` of `Expired` / `Banned` / `Disabled`; or `exp_date` < now (use `timestamp_now` from server, not the device clock). Rule: ok iff auth==1 && status equalsIgnoreCase "Active" && (exp_date blank || exp_date > server_now). Trial: `is_trial == "1"`. Show `message` if non-empty.
- Also surface `max_connections` to drive the multiview limit (section 5), and `allowed_output_formats` to choose m3u8 vs ts (section 3).

## 2. Live endpoints
- `player_api.php?username&password&action=get_live_categories` -> array
- `...&action=get_live_streams` -> array of all channels; `&category_id=N` filters (supported by the endpoint reference [doc]). For 10k+ channels fetch once without category_id and group locally.

```json
[{"category_id":"12","category_name":"UK | Sports","parent_id":0}]
```
```json
[{
  "num": 1, "name": "BBC One HD", "stream_type": "live",
  "stream_id": 12345, "stream_icon": "https://.../bbc1.png",
  "epg_channel_id": "bbc1.uk", "added": "1600000000",
  "is_adult": "0", "category_id": "12", "category_ids": [12],
  "custom_sid": "", "tv_archive": 1, "direct_source": "",
  "tv_archive_duration": 7, "thumbnail": ""
}]
```
Leniency requirements (all [code]):
- `category_id`: string in most, int in some; null/missing on some streams. Both SERFF and streamly keep it as a raw JSON element/String-coerce. `category_ids` is an int array (may be absent).
- `stream_id`: usually int, occasionally string. `num`: int or string.
- `tv_archive`: int or string `"0"/"1"`; `tv_archive_duration`: int or string (`"0"`, `""`).
- `is_adult`: int, string, or bool. `added`: unix string. `epg_channel_id`: null, `""`, or absent -- very common; those channels have no EPG via XMLTV mapping.
- `stream_icon`: null/`""`/relative or http (mixed content on HTTPS server!). `direct_source`: usually `""`; when non-empty some panels expect you to play it instead of the /live path (streamly does this).
- `category_name` can be numeric on odd panels. `parent_id` int or string.
- Response may be `[]`, `{}`, or `false` on error/empty; treat non-array as empty list.
- Recommendation: kotlinx.serialization `Json { ignoreUnknownKeys=true; isLenient=true; coerceInputValues=true }` (what SERFF uses) plus `JsonElement` fields with a helper `fun JsonElement?.asStringOrNull()/asIntOrNull()`; or a custom `JsonTransformingSerializer`. Parse via streaming `InputStream` (`decodeFromStream`) - big lists are many MB.

## 3. Stream URLs
- Live: `{scheme}://{host}[:port]/live/{user}/{pass}/{stream_id}.m3u8` or `.ts`. Extension-less `/{user}/{pass}/{id}` also exists [doc]. Percent-encode user/pass path segments (SERFF builds with OkHttp `addPathSegment`; streamly uses `encodeURIComponent`).
- Only offer formats present in `allowed_output_formats`.
- **ExoPlayer/Media3 choice [infer, not verified on a panel]:** default to `.m3u8` (HLS): Media3 `HlsMediaSource` handles it natively, gives reliable seeking/live-window, recovers from stalls, and works behind CDNs/redirects. Fall back to `.ts` (progressive MPEG-TS via `ProgressiveMediaSource`/`DefaultMediaSourceFactory` with `TsExtractor`) if HLS errors or is not in allowed formats; raw TS gives faster channel zap (no playlist round-trips) and lower latency but has no seek/DVR and can be less robust to hiccups. Make it a per-account setting and implement auto-fallback on `PlaybackException`. Both streamly (always `.m3u8`) and the docs list `ts` and `m3u8` as the standard pair. Panel internals: HLS connections are counted per segment request with cron cleanup, TS as one long connection [doc, unofficial] - relevant to max_connections.
- Redirects: `/live/...` typically answers 302/301 to a token URL or another edge host [infer]. OkHttp follows http<->https redirects by default (`followSslRedirects`), but Media3's default `DefaultHttpDataSource` (HttpURLConnection) does NOT follow cross-protocol redirects unless `setAllowCrossProtocolRedirects(true)`. Use `OkHttpDataSource` (media3-datasource-okhttp) or set that flag. Keep original `User-Agent` on redirected requests.
- Host mismatch: the host the user typed may differ from `server_info.url`/`port`/`https_port`/`server_protocol` (behind CDN, reverse proxy, custom domain, or panel misconfigured to report internal IP/http). [infer, common]: always use the user-typed base for API calls and for stream URLs by default; only fall back to `server_info` host if the typed one fails. If the user typed https, do not downgrade to `server_info.server_protocol`. SERFF just builds from the user's configured host (`XtreamUrls.stream(host, ...)`), ignoring server_info.
- Catch-up (out of scope): `{base}/timeshift/{user}/{pass}/{duration_minutes}/{yyyy-MM-dd:HH-mm}/{stream_id}.m3u8` (or `.ts`); start time is in the *server's* timezone (`server_info.timezone`) [code: SERFF `XtreamUrls.timeshift`]. Alternative format `YYYYMMDD-HH` seen in docs. Only channels with `tv_archive=1` and `tv_archive_duration` days support it. Also `get_simple_data_table` rows carry `has_archive`.

## 4. EPG
### get_short_epg
`player_api.php?username&password&action=get_short_epg&stream_id=ID&limit=N` (default limit 4 [doc]).
```json
{"epg_listings":[{
  "id":"123456","epg_id":"88","title":"QmJjIE5ld3M=","lang":"en",
  "start":"2024-11-07 18:00:00","end":"2024-11-07 18:30:00",
  "description":"VG9uaWdodCdzIGhlYWRsaW5lcw==",
  "channel_id":"bbc1.uk",
  "start_timestamp":"1730991600","stop_timestamp":"1730993400",
  "now_playing":1,"has_archive":0
}]}
```
- `title` and `description` are **base64 (UTF-8)** on standard panels [doc: crispy-xtream "decoded transparently"; code: streamly `decodeEpgText`], but some panels send plain text. Heuristic (streamly): matches `^[A-Za-z0-9+/=\s]+$`, length%4==0, >8 chars, decoded is >85% printable, else keep raw. Better: try strict decode, check valid UTF-8, fall back to raw. Short plain words (e.g. "News") can look like valid base64 -- length >8 guard mitigates but is imperfect.
- `start`/`end` are human strings in **server local time** (no zone) - do not use. Prefer `start_timestamp`/`stop_timestamp` (unix seconds, usually strings; a few panels emit ms -> if >1e10, divide by 1000, per streamly `epgUnixSeconds`). Fallback to parsing `start`/`end` in `server_info.timezone` only if timestamps are missing. Some panels wrap listings under other keys (`epgs`, `epg`, `listings`) or return a bare array - streamly `extractXtreamEpgPayload` handles that.
- Timezone pitfalls: unix timestamps are correct when present, but some panels compute them from server-local time incorrectly, producing a constant offset (symptom: "now playing" is off by N hours). Mitigation: offer a per-account EPG offset (hours) setting; sanity check using `timestamp_now` vs device clock (device clock skew on Fire TV is a real problem, so prefer `timestamp_now + (elapsedRealtime delta)`).
- Requires one HTTP call per channel -> fine for now/next on a focused channel, unusable for a grid of thousands.

### get_simple_data_table
`...&action=get_simple_data_table&stream_id=ID` -> same `epg_listings` shape but the *full* schedule for that channel (days), with `has_archive`. Per-channel; use for a channel detail view (or as fallback when `epg_channel_id` is missing - streamly's second tier).

### xmltv.php (full guide)
`GET {base}/xmltv.php?username&password[&prev_days=0&next_days=1]` (`prev_days` default 1, `next_days` default 1 per [doc]; many panels ignore them). Output is XMLTV; typically gzip-compressed on the wire and 10-50 MB uncompressed on big providers [code comments, SERFF]. Format:
```xml
<tv generator-info-name="...">
  <channel id="bbc1.uk"><display-name>BBC One HD</display-name><icon src="..."/></channel>
  <programme start="20241107183000 +0000" stop="20241107190000 +0000" channel="bbc1.uk">
    <title lang="en">News</title><desc lang="en">...</desc>
  </programme>
</tv>
```
- Map `programme@channel` / `channel@id` to the stream's `epg_channel_id` (exact string match; case-insensitive fallback is cheap insurance). Many streams share one `epg_channel_id` (HD/SD/regional dupes) -> store programmes by xmltv channel id, join at query time. Streams with blank `epg_channel_id` get no guide row (optionally fuzzy-match `display-name` to stream name as a last resort - not recommended for MVP).
- Time: `YYYYMMDDHHMMSS +ZZZZ`; offset may be missing (treat as UTC, as SERFF's `parseXmltvTime` does) or `+0100`. Text is plain (NOT base64) here. Use `XmlPullParser` (android.util.Xml) with `FEATURE_PROCESS_NAMESPACES=false`, `@Streaming` retrofit/OkHttp body, skip unneeded elements; filter programmes at parse time (known channel ids; time window now-2h..now+24h/48h) and batch-insert (e.g. every 2k rows) into Room/SQLite in a transaction. See SERFF `XmltvParser.kt` - note it accumulates a List; for 50 MB feeds prefer batch inserts rather than a full in-memory list.
- OkHttp transparently ungzips if you don't set `Accept-Encoding` yourself. Use a long read timeout (120s, per SERFF) since panels generate XMLTV slowly; some rate-limit it (one refresh every few hours max).

### Recommendation for the guide grid (many channels x ~24h)
Use **xmltv.php** as the primary source: one request, background refresh (WorkManager, every ~6-12h, plus on first launch), streamed parse -> SQLite (Room) table `programme(channelKey, startMs, stopMs, title, desc)` indexed on (channelKey, startMs). Grid reads only the visible rows/time window from SQLite (Paging / LazyColumn of channels, each querying its window), never holding the whole EPG in memory. Use `get_short_epg` (limit 2-4) only for (a) the focused/mini-player "now/next" before XMLTV finishes, (b) panels where xmltv.php is empty/disabled/403, and (c) visible-channel lazy fill with a concurrency limit (streamly uses an `epg-fetch-limiter`). Cache: ETag/Last-Modified rarely supported -> use TTL (6-12h), keep last good copy, prune programmes ended >2h ago, store `fetchedAt`; cache `get_live_streams`/categories on disk (TTL ~1h-1d, manual refresh) so launch is instant; SERFF uses a 20 MB OkHttp disk cache. streamly's browser cache keeps provider EPG for 30 min.

## 5. Gotchas
- **User-Agent**: panels can block empty UAs and apply per-user allowed/blocked UA lists (USER_AGENT_BAN, EMPTY_UA codes) [doc, unofficial analysis of panel v2.9.2]. Always send a non-empty UA. Default OkHttp UA (`okhttp/4.x`) and ExoPlayer's default (`ExoPlayerLib/x`) are sometimes blocked by providers [infer]; make UA configurable in settings, defaulting to a common player-like string (e.g. `VLC/3.0.20 LibVLC/3.0.20` is what many IPTV apps use; or your own app name) and apply it to BOTH the API client and the Media3 data source (and to redirect hops). Verify with the user's actual server.
- **max_connections** (typ. 1-5, from `user_info`; `active_cons` shows current): exceeding yields USER_ALREADY_CONNECTED -> stream refused (HTTP status varies, often 403/404/empty) or the oldest connection is dropped [doc/infer]. A 4-tile multiview needs 4 simultaneous connections: gate it on `max_connections >= tiles` (show N tiles = min(4, max_connections)); only the focused tile plays audio but all 4 count. Release the player (stop+release) before zapping to avoid transient double-count; HLS connections linger until the panel's cron cleans up (so rapid zapping with HLS can trip the limit briefly) [doc, inference for effect]. Remember the main-player + preview + multiview must share a single connection budget; do not prefetch/preview channels while at the limit. Poll `active_cons` sparingly.
- **Rate limiting / flood**: panels (and CDNs/fail2ban) may throttle or ban IPs for hammering `player_api.php`. Do not call `get_short_epg` for thousands of channels; use XMLTV; cap concurrency (2-4); back off on 429/5xx.
- **Compression**: send `Accept-Encoding: gzip` (OkHttp default) - JSON lists and XMLTV compress ~10x. Don't manually set the header or OkHttp won't auto-decompress.
- **Large lists (10k+ channels)**: JSON `get_live_streams` can be 5-20 MB; stream-decode (`decodeFromStream`), insert into Room in batches off the main thread, never keep raw JSON strings. Index by category; use paged/virtualized lists (Compose TV `LazyColumn`/`TvLazyColumn`; Fire TV has weak CPUs and ~1-2 GB RAM - keep Coil image sizes small and sized to the tile, enable disk cache). Search = SQLite FTS or `LIKE` on a normalized-name column. Category list ordering: respect server order; hide adult via `is_adult`/name filters (SERFF has a `CategoryFilter`).
- **HTTPS**: cert problems on cheap panels (self-signed/expired) are common; do not disable validation by default - offer an explicit per-account "allow invalid certificate" toggle if you want parity with other clients. Icons/streams may be http while API is https -> `usesCleartextTraffic`/network security config must allow it (Fire OS 7/Android 9+ blocks cleartext by default).
- **Credentials in logs**: redact `username=`/`password=` and `/live/u/p/` paths (SERFF `HttpClient.redact` is a good model). Credentials appear in the media URL, so also strip them from analytics/crash reports.
- **Empty/odd responses**: panels return `[]`, `{}`, `false`, HTML error pages (Cloudflare), or 200 with a JSON `{"user_info":{"auth":0}}`. Check content-type/first char before parsing.
- **Clock/timezone**: use `server_info.timezone` + `timestamp_now` to correct the guide (section 4).

## 6. Chillio (reference UX; sources: chillio.app, App Store listing, third-party comparisons)
Primarily an Apple-platform app (iOS/iPadOS/tvOS/macOS; Android listed on its site; Android TV/Fire TV parity unverified). Reported features worth copying for an MVP:
- Full TV guide (EPG grid) with now/next indicators and per-programme details; guide spans ~3 days ahead (listing says "3 days ahead"). Preview what's on across channels from the guide.
- Favorites (quick add from the channel list/player) and playlist/group management; imported channels organized into groups/categories.
- Multiview player (several channels at once, switch audio between tiles) - exactly your 4-tile feature; on Apple TV also PiP.
- Pause live / timeshift / catch-up ("pick up where you paused") - out of scope for you.
- Continue watching / resume, multiple profiles, themes, iCloud sync of state; free tier with paid premium.
- Search, recents, and mini-player were NOT confirmed on chillio.app; treat as your own design choices (recents + search are cheap and standard, and the SERFF Compose-TV app is a good structural reference: wizard/onboarding -> channels -> player, settings, profiles).
MVP copy list: (1) categories + all-channels list with logos, (2) favorites row, (3) recents row, (4) text search, (5) EPG grid with now line and focus-to-details panel, (6) fullscreen player with channel up/down zapping, number entry and info banner showing now/next, (7) multiview 2x2 with one audio tile, (8) settings: UA, output format, EPG refresh/offset, account info (exp date, connections). Do not copy Chillio branding/assets.

## Key unverified items to test against your actual panel
1. Is `/live/...` a redirect, and to what (cross-protocol, other host)?
2. Does `.m3u8` vs `.ts` both work under Media3, and which zaps faster?
3. Exact `auth`/`status` behavior for bad/expired creds.
4. Is the UA filtered (try default okhttp/ExoPlayer UA vs custom)?
5. xmltv.php size, whether `epg_channel_id` mapping is complete, EPG timestamp offset correctness.
6. How the panel reports max-connection violations (status code) and how fast HLS connections release.
