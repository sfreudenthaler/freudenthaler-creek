# Shared test fixtures

Provider responses and guide files that **both apps must parse the same way**. Android (`app/src/test/.../FixtureTest.kt`) and Apple (`tvos/BonairTVTests/FixtureTests.swift`) each run every case here. A provider or guide quirk is written down once, and both apps have to agree. See `docs/spec.md`.

| Folder | A case is | The expected result |
|---|---|---|
| `xtream/account/` | a `player_api.php` login response (any extension) | `<name>.expected.json`: `{"status", "expiresAt", "maxConnections", "activeConnections", "formats"}`, or `{"error": "..."}` |
| `xtream/categories/`, `xtream/channels/` | a `get_live_categories` / `get_live_streams` response | `<name>.expected.json`: the parsed list |
| `xmltv/` | an XMLTV guide (`.xml`, or `.xml.gz`) | `<name>.expected.json`: `{"epgIds", "from", "to", "programmes"}` |
| `text/` | a table file: rows of `{"in", "out"}` (or a few named fields) | in the same row |

**Adding a case:** drop in the input and its `<name>.expected.json`, or add a row to a table. No test code is needed. A case without its expected file fails both apps, and so do an expected file without its case, an empty folder or table, and a table no test reads. A case that fails or throws is reported by its file name, and the other cases still run. Case names have no dots before the extension.

**Rules:**
- **Synthetic only.** Never put a real provider's host, account or guide here.
- Account cases are parsed as of `2024-11-07T12:00:00Z` (`1730980800000` ms). Times are epoch milliseconds, and `null` means none.
- `xtream/account/rejected-empty.txt` is an empty response and must stay 0 bytes, and both apps check that. Editors like to add a newline.

**Run both:**

```bash
./gradlew :app:testDebugUnitTest
xcodebuild test -project tvos/BonairTV.xcodeproj -scheme BonairTV -destination 'platform=tvOS Simulator,name=Apple TV 4K (3rd generation)' -only-testing:BonairTVTests
```

(Android needs `JAVA_HOME` set as in the main README.)
