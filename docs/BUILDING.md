# Building FocusIsland

[README](../README.md) · [简体中文 README](../README.zh-CN.md)

## Requirements

| | |
|---|---|
| macOS | 14.0 (Sonoma) or later — to build and to run |
| Toolchain | Swift 5.10 or later: Xcode 15.3+ or the matching Command Line Tools (`xcode-select --install`) |
| Dependencies | None. Only Apple system frameworks; no SwiftPM packages are fetched |

Check your toolchain with `swift --version`. `Package.swift` declares Swift 5.10 as the minimum;
the steps below were last verified from a fresh copy (no `.build/`) with Swift 6.3.3 on Apple
silicon. If an older toolchain inside the supported range fails, please open an issue.

No network access is needed: there are no packages to resolve. On Apple silicon a first build from
scratch takes about a minute (test runner ~30s, release build ~50s); later builds are incremental.

## Get the source

```bash
git clone <repo-url> && cd FocusIsland
```

If you downloaded a ZIP instead, `cd` into the extracted folder (for example `FocusIsland-main`);
the folder name does not matter. Run every command below from that folder.

## Run the tests (optional)

```bash
swift run FocusIslandTestRunner
```

The test suite is a plain executable (no XCTest), so it also works with Command Line Tools only.
It prints `FocusIslandTestRunner: N passed, 0 failed` and exits non-zero on any failure.

Notes:
- One test does a round trip through the **login keychain** via `/usr/bin/security`: it writes a
  throwaway item, reads it back and deletes it. On a machine without an unlocked login keychain
  (e.g. a headless CI runner) that test may fail.
- The tests never touch your real settings; anything that persists uses temporary directories
  under `$TMPDIR` (`FocusIslandTest-<UUID>`), which the tests remove again.

## Build the app bundle

Quit any running copy of FocusIsland first — `build_app.sh` deletes and recreates `build/FocusIsland.app`, and running two copies at once draws two islands.

```bash
bash scripts/build_app.sh
```

This:
1. Reads the version from the `VERSION` file and checks it matches `AppVersion.fallback`.
2. Prints whether the optional build flag `FOCUSISLAND_GROKBOT` is on or off (see below).
3. Runs `swift build -c release` and checks that the binary matches the flag (with the flag off it
   must not contain the Grok Bot code; with it on it must).
4. Assembles `build/FocusIsland.app` with a generated `Info.plist` (`LSUIElement` — menu bar app,
   no Dock icon), validates it with `plutil` and checks that `CFBundleShortVersionString` matches
   `VERSION`.
5. Signs it **ad-hoc** (`codesign --sign -`) and verifies the signature.

A successful run ends with `valid on disk`, `satisfies its Designated Requirement` and
`Done: <path>/build/FocusIsland.app`. Any `error:` line means the bundle was not finished.

Run it with `open build/FocusIsland.app`, or move it to `/Applications` (recommended if you plan to
turn on **Launch at Login**, which macOS may reject for an app inside `build/`).

Because `LSUIElement` is enabled, FocusIsland does not appear in the Dock or `⌘Tab`. After the
welcome guide closes, look for the pill at the top center of the built-in display and the
FocusIsland icon in the top-right menu bar (or press `⌃⌥L` to toggle the island).

For a quick debug run without a bundle: `swift run FocusIsland` (some things that depend on a
bundle, such as launch at login and notifications, will not work that way).

## Optional build flag: Grok Bot (`FOCUSISLAND_GROKBOT`)

The Grok Bot usage platform (browser PKCE sign-in against cursor.com, usage read from
`api2.cursor.sh`, tokens in the login keychain) sits behind an optional build flag. It is **off by
default**: a default build has five platforms (Claude, Antigravity, Gemini, ChatGPT, Muse) and
contains no Grok Bot code at all — no UI, settings row, sign-in, keychain access or network requests.

Turn it on by setting `FOCUSISLAND_GROKBOT=1` for the build; Grok Bot then appears as a sixth platform:

```bash
FOCUSISLAND_GROKBOT=1 swift run FocusIslandTestRunner
FOCUSISLAND_GROKBOT=1 bash scripts/build_app.sh      # same as: bash scripts/build_app.sh --grokbot
```

Unset, empty or `0` (also `false` / `no` / `off`) means off; any other value means on.

An empty (or whitespace-only) variable counts as unset. `Package.swift` and `scripts/build_app.sh`
apply the same rules, and the script's own `--grokbot` / `--no-grokbot` arguments win over the
variable (the script exports the result before it builds). `LUMEN_GROKBOT`, the flag's name from
before the app was renamed, is still read as a last fallback, and the script prints a note when
it is the one in use.

