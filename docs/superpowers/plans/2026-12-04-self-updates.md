# Self-Updates Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Casement updates itself from `casement.homelab.digital` when nobody is connected, and one command on the owner's Mac builds, notarizes and publishes a release there.

**Architecture:**
- **App side.** `CasementAppCore` counts connected CLIs and decides when an update may install (`UpdateGate`). `CasementMac` adapts Sparkle 2's delegate to that gate.
- **Build side.** `scripts/build_app.py` embeds and signs Sparkle and can build universal. `scripts/release.py` runs the release on the owner's Mac.
- **Site side.** The site repo gets the `updates/` folder rules.
- **Order.** This is PR 2 of the design. Tasks 1–4 run alongside PR 1 (`2026-12-04-menu-items.md`). Task 5 touches the menu and `AppDelegate`, so it starts only after PR 1 has merged and this branch is rebased onto `main`.

**Tech Stack:** Swift 6, Sparkle 2.10.1 (SwiftPM, exact), Python 3 (`unittest`, standard library only), Node's test runner for the site.

**Spec:** `docs/superpowers/specs/2026-12-04-menu-and-updates-design.md`, Parts 2–4.

## Global Constraints

- Swift 6 language mode, strict concurrency, `.treatAllWarnings(as: .error)`, macOS 15 minimum. **Sparkle 2.10.1 is the only third-party dependency** (`exact:`), imported only by `CasementMac` and `CasementApp`.
- Swift Testing only; fakes in `Tests/CasementTestSupport`. Python tests use `unittest` with a fake runner, as `scripts/test_build_app.py` does; no real tool runs in a test.
- swift-format strict (100 columns). SwiftLint strict: files ≤ 400 lines, types ≤ 250 lines, function bodies ≤ 50 lines, cyclomatic complexity ≤ 10. No force unwrap, `try!` or IUO. Every public declaration has a `///` comment.
- Coverage ≥ 95% lines for each gated module (CasementCore, CasementCLI, CasementPOSIX, CasementCodeSign, CasementAppCore).
- Focused run: `env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" LANG=en_US.UTF-8 swift test --filter <Suite>`. Python: `python3 -I -m unittest scripts/test_<name>.py`. Full run: `scripts/test.sh`. Never run SwiftPM with the full shell environment; never print the environment; never `--no-verify`; never disable commit signing.
- **Tools run with a scrubbed environment** (`build_app.clean_env`). Git commands that sign or push may also receive `SSH_AUTH_SOCK`, and nothing else.
- **Secrets only from the keychain, never printed:** notary profile `casement-notary`; Sparkle key account `org.vinnyt.casement`.
- **Identity:** team `6M4Q9X8ZTT`, app `org.vinnyt.casement`, CLI `org.vinnyt.casement.cli`. No entitlements, no provisioning profile.
- Agents never install, launch or quit Casement.app, never run a real notarization or release, and never push the site.
- Visibility: new declarations are `internal` unless another module uses them. No existing `private` member is widened without asking.
- Named constants; enums instead of boolean parameters (Python: `enum.Enum`); early returns; braces always. Conventional Commits ≤ 50 characters, signed.
- **Fixed values:**
  - The feed address is `https://casement.homelab.digital/updates/appcast.xml`. Downloads live under `https://casement.homelab.digital/updates/`, and each zip is named `Casement-<X.Y.Z>.zip`.
  - `SUPublicEDKey` = `lrUyB7L5xIw3PgqMQnQ6WX44bz2SMQm5OvlaaVPKPA8=`, in every build.
  - `SUFeedURL`, `SUEnableAutomaticChecks` = true and `SUAutomaticallyUpdate` = true appear **only in builds made by the release script**. Dev builds never update themselves.
  - Minimum macOS in the feed: `15.0`. Menu title: `Check for Updates…`.

## Review Focus

1. **An update is ready while a CLI is connected.** Nothing relaunches until the last CLI leaves, then it installs once. The server stops before the relaunch, so a CLI connecting in that gap is ended cleanly, not cut mid-frame (Task 1, tests 3–6; Task 5, step 3).
2. **The signed bundle doesn't satisfy the app and CLI requirements.** The release stops before zipping or notarizing (Task 3, test 4).
3. **Notarization isn't Accepted, or Gatekeeper doesn't report "Notarized Developer ID".** Nothing is stapled, signed for Sparkle or published (Task 3, tests 5 and 6).
4. **A tool sees the shell's environment.** Every command gets `clean_env`; only git commands also get `SSH_AUTH_SOCK` (Task 3, test 9).
5. **A dev build checks the feed.** Its Info.plist has no `SUFeedURL`, the updater doesn't start, and "Check for Updates…" is disabled (Task 2, test 1; Task 5, test 1).

