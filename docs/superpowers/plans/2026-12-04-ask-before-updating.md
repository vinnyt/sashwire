# Ask Before Updating Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Updates show Sparkle's standard "new version" window, in front, instead of installing silently. "Remind Me Later" keeps it away for 24 hours, unless a newer version ships, and the menu offers the waiting update meanwhile.

**Architecture:** The rule and the menu's new item live in `CasementAppCore`, tested with fakes. That is `UpdateReminder`, a pure decision, plus `UpdatePrompts`, which holds what was put off and what is waiting. `SparkleUpdates`, in `CasementMac`, forwards Sparkle's delegate calls to `UpdatePrompts` and holds back a background check by throwing. Info.plist turns automatic install off. The existing `UpdateInstaller` and `UpdateGate` are unchanged: an install still waits until no CLI is connected.

**Tech Stack:** Swift 6, AppKit, Sparkle 2.10.1 (`SPUUpdaterDelegate`, `SPUStandardUserDriverDelegate`), Swift Testing, Python (`sparkle_bundle.py`, `release.py` tests).

**Spec:** `docs/superpowers/specs/2026-12-04-ask-before-updating-design.md`.

## Global Constraints

- **Swift and lint:**
  - Swift 6 language mode, strict concurrency, `.treatAllWarnings(as: .error)`, macOS 15 minimum.
  - swift-format strict (100 columns).
  - SwiftLint strict: files ≤ 400 lines, types ≤ 250, bodies ≤ 50, cyclomatic complexity ≤ 10, at most 5 parameters.
  - No force unwrap, `try!` or IUO.
  - Every public declaration has a `///` comment.
- **Tests and coverage:** Swift Testing only, with fakes in `Tests/CasementTestSupport`. Coverage ≥ 95% lines per gated module (CasementAppCore included).
- **Layering:** macOS and Sparkle APIs only in `CasementMac` and `CasementApp`; decisions in `CasementAppCore`.
- **Visibility:**
  - New declarations are `internal` unless another module uses them.
  - The owner approved one widening: `ReleaseNumber` moves from `private` in `AboutContent.swift` to `internal` in its own file, `ReleaseNumber.swift`, unchanged otherwise.
  - Nothing else that is `private` widens.
- **Style:** named constants for fixed text; enums instead of boolean parameters; early returns; braces always.
- **Commits:** Conventional Commits ≤ 50 characters, signed.
- **Fixed values:**
  - quiet period after Remind Me Later: **24 hours** (`86_400` seconds);
  - menu item text **`Install Update X.Y.Z…`**, for example `Install Update 0.2.1…`, with a real ellipsis `…`;
  - defaults keys **`updatePutOffVersion`** (String) and **`updatePutOffDate`** (Date);
  - Info.plist for release builds: `SUEnableAutomaticChecks` = true, **`SUAutomaticallyUpdate` = false**.
- **Commands:**
  - focused run: `env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" LANG=en_US.UTF-8 swift test --filter <Suite>`;
  - Python: `python3 -I -m unittest discover -s scripts -p 'test_<name>.py'`;
  - full run: `scripts/test.sh`.
- **Never** print the environment, `--no-verify`, or disable signing. Agents never install, open or quit Casement.app.

## Review Focus