How it works: `Package.swift` reads the flag from the environment and, when it is on, adds
the Swift compilation condition `FOCUSISLAND_GROKBOT` (`.define("FOCUSISLAND_GROKBOT")`) to all five targets
(`FocusIslandCore`, `FocusIsland`, `FocusIslandTestSuite`, `FocusIslandTestRunner`,
`FocusIslandXCTests`), so the library, the app and the tests always agree. The Grok Bot code is wrapped in `#if FOCUSISLAND_GROKBOT`, including the
`AIPlatform.grokBot` case itself, so every list of platforms (`AIPlatform.allCases`, the saved
platform order, the refresh loop, the island headline) simply has no Grok Bot entry when it is off.
SwiftPM re-evaluates the manifest when the variable changes and rebuilds what is affected;
`build_app.sh` additionally checks the built binary and stops with an error if it does not match
the flag (if that ever happens, run `swift package clean` and build again). Passing
`-Xswiftc -DFOCUSISLAND_GROKBOT` to `swift build` / `swift run` has the same effect.

Saved settings are shared by both kinds of build. A build without the flag reads a saved platform
order that contains `grokBot` without error (that entry is skipped, the others keep their order);
when that build next saves its settings the order is written without `grokBot`, so a build with the
flag shows Grok Bot at the end again until it is dragged back. The Grok Bot keychain item is left
untouched by a build without the flag.

## Signing and Gatekeeper

The bundle is ad-hoc signed: there is no Apple Developer ID and no notarization.

- An app **you built yourself** on your Mac is not quarantined and normally opens directly.
- An app **downloaded** as a prebuilt archive (if one is ever published) will be blocked by
  Gatekeeper ("cannot verify the developer" / "is damaged"). To open it, either:
  1. Right-click the app → **Open**, or go to **System Settings › Privacy & Security** and click
     **Open Anyway**; or
  2. Remove the quarantine attribute: `xattr -dr com.apple.quarantine /path/to/FocusIsland.app`.
  Only do this for a build you trust. Building from source avoids the issue entirely.

Why some things look unusual for an ad-hoc signed app:
- Keychain access goes through `/usr/bin/security` instead of the Security framework, so macOS
  does not ask for the login password again after every rebuild (an ad-hoc signature changes
  with every build).
- The Now Playing state is read by a small `/usr/bin/osascript` helper process, because macOS
  only answers MediaRemote queries from Apple-signed processes.

## Changing the version

The `VERSION` file at the repo root is the single source of truth (`X.Y.Z`, digits only).
When you bump it, also update `AppVersion.fallback` in
`Sources/FocusIslandCore/Models/AppVersion.swift` to the same value — both the test runner and
`build_app.sh` fail if they differ. `build_app.sh` writes the version into
`CFBundleShortVersionString`.

## Developer switches

These are off unless you pass them explicitly.

| Switch | Effect |
|---|---|
| `FOCUSISLAND_GROKBOT=1` (env var, **build time**) | Compiles in the optional Grok Bot platform; see [Optional build flag](#optional-build-flag-grok-bot-focusisland_grokbot). |
| `FOCUSISLAND_DATA_DIR=/some/dir` (env var) | Store all data files in that directory instead of `~/Library/Application Support/FocusIsland/`. Useful for trying a build without touching your real settings. |
| `--preview-completion` | Shows a sample phase-completion card shortly after launch. |
| `--compact-island` / `--expand-island` | Opens the compact card / full dashboard shortly after launch. |
| `--touch-probe` | Diagnostic: logs how pointer/touch events reach the app to `~/Library/Logs/FocusIsland-touch.log`. |

Pass launch arguments to the binary inside the bundle, e.g.:

```bash
FOCUSISLAND_DATA_DIR=/tmp/fi-test build/FocusIsland.app/Contents/MacOS/FocusIsland --expand-island
```

Quit any running copy first; two copies would both draw an island.

## Project layout

```
Package.swift                 # reads the optional FOCUSISLAND_GROKBOT build flag
VERSION                       # app version, single source of truth
scripts/build_app.sh          # release build + .app bundle + ad-hoc signing
Sources/FocusIslandCore/       # models, geometry, timer, persistence, usage providers (testable)
Sources/FocusIsland/           # AppKit/SwiftUI app: windows, views, hotkeys
Tests/FocusIslandTestSuite/    # the checks: one *Tests.swift per topic, run by the two targets below
Tests/FocusIslandTestRunner/   # `swift run FocusIslandTestRunner` (plain executable, no XCTest)
Tests/FocusIslandXCTests/      # `swift test` wrapper around the same suite
```

Keep logic that can be tested in `FocusIslandCore`; the test runner only links that module.