---

### Task 1: Count connected CLIs and gate installs

**Files:**
- Create: `Sources/CasementAppCore/SessionActivity.swift` and `Sources/CasementAppCore/UpdateGate.swift`.
- Modify: `Sources/CasementAppCore/AppServer.swift`: count each accepted connection from accept until its session's `run()` returns.
- Test: `Tests/CasementAppCoreTests/AppServerTests.swift`, new `Tests/CasementAppCoreTests/UpdateGateTests.swift`.

**Interfaces:**
- Produces:
  - `public final class SessionActivity: Sendable`, built with `init(onChange: @escaping @Sendable (Int) -> Void)`. It has `count() -> Int`; `enter()` and `leave()` stay internal.
  - `AppServer.init(dependencies:serverPolicy:activity:)`, where `activity` defaults to an activity that reports nowhere, so existing callers compile unchanged.
  - `public enum InstallTiming: Equatable, Sendable { case now, waiting }`.
  - `public final class UpdateGate: Sendable`, built with `init()`. It has:
    - `sessionsChanged(to count: Int)`;
    - `install(_ action: @escaping @Sendable () -> Void) -> InstallTiming`;
    - `isIdle() -> Bool`.

- [ ] **Step 1: Write the failing tests:**
  1. "a connected CLI counts until its session ends": two peers connect and one ends. `onChange` reports 1, 2, 1, and then 0 once the server stops.
  2. "a peer refused by the checks counts only while it is checked": the count returns to 0.
  3. "an install asked for while idle runs at once" (`.now`, ran once).
  4. "an install asked for while a CLI is connected waits and runs once the count reaches zero" (`.waiting`). Counts 2 → 1 don't run it; 0 runs it exactly once; a later 1 → 0 doesn't run it again.
  5. "a newer install replaces a waiting one": only the second action runs.
  6. "isIdle follows the count".
- [ ] **Step 2: Run them and see them fail.**
- [ ] **Step 3: Implement.** State goes behind a `Mutex`. Actions run outside the lock.
- [ ] **Step 4: Run `scripts/test.sh`.**
- [ ] **Step 5: Commit:** `feat: gate updates on connected CLIs`.

### Task 2: Sparkle in the package and the bundle

**Files:**
- Modify: `Package.swift`:
  - `.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")`;
  - `CasementMac` depends on `.product(name: "Sparkle", package: "Sparkle")`;
  - `CasementApp` gains `linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]`.

  Commit `Package.resolved`.
- Create: `scripts/sparkle_bundle.py`: embed and sign Sparkle (keeps `build_app.py` under 400 lines).
- Modify: `scripts/build_app.py`:
  - `info_plist(version, feed)`;
  - universal builds;
  - timestamped signing;
  - Sparkle's framework copied into `Contents/Frameworks` and signed inside out before the helper and the app.
- Test: `scripts/test_build_app.py`, new `scripts/test_sparkle_bundle.py`. If `scripts/test_package_plugins.py` or another check rejects the dependency, change it on purpose, with a comment citing the design.

**Interfaces:**
- Produces (Python):
  - `class Feed(enum.Enum)`, with `NONE` and `RELEASE`;
  - `class Arch(enum.Enum)`, with `HOST` and `UNIVERSAL`;
  - `class Timestamp(enum.Enum)`, with `NONE` and `SECURE`;
  - `build(run, root, configuration, arch=Arch.HOST)`, which returns the bin directory: `swift build -c <cfg> --arch arm64 --arch x86_64` for `UNIVERSAL`, with the same flags on `--show-bin-path`;
  - `assemble(bin_dir, out_dir, version, feed=Feed.NONE)`;
  - `sign(run, app, identity, timestamp=Timestamp.NONE)`;
  - constants `FEED_URL` and `SPARKLE_PUBLIC_KEY`.
- Release (Task 3) calls these with `Arch.UNIVERSAL`, `Feed.RELEASE` and `Timestamp.SECURE`.

- [ ] **Step 1: Write the failing tests:**
  1. "info plist": `Feed.NONE` has `SUPublicEDKey` and no `SUFeedURL`, `SUEnableAutomaticChecks` or `SUAutomaticallyUpdate`. `Feed.RELEASE` has all four with the Global Constraints' values.
  2. "assemble copies Sparkle.framework with its symlinks": a fake framework with `Versions/Current → B` arrives intact under `Contents/Frameworks`.
  3. "universal build commands" (exact argument lists).
  4. "sign order": Sparkle's nested code inside out, then `Sparkle.framework`, then the helper (`--identifier org.vinnyt.casement.cli`), then the app, then the existing verifications plus `codesign --verify --deep --strict`. `Timestamp.SECURE` uses `--timestamp`; `Timestamp.NONE` keeps `--timestamp=none`.
