# Shared spec and test fixtures Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Both codebases (Android in `app/`, Apple in `tvos/`) parse the same shared sample files in `fixtures/` and must agree. `docs/spec.md` describes both apps, and a PR template keeps them in step.

**Architecture:**
- Each fixture is a provider response or guide file next to a `<name>.expected.json`, or a row in a small table file.
- Each app has one test per fixture kind. It loops over every case in that folder, so a new fixture needs no test code.
- The paired inline parsing tests that both apps have today move into fixtures and are deleted.

**Tech Stack:** Kotlin + JUnit 4 + `org.json` + kxml2 (already test dependencies); Swift Testing + Foundation `JSONDecoder`.

**Spec:** `docs/superpowers/specs/2026-11-17-shared-spec-and-fixtures-design.md`

## Global Constraints
- Every fixture is synthetic: no real provider hosts, accounts or guide data.
- No new dependencies in either app, and no new tools to run the tests.
- Fixtures are never bundled into a shipped app. Android reads them as test resources; Swift reads them from the source tree with `#filePath`.
- Work on a new branch `chore/shared-fixtures` cut from `main`. PR #8 (`feat/macos-app`) stays separate. `main` has only the tvOS Apple target, so Apple tests run on the tvOS simulator.
- Account cases are parsed as of `2024-11-07T12:00:00Z`, which is `1730980800000` ms. The constant lives in both tests and in `fixtures/README.md`.
- Times in expected files are epoch milliseconds. A missing value is JSON `null`.
- Commits end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Push nothing until the user asks.
- Commands:
  - Android: `export JAVA_HOME=$(brew --prefix openjdk@25)/libexec/openjdk.jdk/Contents/Home ANDROID_HOME=$(brew --prefix)/share/android-commandlinetools; ./gradlew :app:testDebugUnitTest`
  - Apple: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test -project tvos/BonairTV.xcodeproj -scheme BonairTV -destination 'platform=tvOS Simulator,name=Apple TV 4K (3rd generation)' -only-testing:BonairTVTests`

## Review Focus
1. **A missing or moved fixtures folder passes vacuously.** Each kind's test must fail when it finds zero cases. Covered by an `isNotEmpty` check in both loaders (Task 1).
2. **A fixture added without its `.expected.json`.** It must fail, not be skipped. Covered by both loaders (Task 1).
3. **A fixture changes and only one app notices.** A changed expected value must fail both suites. Covered by the mutation check (Task 1 Step 6, Task 2 Step 5).
4. **Fixtures leaking into a shipped app.** Check the built tvOS app and the Android test-only resources (Task 1 Step 7).
5. **Editors adding a newline to the "empty response" fixture.** It must stay 0 bytes. Created with `: >` and noted in the README (Task 1, Task 3).

---

### Task 1: Provider-response fixtures (accounts, categories, channels) in both apps

**Files:**
- Create: `fixtures/xtream/account/*` (12 cases), `fixtures/xtream/categories/*` (2), `fixtures/xtream/channels/*` (2)
- Create: `app/src/test/java/com/sfreudenthaler/creek/FixtureTest.kt`
- Create: `tvos/BonairTVTests/FixtureTests.swift`
- Modify: `app/build.gradle.kts`. Add `fixtures/` as a test resources folder: `android.sourceSets["test"].resources.srcDir(rootProject.file("fixtures"))`, or the current AGP equivalent.
- Modify: `app/src/test/java/com/sfreudenthaler/creek/ParsingTest.kt` and `tvos/BonairTVTests/ParsingTests.swift`. Delete `accountValid`, `accountStringTypedNumbersAndNoExpiry`, `accountDefaults`, `accountRejected`, `channelsLenient` and `categories`.

**Interfaces:**
- Produces, Kotlin: `fun cases(dir: String): List<Pair<File, File>>`, giving (input, expected) for each file in a test-resources folder that doesn't end in `.expected.json`.
- Produces, Swift: `func cases(_ dir: String) -> [(input: URL, expected: URL)]` over `fixturesRoot = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../fixtures").standardized`.
- Both loaders fail the test when the folder has no cases or a case has no expected file. Kotlin uses `assertTrue`, and Swift uses `Issue.record`, then returns what it found.

**Fixture contents.** These are the cases the paired tests check today; each expected file shows the JSON to write.

`account/`: success is `{"status","expiresAt","maxConnections","activeConnections","formats"}`, failure is `{"error": "..."}`.

| Input file | Body | Expected |
|---|---|---|
| `valid.json` | `{"user_info":{"auth":1,"status":"Active","exp_date":"1767225600","max_connections":4,"active_cons":1,"allowed_output_formats":["m3u8","ts"]},"server_info":{"url":"x"}}` | `"Active"`, `1767225600000`, 4, 1, `["m3u8","ts"]` |
| `string-numbers-no-expiry.json` | `{"user_info":{"auth":"1","status":"active","exp_date":null,"max_connections":"2","active_cons":"0"}}` | `"active"`, null, 2, 0, `[]` |
| `expiry-empty-string.json` | `{"user_info":{"auth":1,"status":"Active","exp_date":""}}` | `"Active"`, null, 1, 0, `[]` |
| `expiry-null-string.json` | same, with `"exp_date":"null"` | `"Active"`, null, 1, 0, `[]` |
| `blank-max-connections.json` | `{"user_info":{"auth":1,"status":"Active","max_connections":""}}` | `"Active"`, null, 1, 0, `[]` |
| `rejected-auth-0.json` | `{"user_info":{"auth":0}}` | error `Invalid username or password` |
| `rejected-array.json` | `[]` | same error |
| `rejected-empty.txt` | (0 bytes, made with `: >`) | same error |
| `rejected-html.html` | `<html><body>Forbidden</body></html>` | same error |
| `rejected-no-user-info.json` | `{"server_info":{}}` | same error |
| `expired.json` | `{"user_info":{"auth":1,"status":"Active","exp_date":1700000000}}` | error `Account expired` |
| `banned.json` | `{"user_info":{"auth":1,"status":"Banned"}}` | error `Account Banned` |

`categories/`: the expected file is an array of `{"id","name"}`.
- `two-categories.json`, with body `[{"category_id":"12","category_name":"UK | Sports","parent_id":0},{"category_id":3,"category_name":"News"}]`. It gives `[{"id":"12","name":"UK | Sports"},{"id":"3","name":"News"}]`.
- `not-an-array.json`, with body `{}`. It gives `[]`.

`channels/`: the expected file is an array of `{"id","name","num","icon","epgId","categoryId"}`.
- `lenient.json` is the four-channel body in today's `channelsLenient`. It gives:
  - `{"id":12345,"name":"BBC One","num":1,"icon":"http://x/a.png","epgId":"bbc1.uk","categoryId":"12"}`
  - `{"id":67,"name":"Two","num":2,"icon":null,"epgId":null,"categoryId":"7"}`
  - `{"id":8,"name":"Null cat","num":0,"icon":null,"epgId":null,"categoryId":null}`
- `false.json`, with body `false`. It gives `[]`.

- [ ] **Step 1: Create the branch.** `git checkout -b chore/shared-fixtures main`. Bring the untracked spec and plan along, and commit them first: `docs: design and plan for a shared spec and fixtures`.

- [ ] **Step 2: Write the fixtures and both fixture tests.**
  - Kotlin: `@Test fun accountFixtures()`, `@Test fun categoryFixtures()` and `@Test fun channelFixtures()`. Each calls the app's parser (`parseAccountInfo(text, NOW)`, `parseCategories(text)`, `parseChannels(text)`) and compares field by field with the expected file, read with `org.json`. For accounts, an `XtreamException` message is compared with `"error"`.
  - Swift: the same three, as `@Test func accountFixtures()` and so on, using `parseAccountInfo(data, nowMs: NOW)`. Expected files are decoded into small `Decodable` structs (`ExpectedAccount` with optional fields plus `error`, `ExpectedCategory`, `ExpectedChannel`).
  - Each assertion message names the case file, so a failure says which fixture broke.

- [ ] **Step 3: Run both suites before the Gradle change.** Expected:
  - Android fails, because the loader finds no `xtream/account` resource.
  - Apple passes the three new tests, since it reads the source tree.

- [ ] **Step 4: Add the Gradle test-resources folder, then run both suites.** Expected: both pass, including the new fixture tests.

- [ ] **Step 5: Delete the six paired inline tests** from `ParsingTest.kt` and `ParsingTests.swift`, along with any helpers left unused (`loginFails`). Run both suites. Expected: they pass.

- [ ] **Step 6: Mutation check.**
  1. Change `fixtures/xtream/account/valid.expected.json`'s `maxConnections` to 5. Both suites fail, naming `valid`.
  2. Revert it, and temporarily rename `banned.expected.json`. Both suites fail on the missing expected file.
  3. Revert again. Both pass.

- [ ] **Step 7: Leak check.**
  - `find` in the built tvOS `BonairTV.app` for `*.expected.json` finds nothing.
  - `fixtures` appears only in the Gradle `test` source set.

- [ ] **Step 8: Commit.** Message: `test: shared provider-response fixtures for both apps`.

### Task 2: Text tables and guide (XMLTV) fixtures in both apps

**Files:**
- Create: `fixtures/text/normalize-server.json`, `fixtures/text/credential-urls.json`, `fixtures/text/xmltv-time.json`, `fixtures/text/escape-like.json`
- Create: `fixtures/xmltv/filtering.xml` and `fixtures/xmltv/filtering.expected.json`
- Modify: `FixtureTest.kt`, `FixtureTests.swift`
- Modify: delete `normalize`, `urlsEncodeCredentials`, `xmltvTime`, `xmltvFiltering` and `escapeLikeMakesWildcardsLiteral` from both apps' parsing tests. `ParsingTest.kt` ends up empty, so delete the file. In Swift, keep the Apple-only `xmltvEntitiesWithoutDoctype`, `gunzip`, `storeRoundTrip`, `hugeNumbersFallBack` and `sessionsHaveNoDiskCache`.

**Interfaces:**
- Consumes: Task 1's `cases()` for `xmltv/`.
- Table files are JSON arrays read directly.

**Table contents.** These are the rows today's tests check, plus Swift's `"garbage"` time:
- `normalize-server.json`: `[{"in":"  host.tv/ ","out":"https://host.tv"},{"in":"http://host.tv:8080/player_api.php?username=a","out":"http://host.tv:8080"},{"in":"https://host.tv/sub/","out":"https://host.tv/sub"},{"in":"https://host.tv","out":"https://host.tv"}]`
- `credential-urls.json`: `[{"server":"https://host.tv","username":"u ser","password":"p@ss/w+rd","channelId":42,"stream":"https://host.tv/live/u%20ser/p@ss%2Fw+rd/42.m3u8","xmltv":"https://host.tv/xmltv.php?username=u%20ser&password=p%40ss%2Fw%2Brd"}]`
  - Android: `Xtream(...).streamUrl(ch, "m3u8")` and `xmltvUrl()`.
  - Swift: `streamURL(ch).absoluteString` and `xmltvURL().absoluteString`.
- `xmltv-time.json`: `[{"in":"20241107183000 +0000","out":1731004200000},{"in":"20241107133000 -0500","out":1731004200000},{"in":"20241107183000+0100","out":1731000600000},{"in":"20241107183000","out":1731004200000},{"in":"garbage","out":null}]`
  - Android's `parseXmltvTime` throws on bad input, so the test reads `runCatching { … }.getOrNull()`.
- `escape-like.json`: `[{"in":"bruins","out":"bruins"},{"in":"50%_off","out":"50\\%\\_off"},{"in":"a\\b","out":"a\\\\b"}]`

**Guide fixture:**
- `filtering.xml` is the XML in today's `xmltvFiltering`, verbatim, DOCTYPE included.
- `filtering.expected.json`:

```json
{"epgIds":["bbc1.uk"],"from":1731002400000,"to":1731009600000,
 "programmes":[
  {"epgId":"bbc1.uk","start":1731000600000,"end":1731004200000,"title":"Overlaps from","description":""},
  {"epgId":"bbc1.uk","start":1731004200000,"end":1731006000000,"title":"News","description":"Tonight's & headlines"},
  {"epgId":"bbc1.uk","start":1731006000000,"end":1731009600000,"title":"","description":""}]}
```

- Each app parses the guide the way it does at runtime:
  - Android: `KXmlParser` over the file, then `parseXmltv(parser, epgIds, from, to)`.
  - Swift: `parseXmltv(prepareXmltv(data), epgIds:from:to:)`.

- [ ] **Step 1: Write the table and guide fixtures, and add to both apps:**
  - `@Test fun textTableFixtures()` (Kotlin) and `@Test func textTableFixtures()` (Swift), one loop per table.
  - `xmltvFixtures` in both apps, looping over `xmltv/` cases.
  - Each table must have at least one row.

- [ ] **Step 2: Run both suites.** Expected: they pass. If one app disagrees with a row, that's a real divergence. Use superpowers:systematic-debugging, fix the app so it matches the other, ledger which one changed, and note it for the PR.

- [ ] **Step 3: Delete the five paired inline tests**, and `ParsingTest.kt` if it's empty. Run both suites. Expected: they pass.

- [ ] **Step 4: Reuse check.** No helper in the deleted tests is still referenced: the build compiles and the tests pass.

- [ ] **Step 5: Mutation check.**
  - Change `escape-like.json`'s first `out` to `"bruinz"`: both suites fail. Revert.
  - Change one `start` in `filtering.expected.json`: both fail. Revert.

- [ ] **Step 6: Commit.** Message: `test: shared text-table and guide fixtures for both apps`.

### Task 3: One spec, the fixtures README and the PR template

**Files:**
- Create: `fixtures/README.md`
- Create: `.github/pull_request_template.md`
- Modify: `docs/spec.md`

**Interfaces:**
- Consumes: the fixture layout from Tasks 1–2.

- [ ] **Step 1: `fixtures/README.md`**, in about 20 lines:
  - what this folder is for (one sample, both apps must agree)
  - the three folders and what each kind's expected file holds
  - how to add a case: a pair, or a table row, with no test code
  - the fixed "now" for account cases (`1730980800000`)
  - synthetic data only
  - `rejected-empty.txt` must stay 0 bytes
  - the two test commands

- [ ] **Step 2: `.github/pull_request_template.md`**, exactly:

```markdown
## What and why

## Both apps
- [ ] Android TV (`app/`)
- [ ] Apple (`tvos/`: Apple TV, Mac)
- [ ] Not needed on one of them, because:

## Checks
- [ ] `docs/spec.md` updated if behaviour changed
- [ ] A shared fixture in `fixtures/` for any new provider or guide quirk
- [ ] Tests pass: `./gradlew :app:testDebugUnitTest` and the Apple unit tests
```

- [ ] **Step 3: Rework `docs/spec.md`** so it covers both codebases. Keep its behaviour sections (Screens and controls, Data, Networking and security) and their content.
  - Add a **Platforms** section near the top. It names the two codebases: Android (Fire TV, Bell box) and Apple (Apple TV, plus Mac once PR #8 merges).
  - Add a **Platform differences** table with these rows, each sourced from the README and the tvOS and Mac design docs:
    - playback formats (Android Auto/HLS/TS, Apple HLS only)
    - the ☰ button per remote, including hold OK/clickpad
    - keyboard controls on the Mac
    - storage (Keychain vs Android prefs)
    - install (APK sideload vs `install.sh` weekly vs `install-mac.sh`)
  - Rename "Code layout" to cover both apps, listing `app/src/main/java/...` and `tvos/BonairTV/` files side by side by role.
  - Add a one-line pointer to `fixtures/` under Data.
  - Leave "Multi-view performance plan" and the Fire TV device notes as they are.

- [ ] **Step 4: Verify.** The links and paths named in the three files exist (`ls` each). Both suites still pass, since nothing in code changed.

- [ ] **Step 5: Commit.** Message: `docs: one spec for both apps, fixtures README, PR checklist`.

Then hand over to superpowers:finishing-a-development-branch. The PR title is `test: one spec and shared fixtures for both apps`.