1. **The clock moved.** A put-off record dated in the future (the clock was set back) doesn't hold updates back; the window shows (Task 1, `UpdateReminderTests` "a record dated in the future doesn't hold").
2. **Odd version text.** A put-off or found version that isn't three numbers (`abc`, `0.2.1-dev`) never crashes. The same text stays quiet within the period; different text shows (Task 1, "unreadable versions").
3. **Relaunch within the quiet period.** After Remind Me Later and a login or relaunch inside 24 hours, a background check stays quiet: the record is persisted (Task 1, `UpdatePromptsTests` "a put-off update stays quiet after a relaunch").
4. **"Check for Updates…" during the quiet period** shows the window at once (Task 1, "a check from the menu always shows"; Task 2 maps Sparkle's `.updates` check to `.fromMenu`).
5. **The menu item disappears** after Install or Skip, and after a check finds nothing (Task 1, `UpdatePromptsTests` and `MenuActionsTests`).

---

### Task 1: The reminder rule, the waiting update in the menu, and Info.plist

**Files:**
- Create in `Sources/CasementAppCore/`:
  - `ReleaseNumber.swift`, moved from `AboutContent.swift` and made internal;
  - `UpdateReminder.swift`, holding `PutOffUpdate`, `UpdateCheckKind`, `UpdateChoice`, `UpdateReminder` and the `UpdateReminderMemory` protocol;
  - `UpdatePrompts.swift`.
- Modify:
  - `Sources/CasementAppCore/AboutContent.swift`, to remove `ReleaseNumber`;
  - `Sources/CasementAppCore/MenuActions.swift`, adding `MenuAction.installUpdate` and a `waitingUpdate` parameter.
- Modify `scripts/sparkle_bundle.py`: `SUAutomaticallyUpdate` False, and the comment saying it asks first.
- Modify `scripts/release.py`: `FEED_KEYS["SUAutomaticallyUpdate"]` False.
- Tests:
  - new `Tests/CasementAppCoreTests/UpdateReminderTests.swift` and `UpdatePromptsTests.swift`;
  - `Tests/CasementAppCoreTests/MenuActionsTests.swift`;
  - new `Tests/CasementTestSupport/FakeUpdateReminderMemory.swift`;
  - `scripts/test_build_app.py` and `scripts/test_release.py`.

**Interfaces:**
- Produces, all `public` because `CasementMac` uses them, each with `///`:
  - `struct PutOffUpdate: Equatable, Sendable { let version: String; let date: Date }`, with `init(version:date:)`;
  - `enum UpdateCheckKind: Equatable, Sendable { case fromMenu, background }`;
  - `enum UpdateChoice: Equatable, Sendable { case install, later, skip }`;
  - `protocol UpdateReminderMemory: Sendable { func putOff() -> PutOffUpdate?; func remember(_ putOff: PutOffUpdate?) }`, where nil clears;
  - `enum UpdateReminder`:
    - `static let quietPeriod: TimeInterval = 86_400`;
    - `static func shows(found: String, check: UpdateCheckKind, putOff: PutOffUpdate?, now: Date) -> Bool`;
  - `@MainActor final class UpdatePrompts`:
    - `init(memory: any UpdateReminderMemory, now: @escaping @Sendable () -> Date)`;
    - `var waitingVersion: String? { get }`;
    - `func found(_ version: String)`;
    - `func noneFound()`;
    - `func shouldShow(_ version: String, check: UpdateCheckKind) -> Bool`;
    - `func chose(_ choice: UpdateChoice, version: String)`;
  - `MenuAction.installUpdate`, with `///` "Shows Sparkle's window for the update waiting";
  - `MenuActions.lower(loginItem: LoginItemStatus, updates: UpdatesAvailability, waitingUpdate: String?) -> [MenuActionItem]`.

- [ ] **Step 1: Write the failing tests.**

  `UpdateReminderTests`. Use a fixed `now = Date(timeIntervalSince1970: 1_000_000)` and `hour = 3_600.0`.
  1. "a check from the menu always shows":
     `#expect(UpdateReminder.shows(found: "0.2.1", check: .fromMenu, putOff: PutOffUpdate(version: "0.2.1", date: now), now: now))`.
  2. "a background check shows when nothing was put off": `putOff: nil` → `true`.
  3. "the version put off stays quiet for 24 hours". Put off `"0.2.1"`:
     - at `now - 23 * hour` → `false`;
     - at `now - 24 * hour` → `true`;
     - at `now - 25 * hour` → `true`.
  4. "a newer version than the one put off shows at once". With `0.2.1` put off at `now - hour`:
     - found `"0.2.2"` → `true`;
     - put off `"0.9.0"`, found `"0.10.0"` → `true` (numeric, not text).
  5. "the same version stays quiet". Found `"0.2.1"`, put off `"0.2.1"` at `now - hour` → `false`.
  6. "a record dated in the future doesn't hold". Put off at `now + 2 * hour` → `true`.
  7. "unreadable versions". At `now - hour`:
     - put off `"abc"`, found `"abc"` → `false`;
     - put off `"abc"`, found `"0.2.1"` → `true`;
     - put off `"0.2.1"`, found `"0.2.1-dev"` → `true`.

  `UpdatePromptsTests`, with `FakeUpdateReminderMemory` (an in-memory `PutOffUpdate?` behind a `Mutex`) and a fixed clock:
  1. "a found update waits in the menu until none is found":
     - `found("0.2.1")` → `waitingVersion == "0.2.1"`;
     - `noneFound()` → `nil`.
  2. "Later remembers the version and the time". `chose(.later, version: "0.2.1")`:
     - `memory.putOff() == PutOffUpdate(version: "0.2.1", date: now)`;
     - `shouldShow("0.2.1", check: .background) == false`;
     - `shouldShow("0.2.1", check: .fromMenu) == true`.
  3. "Install and Skip forget what was put off". After `.later`, then `chose(.install, …)` (and in a second case `.skip`):
     - `memory.putOff() == nil`;
     - `waitingVersion == nil`.
  4. "a put-off update stays quiet after a relaunch": a new `UpdatePrompts` on the same memory → `shouldShow("0.2.1", check: .background) == false`.

  `MenuActionsTests`, added:
  1. "a waiting update is offered above Check for Updates":
     - `lower(loginItem: .enabled, updates: .available, waitingUpdate: "0.2.1")` gives titles `["Open at Login", "Install Command-Line Tool…", "Install Update 0.2.1…", "Check for Updates…"]`;
     - the new item's action is `.installUpdate` and it's enabled.
  2. With `updates: .unavailable` it is disabled.
  3. Existing calls pass `waitingUpdate: nil`, and their lists stay as they are.

  Python:
  - `test_build_app.py`'s release expectation: `"SUAutomaticallyUpdate": False`.
  - `test_release.py`:
    - `assertIs(info["SUAutomaticallyUpdate"], False)`;
    - the refused-bundle case `"updates off": {"SUAutomaticallyUpdate": False}` becomes `"silent installs": {"SUAutomaticallyUpdate": True}`, so a release that would install silently is refused.
- [ ] **Step 2: Run them and see them fail** (missing types, wrong plist value).
- [ ] **Step 3: Implement.**
  - Move `ReleaseNumber` unchanged.
  - `UpdateReminder.shows`:
    - `.fromMenu` or no record → true;
    - a record dated after `now` → true;
    - `found` newer than the put-off version (both readable as `ReleaseNumber`) → true;
    - the same text within `quietPeriod` → false;
    - otherwise: different text → true, and at or past `quietPeriod` → true.
  - `UpdatePrompts.chose`:
    - `.later` remembers `PutOffUpdate(version:date: now())`;
    - `.install` and `.skip` remember nil and clear `waitingVersion`.
  - `lower` inserts the item only when `waitingUpdate` is non-nil.
- [ ] **Step 4: Run `scripts/test.sh`.** All pass, no warnings, coverage gate passes.
- [ ] **Step 5: Commit:** `feat: decide when to ask about an update`.

### Task 2: Sparkle asks, in front, and the menu offers the waiting update

**Files:**
- Modify `Sources/CasementMac/SparkleUpdates.swift`:
  - it also conforms to `SPUStandardUserDriverDelegate`, and takes `prompts: UpdatePrompts` in `init`;
  - pass `userDriverDelegate: self`.
  - If the file passes 400 lines or the type 250, put the user-driver conformance in `SparkleUpdates+UserDriver.swift`.
- Create `Sources/CasementMac/DefaultsUpdateReminderMemory.swift`, using the keys from Global Constraints and following `DefaultsSetupMemory`'s pattern.
- Modify `Sources/CasementMac/StatusMenu.swift`: a `waitingUpdate: () -> String?` closure, passed to `MenuActions.lower`.
- Modify `Sources/CasementApp/AppDelegate.swift`:
  - build `UpdatePrompts(memory: DefaultsUpdateReminderMemory(), now: { Date() })`;
  - hand it to `SparkleUpdates` and the menu;
  - route `.installUpdate` to `updates.checkForUpdates()`.
- Modify `README.md`'s update section: updates ask first; Remind Me Later waits a day; installing waits for no CLI; the window's checkbox brings back silent installs.

**Interfaces:**
- Consumes Task 1's `UpdatePrompts`, `UpdateCheckKind`, `UpdateChoice`, `UpdateReminderMemory` and `MenuAction.installUpdate`.
- Sparkle 2.10.1 calls. In Swift, check the exact signatures against the headers in `.build/artifacts/sparkle/…/Sparkle.framework/Versions/B/Headers`:
  - `updater(_:shouldProceedWithUpdate:updateCheck:) throws`:
    - call `prompts.found(item.displayVersionString)`;
    - throw an `NSError` (domain `org.vinnyt.casement.updates`, with `NSLocalizedDescriptionKey`) unless `prompts.shouldShow(_, check:)`;
    - map `.updatesInBackground` → `.background`, and anything else → `.fromMenu`.
  - `updater(_:userDidMake:forUpdate:state:)`: `.install`, `.dismiss` and `.skip` map to `.install`, `.later` and `.skip`. Any future case maps to nothing.
  - `updaterDidNotFindUpdate(_:)` → `prompts.noneFound()`.
  - `supportsGentleScheduledUpdateReminders` → `true`.
  - `standardUserDriverShouldHandleShowingScheduledUpdate(_:andInImmediateFocus:)` → `true`.
  - `standardUserDriverWillHandleShowingUpdate(_:forUpdate:state:)`: when `!state.userInitiated`, call `NSApplication.shared.activate()` so the window opens in front.
- The existing `didAbortWithError` → `installer.updateAborted()` stays. A held-back check aborts through it; that is harmless before the server stops (see `UpdateInstaller.updateAborted`).

- [ ] **Step 1: Check the signatures** in the Sparkle headers, and confirm the order of `didFindValidUpdate` and `shouldProceedWithUpdate`. The plan calls `found` inside `shouldProceed`, so the order doesn't matter. Record what you found in the report.
- [ ] **Step 2: Implement** the adapter, the defaults memory, the menu closure and the AppDelegate wiring.
  - These are thin AppKit and Sparkle adapters; like the other `Defaults*` and Sparkle adapters, they have no unit tests.
  - Keep `UpdateInstaller`'s delegate methods as they are.
- [ ] **Step 3: Run `scripts/test.sh`, then `python3 -I scripts/build_app.py --configuration release`.** Don't install or open the app. Confirm the built `Info.plist` has no `SUFeedURL` (a dev build) and that the app builds.
- [ ] **Step 4: Commit:** `feat: ask before installing an update`.