- [ ] **Step 2: Run them and see them fail.**
- [ ] **Step 3: Implement.** Sign Sparkle's parts following Sparkle 2.10.1's own documentation for a non-sandboxed app outside Xcode, which says which nested items need signing and whether its XPC services can be left out. Write down in the report which pages were followed. The framework comes from SwiftPM's bin directory.
- [ ] **Step 4: Run `scripts/test.sh` and `python3 -I scripts/build_app.py --configuration release`.** Then check:
  - `otool -l build/Casement.app/Contents/MacOS/Casement` shows the `@executable_path/../Frameworks` rpath;
  - `codesign --verify --deep --strict build/Casement.app` passes.

  Don't install or open the app.
- [ ] **Step 5: Commit:** `build: embed and sign Sparkle`.

### Task 3: The release script

**Files:**
- Create: `scripts/release.py` and `scripts/test_release.py`, reusing `build_app`'s functions.
- Modify: `docs/RELEASING.md`: the release procedure:
  1. a PR sets `CasementVersion.release` to `X.Y.Z` and is squash-merged;
  2. tag the merge commit `vX.Y.Z` (signed) and push the tag;
  3. `python3 -I scripts/release.py`;
  4. a PR sets `X.Y.(Z+1)-dev`.

  Also: `--dry-run`, and what to do when notarization fails.
- Modify: `scripts/test.sh` only if it lists the Python test files explicitly.

