# One spec and shared test data for both codebases: design

## Why
BonairTV now runs on Fire TV and a Bell box (Android, Kotlin) and on Apple TV and Mac (Apple, Swift), with iPhone next. The Apple platforms already share one codebase, so there are two codebases to keep in step. The user wants features to stay in sync as they're added, without rewriting either app.

## What
Three things make drift hard to miss while keeping both apps native:
1. **One spec for both apps.** `docs/spec.md` describes behaviour (screens, controls, data rules) for every platform, with a short table of what each platform does differently. A feature PR updates it.
2. **Shared test data.** A top-level `fixtures/` folder holds provider responses, guide files and the results they must parse to. Both apps' parsing tests read the same files, so adding one sample tests both apps.
3. **A PR checklist.** `.github/pull_request_template.md` asks: spec updated? Android done? Apple done? Shared fixtures added?

## Goals
- A provider or guide quirk is captured once, as a fixture, and both apps must handle it the same way.
- Every behaviour the two apps' parsing tests share today (accounts, categories, channels, server URL normalising, credential encoding in URLs, XMLTV times, filtering and entities, search escaping) moves to fixtures, so it can't diverge.
- The spec covers both codebases, so a feature has one written definition.

## Non-goals
- Shared code (Kotlin Multiplatform) or a cross-platform UI. The user considered both and chose this.
- Sharing UI tests. Screens and input differ by platform; both already test against the shared `tools/fake_xtream.py`.
- Adding Apple tests to CI. That can come later.

## Anti-goals
- Real provider data or credentials in fixtures. Every fixture is synthetic.
- Making either test suite harder to run. Both keep working with their usual command and no new tools.

## Approaches
1. **Shared tests and spec (chosen).** Both apps stay native, and shared fixtures plus one spec catch drift. It's cheap, and nothing changes for users.
2. **A shared Kotlin core (Kotlin Multiplatform).** It removes about 700 duplicated lines, but means rewriting the Apple data layer and making Xcode builds depend on Gradle. Of the changes so far, only show search would have benefited.
3. **One cross-platform UI.** It means rewriting both apps, and TV focus is the hardest part to redo.

## How (my calls)
- **Format.**
  - Each case is a pair of files: an input exactly as a provider sends it (`.json`, `.xml`, `.xml.gz`) and an `.expected.json` saying what it parses to, in plain fields (strings, numbers, booleans, millisecond times).
  - Cases that are just a string in and a string out (URL normalising, credential encoding, search escaping) go in one table file per function.
- **Layout.** `fixtures/xtream/`, `fixtures/xmltv/` and `fixtures/text/`, with a short `fixtures/README.md` on how to add a case.
- **Generic tests.**
  - Each app gets one test per fixture kind. It loops over every case in that folder and compares the result with `.expected.json`.
  - Adding a fixture needs no test code in either app.
  - A case with no expected file fails the test, so half-added cases can't slip in.
- **Reading the files.**
  - The Swift tests find `fixtures/` relative to their own source file (`#filePath`), which works on the Mac and in the Apple TV simulator.
  - The Android unit tests add `fixtures/` as a test resources folder in Gradle.
  - Neither app bundles fixtures into the shipped app.
- **Existing tests.** The paired inline tests in `ParsingTests.swift` and `ParsingTest.kt` move into fixtures. Tests of one platform's machinery (gzip, SQLite store, sessions) stay where they are.
- **Spec.** Rework `docs/spec.md` lightly: add a Platforms section (Android: Fire TV, Bell box; Apple: Apple TV, Mac), a table of platform differences (playback formats, remote and keyboard controls, storage, install), and both code layouts. The tvOS and Mac design docs stay as history.
- **Branch.** A new branch from `main`, as its own PR, apart from PR #8.

## Done means
- `fixtures/` holds the shared cases, and both apps' test suites read them and pass. That's Android `./gradlew test` and Apple unit tests on tvOS and macOS.
- Removing a fixture's expected file, or changing an expected value, fails both apps' tests.
- `docs/spec.md` covers both codebases, and the PR template exists.