**Interfaces:**
- Consumes: Task 2's `build`, `assemble`, `sign`, `Arch`, `Feed`, `Timestamp`, `clean_env`, `find_identity`, `read_release`, `make_icon`.
- Produces (Python):
  - `appcast_xml(version, published, length, signature) -> str`;
  - `parse_signature(sign_update_output) -> (signature, length)`;
  - `main(argv, run=subprocess.run, environ=os.environ) -> int`;
  - constants `NOTARY_PROFILE = "casement-notary"`, `SPARKLE_ACCOUNT = "org.vinnyt.casement"` and `DOWNLOAD_BASE = "https://casement.homelab.digital/updates/"`;
  - options `--site PATH` (default: the `casement-site` folder beside the repo's parent checkout) and `--dry-run`.

- [ ] **Step 1: Write the failing tests** (fake runner records commands and their environments):
  1. "refuses a dirty tree" (`git status --porcelain` non-empty) and "refuses a -dev release".
  2. "refuses when HEAD isn't tagged vX.Y.Z or the tag doesn't match CasementVersion.release". `--dry-run` skips the tag check only.
  3. "a full run's commands, in order":
     - universal release build;
     - assemble with `Feed.RELEASE`;
     - icon;
     - sign with `Timestamp.SECURE` (with verification);
     - `ditto -c -k --keepParent`;
     - `xcrun notarytool submit <zip> --keychain-profile casement-notary --wait`;
     - `xcrun stapler staple`, then `xcrun stapler validate`;
     - `ditto` again;
     - `spctl -a -vv -t exec`;
     - the Sparkle artifact's `sign_update --account org.vinnyt.casement <zip>`;
     - copy the zip and the feed into `<site>/public/updates/`;
     - `git -C <site> add`, `commit -m "chore: publish Casement X.Y.Z"`, `push`;
     - print the version and the zip's SHA-256.
  4. "a failed requirement check stops before ditto".
  5. "notarization whose output isn't `status: Accepted` stops before stapling".
  6. "spctl without `source=Notarized Developer ID` stops before sign_update".
  7. "the feed": `appcast_xml` gives exactly the document below. Values are XML-escaped, and `published` is formatted per RFC 2822.
  8. "parse_signature reads `sparkle:edSignature="…" length="…"` and fails on anything else".
  9. "environments": every command gets `clean_env`, and the three git commands get `clean_env` plus `SSH_AUTH_SOCK`.
  10. "a dry run builds, signs, zips and writes the feed into a temporary folder, then stops": no notarytool, stapler, spctl or site command.
  11. "refuses a site checkout that isn't clean".

  ```xml
  <?xml version="1.0" encoding="utf-8"?>
  <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
    <channel>
      <title>Casement</title>
      <link>https://casement.homelab.digital/</link>
      <item>
        <title>Casement X.Y.Z</title>
        <pubDate>RFC 2822 date</pubDate>
        <sparkle:version>X.Y.Z</sparkle:version>
        <sparkle:shortVersionString>X.Y.Z</sparkle:shortVersionString>
        <sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>
        <enclosure url="https://casement.homelab.digital/updates/Casement-X.Y.Z.zip" length="N" type="application/octet-stream" sparkle:edSignature="SIG"/>
      </item>
    </channel>
  </rss>
  ```
- [ ] **Step 2: Run them and see them fail.**
- [ ] **Step 3: Implement.** `sign_update` comes from SwiftPM's Sparkle artifact (`.build/artifacts/sparkle/Sparkle/bin/`). If that folder isn't there after `swift package resolve`, stop and report `NEEDS_CONTEXT` rather than downloading tools.
- [ ] **Step 4: Run `scripts/test.sh` and `python3 -I scripts/release.py --dry-run`** on a clean tree. The dry run doesn't notarize or publish.
- [ ] **Step 5: Commit:** `build: add the release script`.

### Task 4: The site's update folder (repo `casement-site`)

**Files** (in `casement-site` beside the main checkout, branch `feat/updates-folder`):
- Modify: `public/robots.txt`: `Disallow: /updates/`.
- Modify: `scripts/check.mjs`: add `http://www.andymatuschak.org/xml-namespaces/sparkle` to `XML_NAMESPACES`, since the feed is XML and the check scans `.xml` files.
- Modify: `src/index.js` only if the test below fails as it stands.
- Test: `test/check.test.js`, `test/worker.test.js`.

- [ ] **Step 1: Write the failing tests:**
  1. "a feed with the Sparkle namespace passes the check": a fixture site containing an `appcast.xml` shaped like Task 3's.
  2. "the worker serves updates/appcast.xml with the security headers and a Cache-Control that lets a new release show within five minutes": either `max-age` ≤ 300 or `no-cache` / `must-revalidate`.
  3. "robots.txt disallows /updates/".
- [ ] **Step 2: Run `npm test` and see them fail.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run `npm run check`.**
- [ ] **Step 5: Commit:** `feat: prepare the updates folder`. Don't push: the controller pushes after review.

### Task 5: Sparkle in the app, and "Check for Updates…"

Starts after PR 1 (menu items) has merged and this branch is rebased onto `main`.

**Files:**
- Create: `Sources/CasementMac/SparkleUpdates.swift`.
- Modify:
  - `Sources/CasementAppCore/MenuActions.swift`: `MenuAction.checkForUpdates`, last in `lower`;
  - `Sources/CasementMac/StatusMenu.swift` (or `+Actions`);
  - `Sources/CasementApp/AppDelegate.swift` (or `+Menu`).
- Modify:
  - `README.md`: updates arrive by themselves when nobody is connected;
  - main design `docs/superpowers/specs/2026-11-30-casement-design.md`: the feed address in "Distribution and updates" and the Homebrew `livecheck` line now point to `casement.homelab.digital/updates/appcast.xml`.
- Test: `Tests/CasementAppCoreTests/MenuActionsTests.swift`.

**Interfaces:**
- Consumes:
  - `UpdateGate` and `SessionActivity` (Task 1);
  - `MenuActions.lower(loginItem:)` (PR 1).
- Produces:
  - `MenuActions.lower(loginItem:updates:)`, with `public enum UpdatesAvailability: Equatable, Sendable { case available, unavailable }`;
  - `@MainActor final class SparkleUpdates`, built with `init(gate: UpdateGate, beforeRelaunch: @escaping @MainActor () async -> Void)`. It has `isAvailable`, `start()` and `checkForUpdates()`.

- [ ] **Step 1: Write the failing test:** "Check for Updates… is last in the lower items, enabled only when updates are available".
- [ ] **Step 2: Run it and see it fail.**
- [ ] **Step 3: Implement:**
  - **Availability.** `SparkleUpdates` is available only when the bundle's Info.plist has `SUFeedURL`. Otherwise it never creates or starts an updater.
  - **Updater.** It owns an `SPUStandardUpdaterController(startingUpdater: false, …)` and acts as its updater delegate:
    - `updater(_:willInstallUpdateOnQuit:immediateInstallationBlock:)` hands the gate an action that awaits `beforeRelaunch()` and then calls the block on the main actor, and returns true;
    - `updater(_:shouldPostponeRelaunchForUpdate:untilInvokingBlock:)` returns false when the gate is idle; otherwise it gives the gate an action that awaits `beforeRelaunch()` and then invokes the block, and returns true.
  - **Wiring in `AppDelegate`:**
    - `SessionActivity(onChange:)` feeds `gate.sessionsChanged(to:)`;
    - `AppServer` gets the activity;
    - `beforeRelaunch` is `server.stop()`;
    - `start()` runs after a claimed socket;
    - the menu routes `checkForUpdates`.
- [ ] **Step 4: Run `scripts/test.sh`, then `python3 -I scripts/build_app.py`** (dev build: no feed, the item is disabled). Don't install or open it.
- [ ] **Step 5: Commit:** `feat: update from casement.homelab.digital`.
