# Permission setup window — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A setup window on the Mac's screen that takes a fresh Casement install to a working one: one step per missing permission, a Reopen step, a Remote Login step and a Done step with the connect commands; a floating drag helper beside System Settings; the window comes back when a permission goes missing, and "Set Up Casement…" in the menu always opens it.

**Architecture:** Every decision lives in gated CasementAppCore: the step list and its text (`SetupSteps`, `SetupText`), when the window opens and with what focus, the "Not now"/"Skip" memory and the reopen decision (`SetupRules`), the relaunch command (`RelaunchPlan`), helper placement (`HelperPlacement`, `HelperTracker`), and a `@MainActor SetupCoordinator` that polls once a second while the window is open, through protocols we own and an injected `PollSleeper`. Sessions report a refused request as `SessionEvent.permissionMissing(kind)`, which `SessionEventRelay` hands to the coordinator. CasementMac holds thin adapters (AppKit window and panel, CoreGraphics, ApplicationServices, NSWorkspace, CGWindowList, Network, SystemConfiguration, UserDefaults, Process); CasementApp only wires them.

**Tech Stack:** Swift 6.2 tools, Swift 6 mode, Swift Testing; AppKit (`NSWindow`, `NSPanel`, `NSDraggingSource`, `NSWorkspace`, `NSRunningApplication`), CoreGraphics (`CGPreflightScreenCaptureAccess`, `CGWindowListCopyWindowInfo`), ApplicationServices (`AXIsProcessTrusted`), Network (`NWConnection`), SystemConfiguration (`SCDynamicStoreCopyLocalHostName`), Foundation (`UserDefaults`, `Process`); Python 3 (`unittest`) with `sips` and `iconutil` for the app icon. Nothing asks macOS for a permission: `CGRequestScreenCaptureAccess` and `AXIsProcessTrustedWithOptions` went in Task 11b.

**Spec:** `docs/superpowers/specs/2026-12-01-permission-setup-design.md` (binding, including "Owner decisions" and "Calls made without the owner"); parent `docs/superpowers/specs/2026-11-30-casement-design.md` (Menu bar app, Security, Testing). Ticket E04-02 (CAS-25). Builds on slice 1 as merged (main `694aa4b`) and does not redefine its types: `PermissionReading`, `Permission`, `ErrorReply`, `SessionEvent`, `SessionLog`, `SessionReplies`, `AppSession`, `PollSleeper`, `MenuText`, `StatusMenu`, `ScreenRecordingPermission`, `Rect`/`Point`/`Size`, `Rect(_: CGRect)` and `CGRect(_: Rect)` (CasementMac), `FakePollSleeper`, `RecordingLog`, `AppCoreFixtures.rect`.

## Coordination with slice 2 (`feat/slice2-input`)

This branch can merge first. The shared vocabulary below is the contract; slice 2's plan adopts it, and the branch that merges second reconciles its copy to it:
- **One event:** `SessionEvent.permissionMissing(PermissionKind)` (Task 7). An input refusal is `.permissionMissing(.accessibility)` ("permission missing: accessibility"), recorded by slice 2 in `ShareController.input` inside its `shouldReport()` branch (once per run of refusals); `SessionEventRelay` then raises setup and clears "Not now". There is no `SessionEvent.accessibilityMissing` (the reply constant `SessionReplies.accessibilityMissing` stays); whoever merges second deletes that event and its `SessionEventTests` row. `SessionReplies.missingPermission(in:)` has no Accessibility case: input refusals don't go through `AppSession.reply(_:)`, and slice 2 records its own `.permissionMissing(.accessibility)` event.
- **One fake:** `FakePermissions` is a `final class` with `init(screenRecording:accessibility:)` and `set(_ kind: PermissionKind, _ permission: Permission)` (Task 1). Slice 2 writes `set(.accessibility, …)`; no second permissions fake.
- **Menu text:** `MenuText.permissionsLine(screenRecording:accessibility:input:) -> MenuLine` ("Permissions: Screen ✓  Input ✗", Task 11) replaces any per-permission status line; once setup is in, slice 2's acceptance checks the Input mark and grants Accessibility through the setup window.
- **Refusal texts:** behaviour tests compare with the constant; the constant's own suite pins the contract text once. `SessionReplies.permissionMissing` = "Casement.app doesn't have Screen Recording permission. Its setup window is waiting on the Mac's screen." (Task 11). Once both branches are in, slice 2's `SessionReplies.accessibilityMissing` = "Casement.app doesn't have Accessibility permission, so keys and clicks are ignored. Its setup window is waiting on the Mac's screen."
- **The switch:** `InputSupport.current` (Task 1). While `.unavailable`, setup hides the Accessibility step, the menu shows no Input mark, and nothing calls `AXIsProcessTrustedWithOptions`. It flips to `.available` in whichever lands **last** of {this plan's PR 1, slice 2's PR 3}, with its test renamed `inputSwitchIsOn`. Merge-time check: before this plan's PR 1 squash-merges, confirm slice 2's PR 3 is not on main; if it is, PR 1 sets `.available`, renames the test, and Task 12 runs the Accessibility checks.
- **One reader:** `PermissionReading.accessibility()` reads `AXIsProcessTrusted()` and never prompts. Both branches add a CasementMac copy; the second to merge deletes its own. Doc text for the kept one: "Whether macOS lets Casement.app post input and raise windows. Reading never asks macOS for it."
  - As merged, nothing was deleted: main's `AccessibilityPermission.swift`, from this plan's PR 1 (the permission setup logic), was already the single reader when PR 2 merged main; slice 2's PR 2 (posting keys and clicks) reused it and added no copy.

## Global Constraints

- Swift 6 language mode, strict concurrency, `.treatAllWarnings(as: .error)`, macOS 15 minimum, no third-party dependencies. Every new target uses `strictSettings` and both `lintPlugins`, and declares every module it imports.
- Swift Testing only (`@Suite`, `@Test("plain-English behaviour")`, `#expect`, `#require`); never XCTest. Fakes live in the test-support target `Tests/CasementTestSupport` (as `docs/TESTING.md` says), never in `Sources/`. Tests of internal types use `@testable import CasementAppCore`, as `SessionStateTests` does.
- swift-format strict (100 columns); SwiftLint strict: cyclomatic complexity ≤ 10, function body ≤ 50 lines, identifiers ≥ 3 characters except `id, x, y, i, ok` (write `fileDescriptor`, `terminal`, `ancestor`, never `fd`, `t`, `a`, `d`). No force unwrap, `try!` or IUO; every public declaration has a `///` comment.
- Coverage ≥ 95% lines for each gated module: CasementCore, CasementCLI, CasementPOSIX, CasementCodeSign, CasementAppCore. Ungated: `casement`, `CasementApp`, `CasementMac`. They only translate calls; every decision (filters, geometry, policy, error mapping, loops, text) lives in a gated module.
- Focused run: `env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" LANG=en_US.UTF-8 swift test --filter <Suite>`. Full run: `scripts/test.sh`. Never run SwiftPM or `build_app.py`'s subprocesses with the full shell environment; never print the environment. Never `--no-verify`.
- Pointer code only in CasementPOSIX. The one documented exception is the `Data(bytes:count:)` copy out of a locked `CVPixelBuffer` in CasementMac (the parent spec's "Other rules" say so). This plan adds no pointer code.
- Every string from another app reaches the terminal only through `TerminalText.fitted(_:toCells:)` and the menu only through `MenuText`, which calls it too. Strings sent on the wire go through `WireLimits.clampedForWire(_:)`.
- Logs: session start/stop, window ids and typed errors only. Never frame bytes, titles, app names or keys.
- Fixed identifiers: app `org.vinnyt.casement`, CLI `org.vinnyt.casement.cli`, team `6M4Q9X8ZTT`. Socket `~/Library/Application Support/Casement/casement.sock`, directory 0700, socket 0600.
- Dev builds (`scripts/build_app.py`) are signed `--options runtime --timestamp=none` with no entitlements, so offline rebuilds work; release builds (E07-02) use `--timestamp`. The Screen Recording grant survives rebuilds because the identifier and the Developer ID designated requirement stay the same.
- Named constants for every protocol value and limit; enums instead of boolean parameters; early returns; braces always.
- Conventional Commits ≤ 50 characters, signed. Function names normally under 30 characters.
- **Setup-specific:** original code only — never use, copy or mirror an open-source permission-onboarding or drag-helper library. macOS APIs only behind the protocols below, with fakes; CasementMac and CasementApp hold no decisions. The window never takes keyboard focus by itself (`.front` = `orderFrontRegardless()` only); it takes focus only from the menu or a click. The relaunched copy starts only after this process has exited (`SocketClaim.anotherCasementRunning`). The Done step's user and Mac names appear only in AppKit labels; nothing in setup reaches a terminal. The app stays responsive with no permissions at all. Tests never spawn load generators, busy loops or stress tools; polling runs on an injected `PollSleeper`. Verified on macOS 26.6.2 only: PR 2 marks every macOS 15 path unverified.
- **Cross-branch contract with slice 2** (see "Coordination"): `.permissionMissing(.accessibility)`, `FakePermissions.set(_:_:)`, `MenuText.permissionsLine`, the refusal-text constants, `InputSupport.current` flipped by whichever lands last, and the second to merge deletes its copy of the Accessibility reader.
- **Coordinate spaces:** `Point`/`Rect` in capture geometry are top-left, y down; setup's AppKit values (`ScreenLayout`, window and helper frames, helper origins) are bottom-left, y up. Each doc comment names its space.
- **Visibility:** every new type and member below states its access level. `public` only where CasementMac or CasementApp uses it; everything else `internal` or `private`. No existing `private` member widens in this plan.

## Review Focus

1. **System Settings is slow to open after "Open System Settings"**, so the helper's first poll finds it not running. Expected: the helper sits beside the setup window, moves beside System Settings once it appears, and "System Settings closed" can't close it before System Settings was ever seen (Task 4 `waitsForSettingsToOpen`).
2. **`CGPreflightScreenCaptureAccess` keeps saying "not granted" after the switch is on** (macOS 15 unverified; possibly 26). Expected: once the person has opened System Settings, the step offers "Turned it on? Reopen Casement to use it." and **Reopen Casement** (Task 2 `fallbackReopenAfterSettingsOpened`, Task 5 `openSettingsOffersReopen`).
3. **Casement quits mid-setup by another route**: macOS's own "Quit & Reopen" prompt after the toggle, ⌘Q, a crash. Expected: the next launch reopens the window at the next missing step (Task 5 `launchResumesUnfinishedSetup`).
4. **System Settings sits on a secondary display left of the main one, or flush against a screen edge.** Expected: the helper stays on that display, inside its visible frame (Task 4 `staysOnSecondaryDisplay`, `screenEdgeWhenNeitherFits`, `clampsToScreenTop`, `offScreenAnchorClamped`).
5. **A CLI retries while the window is already open.** Expected: the same window comes to the front without focus each time; no second probe, no second poll loop, no extra memory writes (Task 5 `requestWhileOpenBringsToFront`).

---

## Decisions (settled here)

- **Grant detection:** `CGPreflightScreenCaptureAccess` only. The shareable-content list is not polled: a ScreenCaptureKit call without the grant can raise macOS's own prompt, and it would run every second. Instead, the Screen Recording step always offers the Reopen fallback once System Settings was opened for it in this run, so no build-time fork is needed. Task 12 records whether preflight changed live on macOS 26.6.2.
- **Reopen decision:** Reopen is needed when Screen Recording was seen missing during this run (at launch, on a menu read, on a poll, or because a session's request was refused for it) and preflight now says granted.
- **Unfinished setup persists:** the record's `progress` is `.inProgress` while the window is open and `.idle` once the person closes it or presses Done. A launch with `.inProgress` opens the window, whatever the permissions. This is how "after reopening, the setup window opens again at the next missing step" works, for our Reopen and macOS's own.
- **"Skip" is remembered like "Not now"** (in the app's defaults); opening setup from the menu clears both. A remote request that needs Accessibility clears "Not now" only.
- **Nothing asks macOS for a permission (owner, live test, Task 11b).** Launch never asked; since Task 11b the **Open System Settings** button doesn't either: it opens the page, shows the helper and records the permission as awaited. Asking (`CGRequestScreenCaptureAccess`) raised macOS's own alert over the setup window. Casement isn't pre-listed; the person drags the helper's icon in or uses the list's +.
- **Grant notice (owner, live test, Task 11b):** a permission the person was sent to grant is announced once in effect (Screen Recording after the reopen, Accessibility live and only with input), at launch, on each poll and on menu open; at launch the window comes to the front without focus even when nothing is missing (the owner's request). On menu open it does the same: a controller ruling, not the owner's. The notice goes at the next press, on close, or once another step is current.
- **Session-to-setup channel:** `AppSession.reply(_:)` records `SessionEvent.permissionMissing(kind)` before sending a permission-missing reply; `SessionEventRelay` forwards every event to the log and the missing permission to setup. `SessionDependencies` doesn't change (slice 2 also extends it).
- **Step changes come to the front:** when the current step changes while the window is open, the window is presented with `.front` (otherwise it stays behind System Settings); other changes update it in place.
- **Remote Login check:** a TCP connection to `127.0.0.1:22` (Network framework, 1 s timeout) at each open and each poll while the step shows and isn't on; once accepted it stays on for this run. Loopback is exempt from macOS 15's Local Network privacy (Apple TN3179); Task 12 confirms no prompt.
- **Relaunch:** `/bin/sh -c` with a fixed script; the PID and bundle path are positional arguments, never interpolated. It checks `kill -0` every 0.1 s, gives up after 300 checks (30 s), then `exec /usr/bin/open -g <bundle>` (in the background, as the CLI opens it). The app then quits normally (the server's bounded stop runs).
- **Helper placement:** beside the largest on-screen System Settings window, else beside the setup window: right if it fits, else left, else flush with the screen's right edge; top-aligned; clamped into the visible frame of the screen holding the anchor's centre (else the most-overlapped screen, else the first).
- **Menu:** "Permissions: Screen ✓" (plus "  Input ✓" with two spaces, as in the parent drawing, only when input is available). The line is enabled and opens setup only when a shown mark is ✗. "Set Up Casement…" sits above "Quit Casement". The "Screen Recording not granted" line goes.
- **CLI wording:** "Casement.app doesn't have Screen Recording permission. Its setup window is waiting on the Mac's screen."
- **First click acts:** the setup window's buttons and the helper's icon accept the first mouse click, so one click both focuses and acts.
- **Two pull requests:** PR 1 `feat/permission-setup` (Tasks 1–7, gated logic, no visible change) and PR 2 `feat/permission-setup-window` (Tasks 8–12), branched from PR 1's head and rebased onto main once PR 1 squash-merges.
- **Pre-flight rulings (controller, 2026-12-01)** are applied in the task text: F-1 (scrubbed `swift build`), F-2 (finder, defaults and probe decisions moved into tested CasementAppCore helpers), F-3 (every trigger goes through `SetupRules.focus`), F-4 (no Accessibility request effect without input), F-5 (one `FakePermissions` class), F-6 (`BundleLayout.helperPath`), F-7 (coordinate spaces named), F-8, F-9, F-10, F-11 (window events ignored after a relaunch spawn), F-13 (the helper is tracked on every redraw); X-1 to X-7 and X-12 form the Coordination contract above.
- **Key shortcuts (PR 2 review, I-1):** Casement.app sets a main menu that an accessory app never shows: Quit ⌘Q, Edit › Copy ⌘C and Select All ⌘A, Window › Close Window ⌘W (`performClose`, so it acts as the close button does). AppKit still finds these key equivalents while Casement is active, so they work in the setup window. Wiring only, in CasementApp.
- **Reopen in the background (PR 2 review, I-2):** the relaunch script ends `exec /usr/bin/open -g "$2"`, as the CLI's `LaunchPlan` does, so the reopened copy doesn't activate with no key window to take the keys. No `-n`, unless Task 12 shows the relaunch is unreliable (the socket claim guards against a duplicate).
- **App icon (owner, 2026-12-01):** yes, a proper icon. `scripts/build_app.py` builds `Contents/Resources/AppIcon.icns` from `docs/assets/logo-1024.png` (an iconset at the ten standard sizes, via `sips` and `iconutil`) and sets `CFBundleIconFile`; signing is unchanged. The drag helper and the setup window show it (Task 8).
- **Visibility in CasementMac (owner, 2026-12-01, Task 11d review):** splitting the setup window across files made two private types internal to CasementMac: `ChoiceButton` and `SetupPageContent` (now `SetupPageView`, with `StepCard`). The owner approved both. This is the one exception to "No existing `private` member widens"; nothing outside CasementMac sees them, and `SetupPreviews.swift` builds pages through them.

## File structure

```
Sources/CasementAppCore/  PermissionKind, SetupSteps, SetupText, SetupRules, RelaunchPlan, HelperPlacement,
                          HelperTracker, SetupSeams, SetupCoordinator, SessionEventRelay,
                          SetupPage, GrantNotice (new; split from SetupSteps, Task 11d);
                          Seams, SessionEvent, SessionReplies, AppSession, MenuText (modified)
Sources/CasementMac/      AccessibilityPermission, MacPermissionRequests (removed, Task 11b), WorkspaceSettingsOpener,
                          SettingsWindowFinder, NetworkRemoteLoginProbe, DefaultsSetupMemory, MacHostFacts,
                          ProcessRelauncher, SetupWindowController, DragHelperPanel, ConfettiBurst,
                          SetupPalette, SetupButtons, SetupViews, SetupPageView (new, Task 11d);
                          HexColor (new, Task 11d polish); SetupPreviews (new, #if DEBUG previews);
                          StatusMenu, ScreenRecordingPermission (modified)
Sources/CasementApp/      AppDelegate (modified)
Sources/CasementCore/     BundleLayout (new); Geometry (doc sentence); Sources/CasementCLI/LaunchPlan (modified)
Tests/CasementTestSupport/ FakeDragHelper, FakeSettingsWindows, FakeSetupSystem, FakeSetupMemory,
                          FakeRelauncher, FakeSetupWindow (new); FakePermissions (now a class)
Tests/CasementAppCoreTests/ <Type>Tests.swift per new type, SetupRig.swift; MenuText, SessionEvent,
                          AppSession tests (modified)
README.md                 Permissions section
scripts/build_app.py, test_build_app.py   AppIcon.icns and CFBundleIconFile (Task 8)
```

---

## PR 1 — `feat/permission-setup`

### Task 1: Permission kinds, the input switch, the Accessibility reader

**Files:**
- Create: `Sources/CasementAppCore/PermissionKind.swift`, `Sources/CasementMac/AccessibilityPermission.swift`
- Modify: `Sources/CasementAppCore/Seams.swift` (`PermissionReading` and its doc, now both permissions), `AppSession.swift` (doc of `SessionDependencies.permissions` only), `Tests/CasementTestSupport/FakePermissions.swift`
- Test: `Tests/CasementAppCoreTests/PermissionKindTests.swift`

**Interfaces:**
- Produces (`public`, documented):
  - `enum PermissionKind: String, CaseIterable, Equatable, Sendable { case screenRecording, accessibility }`
  - `enum InputSupport: Equatable, Sendable { case unavailable, available; static let current: InputSupport = .unavailable }` — the doc comment names it as the one switch and says slice 2 sets `.available`.
  - `PermissionReading` gains `func accessibility() -> Permission` ("Reading never asks macOS for it.").
  - CasementMac: `extension ScreenRecordingPermission { public func accessibility() -> Permission }` = `AXIsProcessTrusted() ? .granted : .denied`, with the contract's doc text.
  - Test support: `FakePermissions` becomes `public final class FakePermissions: PermissionReading { init(screenRecording: Permission = .granted, accessibility: Permission = .granted); func set(_ kind: PermissionKind, _ permission: Permission) }` (state in a `Mutex`). Existing call sites (`FakePermissions()`, `FakePermissions(screenRecording:)`) compile unchanged.

- [ ] **Step 1: Write the failing tests** — `inputSwitchIsOff`: `InputSupport.current == .unavailable` (comment: whichever of this PR and slice 2's PR 3 lands last flips the switch and renames this test `inputSwitchIsOn`); `kindNamesAreFixed`: `PermissionKind.allCases.map(\.rawValue) == ["screenRecording", "accessibility"]` (they appear in logs).
- [ ] **Step 2: Run to verify failure** — focused run `--filter PermissionKindTests` → "cannot find 'InputSupport' in scope".
- [ ] **Step 3: Implement** the types, the protocol requirement, the reader and the fake.
- [ ] **Step 4: Run to verify pass**, then `env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" LANG=en_US.UTF-8 swift build` (no warnings).
- [ ] **Step 5: Commit** — `feat: add permission kinds and input switch`

### Task 2: Setup steps and their text

**Files:**
- Create: `Sources/CasementAppCore/SetupSteps.swift`, `SetupText.swift`, `Sources/CasementCore/BundleLayout.swift`
- Modify: `Sources/CasementCLI/LaunchPlan.swift` (`helperSuffix` = `BundleLayout.helperPath`), `Tests/CasementAppCoreTests/AppCoreFixtures.swift` (+ `host`), `scripts/test_build_app.py`
- Test: `Tests/CasementAppCoreTests/SetupStepsTests.swift`, `SetupTextTests.swift`, `Tests/CasementCoreTests/BundleLayoutTests.swift`, `Tests/CasementCLITests/LaunchPlanTests.swift`

**Interfaces:**
- Consumes: `PermissionKind`, `InputSupport` (Task 1).
- Produces (`public`: the window adapter renders them; `Equatable, Sendable`):
  - `enum SetupStep { case screenRecording, reopen, accessibility, remoteLogin, done }`
  - `enum StepMark: String { case done = "✓", current = "●", upcoming = "○" }`
  - `struct SetupRow { step: SetupStep; mark: StepMark; title: String; reason: String }`
  - `enum SettingsPane { case screenRecording, accessibility, sharing; var address: String }` + internal `var permission: PermissionKind?` (`.sharing` → nil)
  - `enum SetupAction { case openSettings(SettingsPane), reopen, notNow, skip, done }`
  - `struct SetupButton { title: String; action: SetupAction }`; `struct SetupPanel { message: String; detail: String?; buttons: [SetupButton] }`
  - `struct SetupPage { rows: [SetupRow]; panel: SetupPanel; var current: SetupStep /* the ● row, else .done */ }`
  - `enum DeferrableStep: String, CaseIterable { case accessibility, remoteLogin }`
  - `struct HostFacts { userName: String; localHostName: String?; homeDirectory: String; bundlePath: String; processID: Int32 }` + public memberwise init
  - `enum SetupText { static let windowTitle = "Set up Casement"; static let helperTitle = "Casement"; static let helperMessage = "Turn on Casement in the list. Not there? Drag this icon into the list." }` (`public enum`; these three `public`, the rest `internal`): `static func connectDetail(_ host: HostFacts) -> String`; `static func helperCommand(bundlePath: String, homeDirectory: String) -> String` (uses `BundleLayout.helperPath`)
  - CasementCore: `enum BundleLayout { static let helperPath = "/Contents/Helpers/casement" }` — the one source for the helper's place in the bundle; `LaunchPlan.helperSuffix` keeps its name and takes this value.
- Produces (`internal`): `enum ScreenRecordingState { case missing, needsReopen, ready }`; `enum RemoteLoginState { case unknown, off, accepting }`; `struct SetupFacts { screenRecording: ScreenRecordingState; accessibility: Permission; input: InputSupport; deferred: Set<DeferrableStep>; remoteLogin: RemoteLoginState; settingsOpened: Set<PermissionKind>; host: HostFacts }`; `enum SetupSteps { static func page(for facts: SetupFacts) -> SetupPage }`; `extension PermissionKind { var step: SetupStep }`.

Rules: rows are Screen Recording (always), Reopen (only when `.needsReopen`), Accessibility (only when `input == .available` and not deferred), Remote Login (unless deferred), Ready (always). Satisfied: Screen Recording when not `.missing`, Accessibility when `.granted`, Remote Login when `.accepting` (`.unknown` counts as not); Reopen and Ready never. Marks: satisfied ✓, first unsatisfied ●, the rest ○. The panel is the ● row's.

- [ ] **Step 1: Write the failing tests** (`AppCoreFixtures.host = HostFacts(userName: "v", localHostName: "Vs-Mac", homeDirectory: "/Users/v", bundlePath: "/Users/v/Applications/Casement.app", processID: 4321)`, shared with `SetupRig`; helper `facts(...)` defaults: `.missing`, `.denied`, `.unavailable`, `[]`, `.off`, `[]`, `host`; rows compared as `(step, mark)` pairs)
- `BundleLayoutTests.helperPath`: `BundleLayout.helperPath == "/Contents/Helpers/casement"`; `LaunchPlanTests.helperSuffixIsBundleLayout`: `LaunchPlan.helperSuffix == BundleLayout.helperPath`. `test_build_app.py::test_helper_path_matches_swift`: `f'"/Contents/Helpers/{CLI_PRODUCT}"'` appears verbatim in `Sources/CasementCore/BundleLayout.swift` (as `test_requirements_match_swift` does for the requirements).
- `SetupTextTests`:
  - `rowText` (arguments): `.screenRecording` → `("Screen Recording", "to show your windows")`; `.reopen` → `("Reopen Casement", "to start using Screen Recording")`; `.accessibility` → `("Accessibility", "to type and click")`; `.remoteLogin` → `("Remote Login", "to connect over SSH")`; `.done` → `("Ready", "")`.
  - `paneAddresses`: `"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"`, `"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"`, `"x-apple.systempreferences:com.apple.Sharing-Settings.extension"`.
  - `helperCommand` (arguments): `("/Users/v/Applications/Casement.app", "/Users/v")` → `"~/Applications/Casement.app/Contents/Helpers/casement"`; `("/Applications/Casement.app", "/Users/v")` → `"/Applications/Casement.app/Contents/Helpers/casement"`; `("/Users/vx/Casement.app", "/Users/v")` → `"/Users/vx/Casement.app/Contents/Helpers/casement"`; `("/Users/v/My Apps/Casement.app", "/Users/v")` → `"~/'My Apps/Casement.app/Contents/Helpers/casement'"`; `("/Users/v/O'Brien/Casement.app", "/Users/v")` → `"~/'O'\\''Brien/Casement.app/Contents/Helpers/casement'"`.
  - `connectDetail`: `host` → `"Connect from another computer:\nssh v@Vs-Mac.local\n~/Applications/Casement.app/Contents/Helpers/casement show Safari"`; `localHostName` nil or `""` → second line `"ssh v@<this Mac's name>"`.
  - `helperText`: the three public constants exactly.
- `SetupStepsTests`:
  - `freshInstall` → `[(.screenRecording, .current), (.remoteLogin, .upcoming), (.done, .upcoming)]`; panel `SetupPanel(message: "Casement needs Screen Recording to show your windows in a terminal.", detail: nil, buttons: [SetupButton(title: "Open System Settings", action: .openSettings(.screenRecording))])`.
  - `accessibilityHiddenWithoutInput` (accessibility `.denied`, input `.unavailable`) → no `.accessibility` row.
  - `accessibilityStep` (`.ready`, input `.available`) → `[(.screenRecording, .done), (.accessibility, .current), (.remoteLogin, .upcoming), (.done, .upcoming)]`; message `"Casement needs Accessibility to type and click into windows for you."`, buttons `"Open System Settings"` → `.openSettings(.accessibility)`, `"Not now"` → `.notNow`.
  - `notNowHidesAccessibility` (input `.available`, deferred `[.accessibility]`) → no `.accessibility` row.
  - `reopenStep` (`.needsReopen`) → `[(.screenRecording, .done), (.reopen, .current), (.remoteLogin, .upcoming), (.done, .upcoming)]`; message `"Casement needs to reopen to use Screen Recording."`, button `"Reopen Casement"` → `.reopen`.
  - `fallbackReopenAfterSettingsOpened` (`.missing`, opened `[.screenRecording]`) → detail `"Turned it on? Reopen Casement to use it."`, buttons `["Open System Settings" → .openSettings(.screenRecording), "Reopen Casement" → .reopen]`.
  - `remoteLoginStep` (arguments: `.off`, `.unknown`; `.ready`) → Remote Login `.current`; message `"Turn on Remote Login so you can connect to this Mac over SSH."`, buttons `"Open Sharing Settings"` → `.openSettings(.sharing)`, `"Skip"` → `.skip`.
  - `skipHidesRemoteLogin` (deferred `[.remoteLogin]`) → no `.remoteLogin` row.
  - `laterStepCanTickFirst` (`.missing`, `.accepting`) → `[(.screenRecording, .current), (.remoteLogin, .done), (.done, .upcoming)]`.
  - `ready` (`.ready`, `.accepting`) → `[(.screenRecording, .done), (.remoteLogin, .done), (.done, .current)]`; panel `SetupPanel(message: "Casement is ready.", detail: SetupText.connectDetail(host), buttons: [SetupButton(title: "Done", action: .done)])`; `page.current == .done`.
- [ ] **Step 2: Run to verify failure** — focused run `--filter "SetupStepsTests|SetupTextTests|BundleLayoutTests|LaunchPlanTests"`; `python3 -I -m unittest discover -s scripts -p test_build_app.py`.
- [ ] **Step 3: Implement.** `helperCommand`: path = bundle + `BundleLayout.helperPath`; under `homeDirectory + "/"` it becomes `"~/" + rest`; the part after `~/` (or the whole path) is single-quoted, with `'` written `'\''`, when it holds any character outside `A–Z a–z 0–9 . _ - + /`.
- [ ] **Step 4: Run to verify pass.**
- [ ] **Step 5: Commit** — `feat: derive setup steps and their text`

### Task 3: Opening rules, reopen and relaunch

**Files:**
- Create: `Sources/CasementAppCore/SetupRules.swift`, `RelaunchPlan.swift`
- Test: `Tests/CasementAppCoreTests/SetupRulesTests.swift`, `RelaunchPlanTests.swift`

**Interfaces:**
- Consumes: Task 1, Task 2 (`DeferrableStep`, `ScreenRecordingState`, `RemoteLoginState`).
- Produces (`public`, `Equatable, Sendable`):
  - `enum SetupFocus { case front /* ordered front, never made key */, focused /* app activated, window key */ }`
  - `enum SetupProgress: String { case idle, inProgress }`
  - `struct SetupRecord { var deferred: Set<DeferrableStep>; var progress: SetupProgress; init(deferred:progress:); static let fresh /* [], .idle */ }` plus its stored form, so the defaults adapter only reads and writes: `init(storedDeferred: [String], storedProgress: String?)` (unknown names dropped; missing or unknown progress → `.idle`), `var storedDeferred: [String]` (raw values in `DeferrableStep.allCases` order), `var storedProgress: String`.
  - `enum RemoteLoginProbe { case accepted, notAccepted; init?(connection state: ProbeConnectionState) }` and `enum ProbeConnectionState { case setup, preparing, ready, waiting, failed, cancelled, timedOut }` (one case per `NWConnection.State` the probe sees, plus its own timeout): `.setup`, `.preparing` → nil (keep waiting); `.ready` → `.accepted`; the rest → `.notAccepted`.
- Produces (`internal`):
  - `struct PermissionSnapshot: Equatable { screenRecording: Permission; accessibility: Permission }`
  - `enum SetupTrigger: Equatable { case launch, menu, revoked, request(PermissionKind) }`
  - `enum ScreenRecordingHistory: Equatable { case grantedThroughout, missingThisRun }`
  - `enum SetupRules { static func focus(for trigger: SetupTrigger, permissions: PermissionSnapshot, record: SetupRecord, input: InputSupport) -> SetupFocus?; static func record(_ record: SetupRecord, after trigger: SetupTrigger, input: InputSupport) -> SetupRecord; static func revoked(from old: PermissionSnapshot, to new: PermissionSnapshot, record: SetupRecord, input: InputSupport) -> PermissionKind?; static func history(_ history: ScreenRecordingHistory, after permission: Permission) -> ScreenRecordingHistory; static func screenRecording(_ permission: Permission, history: ScreenRecordingHistory) -> ScreenRecordingState; static func remoteLogin(_ state: RemoteLoginState, after probe: RemoteLoginProbe) -> RemoteLoginState; static func needsProbe(_ state: RemoteLoginState, record: SetupRecord) -> Bool }`
  - `enum RelaunchPlan { static let waitScript: String; static let scriptName = "casement-reopen"; static func command(processID: Int32, bundlePath: String) -> [String]? }` — nil unless `bundlePath` is absolute (starts with `/`) and ends in `.app` (no trailing `/`).

- [ ] **Step 1: Write the failing tests** (`granted`/`noScreen`/`noAccess` snapshots; `record(deferred:progress:)` helper)
- `SetupRulesTests`:
  - `launchFocus` (arguments) → `.front` for: Screen Recording denied; progress `.inProgress` with everything granted; accessibility denied with input `.available`. `nil` for: everything granted and `.idle`; accessibility denied with input `.unavailable`; accessibility denied, input `.available`, deferred `[.accessibility]`.
  - `otherTriggersFocus` (arguments): `.menu` → `.focused` (whatever the permissions); `.revoked`, `.request(.screenRecording)`, `.request(.accessibility)` with input `.available` → `.front`; `.request(.accessibility)` with input `.unavailable` → nil.
  - `menuClearsChoices`: deferred `[.accessibility, .remoteLogin]` after `.menu` → `[]`; `accessibilityRequestClearsNotNow`: after `.request(.accessibility)` with input `.available` → `[.remoteLogin]`; with input `.unavailable` → unchanged; `.launch`, `.revoked`, `.request(.screenRecording)` → unchanged.
  - `storedForm` (arguments): `(["remoteLogin", "bogus"], "inProgress")` → `SetupRecord(deferred: [.remoteLogin], progress: .inProgress)`; `([], nil)` and `([], "bogus")` → `.fresh`; round trip `SetupRecord(deferred: [.remoteLogin, .accessibility], progress: .inProgress)` → `storedDeferred == ["accessibility", "remoteLogin"]`, `storedProgress == "inProgress"`, and back to the same record.
  - `probeFromConnection` (arguments): `.setup`, `.preparing` → nil; `.ready` → `.accepted`; `.waiting`, `.failed`, `.cancelled`, `.timedOut` → `.notAccepted`.
  - `revoked` (arguments): Screen Recording granted → denied → `.screenRecording`; denied → denied → nil; accessibility granted → denied with input `.available` → `.accessibility`; same with input `.unavailable` → nil; same with deferred `[.accessibility]` → nil; denied → granted → nil.
  - `history`: `.grantedThroughout` after `.denied` → `.missingThisRun`; `.missingThisRun` after `.granted` → `.missingThisRun`; `.grantedThroughout` after `.granted` → unchanged.
  - `screenRecordingState`: `(.denied, any)` → `.missing`; `(.granted, .grantedThroughout)` → `.ready`; `(.granted, .missingThisRun)` → `.needsReopen`.
  - `remoteLoginResult`: `(.unknown, .accepted)` → `.accepting`; `(.unknown, .notAccepted)` → `.off`; `(.off, .accepted)` → `.accepting`; `(.accepting, .notAccepted)` → `.accepting`.
  - `needsProbe`: `.unknown`, `.off` → true; `.accepting` → false; `.off` with deferred `[.remoteLogin]` → false.
- `RelaunchPlanTests`:
  - `scriptExact`: `RelaunchPlan.waitScript == #"i=0; while kill -0 "$1" 2>/dev/null; do i=$((i + 1)); if [ "$i" -ge 300 ]; then exit 1; fi; /bin/sleep 0.1; done; exec /usr/bin/open -g "$2""#`.
  - `commandExact`: `command(processID: 4321, bundlePath: "/Users/v/Applications/Casement.app") == ["/bin/sh", "-c", RelaunchPlan.waitScript, "casement-reopen", "4321", "/Users/v/Applications/Casement.app"]`.
  - `pathIsAnArgument`: bundle `"/Users/v/My 'Apps'/Casement.app"` is the last element verbatim and element 2 is still `waitScript`.
  - `needsABundle` (arguments `"/Users/v/dev/.build/debug"`, `"/Users/v/Casement.app/"`) → nil.
- [ ] **Step 2: Run to verify failure** — focused run `--filter "SetupRulesTests|RelaunchPlanTests"`.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run to verify pass.**
- [ ] **Step 5: Commit** — `feat: add setup opening and relaunch rules`

### Task 4: Drag helper placement and tracking

**Files:**
- Create: `Sources/CasementAppCore/HelperPlacement.swift`, `HelperTracker.swift`, `SetupSeams.swift` (first part); `Tests/CasementTestSupport/FakeDragHelper.swift`, `FakeSettingsWindows.swift`
- Modify: `Tests/CasementAppCoreTests/AppCoreFixtures.swift` (+ `layout`); `Sources/CasementCore/Geometry/Geometry.swift`, docs only: the `Point` and `Rect` comments gain "Setup's AppKit values use the bottom-left origin, y up; their doc comments say so."
- Test: `Tests/CasementAppCoreTests/HelperPlacementTests.swift`, `HelperTrackerTests.swift`, `SettingsWindowTests.swift`

**Interfaces:**
- Consumes: `SetupStep` (Task 2); `Rect`, `Point`, `Size`.
- Produces (`public`, documented):
  - `struct ScreenLayout: Equatable, Sendable { let primaryHeight: Double; let visibleFrames: [Rect] /* AppKit points, bottom-left origin */; init(primaryHeight:visibleFrames:) }`
  - `enum SettingsWindow: Equatable, Sendable { case closed /* System Settings isn't running */; case open([Rect]) /* its on-screen layer-0 windows, window-list bounds (top-left origin) */; static let appBundleID = "com.apple.systempreferences"; static func from(_ entries: [WindowListEntry], settingsPID: Int32?) -> SettingsWindow }` — `settingsPID` nil → `.closed`; else `.open` with the bounds of entries owned by that PID on layer 0 (entries without bounds skipped).
  - `struct WindowListEntry: Equatable, Sendable { ownerPID: Int32; layer: Int; bounds: Rect? /* window-list space, top-left */ }` + public memberwise init — one `CGWindowListCopyWindowInfo` entry, read raw by the adapter.
  - `protocol SettingsWindowFinding: Sendable { func settingsWindow() -> SettingsWindow }`
  - `@MainActor protocol DragHelperShowing { var size: Size { get }; func layout() -> ScreenLayout; func show(at origin: Point, onClose: @escaping @MainActor () -> Void); func move(to origin: Point); func close() }` — origins in AppKit space (bottom-left, y up); `onClose` runs only when the person closes the panel; `close()` never calls it.- Produces (`internal`): `enum HelperPlacement { static let gap = 12.0; static func appKitFrame(_ bounds: Rect, primaryHeight: Double) -> Rect; static func anchor(settings: [Rect], setupWindow: Rect?) -> Rect?; static func origin(size: Size, anchor: Rect?, layout: ScreenLayout) -> Point }`; `@MainActor final class HelperTracker { init(helper: any DragHelperShowing, finder: any SettingsWindowFinding); func show(for step: SetupStep, setupFrame: Rect?); func track(current: SetupStep, setupFrame: Rect?); func hide() }`.
- Test support (`public`): `@MainActor final class FakeDragHelper: DragHelperShowing { init(size: Size = Size(width: 240, height: 160), layout: ScreenLayout); shown: [Point]; moves: [Point]; closeCount: Int; func pressClose() }`; `final class FakeSettingsWindows: SettingsWindowFinding { init(_ window: SettingsWindow = .closed); func set(_ window: SettingsWindow) }`.

Placement: `fits(x)` means `x ≥ s.minX` and `x + w ≤ s.maxX` for screen `s`. Right `x = a.maxX + gap`; else left `x = a.minX − gap − w`; else `x = max(s.minX, s.maxX − w)`. `y = a.maxY − h`, clamped to `[s.minY, s.maxY − h]`. No anchor → `(s.maxX − w − gap, s.maxY − h − gap)` on the first screen; no screens → `(0, 0)`. Tracker: `show` places by the current finder answer (anchor = largest Settings window converted to AppKit, else `setupFrame`) and calls `helper.show`; `track` hides when `current` isn't the helper's step, hides on `.closed` only after an `.open` was seen since `show`, and otherwise moves only when the origin changed; the panel's own close button forgets the helper.

- [ ] **Step 1: Write the failing tests** (helper 240×160; `AppCoreFixtures.layout = ScreenLayout(primaryHeight: 900, visibleFrames: [main])` with `main = rect(0, 0, 1440, 875)`, shared with `SetupRig`)
- `SettingsWindowTests.from`: PID nil → `.closed`; PID 77 with entries `(77, 0, b1)`, `(77, 3, b2)`, `(78, 0, b3)`, `(77, 0, nil)` → `.open([b1])`; PID 77 with no entries → `.open([])`.
- `HelperPlacementTests`:
  - `appKitFrame`: `(100, 50, 715, 600)`, height 900 → `(100, 250, 715, 600)`.
  - `anchor`: settings `[rect(0,0,100,100), rect(10,10,715,600)]` → the second; `[]` with setup `rect(480,300,480,300)` → setup; `[]`, nil → nil.
  - `rightOfSettings`: anchor `(200,200,715,600)` → `Point(x: 927, y: 640)`; `leftWhenRightIsFull`: `(700,200,715,600)` → `(448, 640)`; `screenEdgeWhenNeitherFits`: `(100,100,1300,700)` → `(1200, 640)`; `clampsToScreenTop`: `(200,300,715,600)` → `(927, 715)`.
  - `staysOnSecondaryDisplay`: frames `[main, rect(-1920,-180,1920,1080)]`, anchor `(-1500,100,715,600)` → `(-773, 540)`.
  - `offScreenAnchorClamped`: `(5000,5000,100,100)` → `(1200, 715)`; `noAnchorTopRight` → `(1188, 703)`; `noScreens` → `(0, 0)`.
- `HelperTrackerTests` (`@MainActor`; `setupFrame = rect(480,300,480,300)`; Settings bounds `rect(200,75,715,600)`):
  - `showsBesideSetupWindowFirst` (finder `.closed`) → `shown == [Point(x: 972, y: 440)]`.
  - `movesBesideSettingsWhenItOpens` → finder `.open([bounds])`, `track(current: .screenRecording, …)` → `moves == [Point(x: 927, y: 665)]`; a second identical `track` adds no move.
  - `waitsForSettingsToOpen` (finder stays `.closed`, three `track`s) → `closeCount == 0`.
  - `closesWhenSettingsCloses` (`.open`, then `.closed`) → `closeCount == 1`.
  - `closesWhenStepChanges` (`track(current: .reopen, …)`) → `closeCount == 1`.
  - `closeButtonForgetsHelper` (`pressClose()`, then `.open([bounds])` and `track`) → no move, `closeCount == 0`.
  - `hideClosesOnce` (two `hide()`) → `closeCount == 1`.
- [ ] **Step 2: Run to verify failure** — focused run `--filter "HelperPlacementTests|HelperTrackerTests|SettingsWindowTests"`.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run to verify pass.**
- [ ] **Step 5: Commit** — `feat: place and track the drag helper`

### Task 5: Setup coordinator — opening and choices

> Task 11b removed this task's request path: `PermissionRequesting`, `SetupDependencies.requests`, `FakeSetupSystem`'s request call and `SetupSystemCall.request`, and the `requests.request(kind)` step of `.openSettings`. Below, `PermissionRequesting` stays, marked removed; the rest shows the shipped flow. Since then **Open System Settings** opens the page and shows the drag helper, and records the permission in the persisted `awaiting` set; once the grant is in effect, the window announces it (the grant notice). `openSettingsAsksThenOpens` became `openSettingsOnlyOpens`.

**Files:**
- Modify: `Sources/CasementAppCore/SetupSeams.swift`
- Create: `Sources/CasementAppCore/SetupCoordinator.swift`; `Tests/CasementTestSupport/FakeSetupSystem.swift`, `FakeSetupMemory.swift`, `FakeRelauncher.swift`, `FakeSetupWindow.swift`
- Test: `Tests/CasementAppCoreTests/SetupRig.swift`, `SetupCoordinatorTests.swift`

**Interfaces:**
- Consumes: Tasks 1–4.
- Produces (`public`, documented):
  - `protocol PermissionRequesting: Sendable { func request(_ kind: PermissionKind) }` — asks macOS, which normally adds Casement to that list, switched off. (Removed in Task 11b.)
  - `protocol SettingsOpening: Sendable { func open(_ pane: SettingsPane) }`
  - `enum RemoteLoginCheck { static let host = "127.0.0.1"; static let port: UInt16 = 22; static let timeout: Duration = .seconds(1) }`; `protocol RemoteLoginProbing: Sendable { func probe() async -> RemoteLoginProbe }` — `.accepted` only when a TCP connection to `host:port` completes within `timeout`.
  - `protocol SetupMemory: Sendable { func load() -> SetupRecord; func save(_ record: SetupRecord) }`
  - `@MainActor protocol AppRelaunching { func spawn(_ command: [String]) throws; func quit() }`
  - `enum SetupWindowEvent: Equatable, Sendable { case chose(SetupAction), closed /* by the person */ }`
  - `@MainActor protocol SetupWindowShowing { var frame: Rect? { get }; func present(_ page: SetupPage, focus: SetupFocus, events: @escaping @MainActor (SetupWindowEvent) -> Void); func update(_ page: SetupPage); func close() }` — `present` shows the page and orders the window front per `focus`; `update` changes content only; `close()` sends no `.closed`.
  - `struct SetupDependencies { permissions: any PermissionReading; settings: any SettingsOpening; settingsWindows: any SettingsWindowFinding; remoteLogin: any RemoteLoginProbing; memory: any SetupMemory; relauncher: any AppRelaunching; window: any SetupWindowShowing; helper: any DragHelperShowing; sleeper: any PollSleeper; host: HostFacts; input: InputSupport }` + public memberwise init in this order.
  - `@MainActor final class SetupCoordinator { init(dependencies: SetupDependencies) /* loads the record */; func launched() async; func openFromMenu() async; func requestNeeded(_ kind: PermissionKind) async; func menuOpened() async }`
- Test support (`public`): `final class FakeSetupSystem: SettingsOpening, RemoteLoginProbing { init(probes: [RemoteLoginProbe] = [.notAccepted] /* last repeats */); calls: [SetupSystemCall] }` with `enum SetupSystemCall: Equatable, Sendable { case open(SettingsPane), probe }`; `final class FakeSetupMemory: SetupMemory { init(_ record: SetupRecord = .fresh); saved: [SetupRecord] }`; `@MainActor final class FakeRelauncher: AppRelaunching { init(_ mode: Mode = .succeeds) /* .succeeds, .fails */; spawned: [[String]]; quitCount: Int }`; `@MainActor final class FakeSetupWindow: SetupWindowShowing { init(frame: Rect?); presented: [Presentation] /* Equatable { page, focus } */; updates: [SetupPage]; closeCount: Int; frame: Rect?; func send(_ event: SetupWindowEvent) }`.

Behaviour (private state: `record`, `last: PermissionSnapshot?`, `history = .grantedThroughout`, `remoteLogin = .unknown`, `settingsOpened`, `shown: SetupStep?` (nil = closed), the last page, a `HelperTracker`, and whether a relaunch was spawned):
- Every read of the permissions sets `last` and folds Screen Recording into `history`. `requestNeeded(.screenRecording)` also sets `history = .missingThisRun`.
- Every entry point names its trigger, applies `SetupRules.record(_:after:input:)` (save if changed), reads, and opens with `SetupRules.focus(for:permissions:record:input:)`; nil means don't open. `launched()` → `.launch`; `openFromMenu()` → `.menu`; `requestNeeded(k)` → `.request(k)`; `menuOpened()` → `.revoked`, used only when `SetupRules.revoked(from: last, to: now, …)` names a kind (`last` nil means no revocation).
- Opening: already shown → `present(page, focus)` and nothing else. Otherwise probe first if `needsProbe`; if another open won meanwhile, present and stop; else set `progress = .inProgress`, save, present.
- Redraw after any change: if the page changed, `present(page, .front)` when `page.current` differs from `shown`, else `update(page)`; then, changed or not, always `tracker.track(current:setupFrame:)`.
- Actions: `.openSettings(pane)` — for `pane.permission == .accessibility` with input `.unavailable`, do nothing; otherwise `settings.open(pane)`, never asking macOS for the permission (its own alert would cover the window); for a permission's pane, also insert the kind into `settingsOpened` and the record's persisted `awaiting` set (saved), and `tracker.show(for: kind.step, setupFrame: window.frame)`; once that grant is in effect, the window announces it (the grant notice, Task 11b); `.sharing` only opens. `.reopen` — `RelaunchPlan.command(…)` nil → nothing; `spawn` throws → stay; else mark the relaunch spawned and `quit()` (progress stays `.inProgress`). Once a relaunch is spawned, every later window event is ignored, so a close during termination can't record `.idle`. `.notNow` / `.skip` — insert `.accessibility` / `.remoteLogin` into `deferred`, save. `.done` — `window.close()`, then finish. Event `.closed` — finish. Finish: `shown = nil`, hide the helper, `progress = .idle`, save.

- [ ] **Step 1: Write the failing tests** (`@MainActor`, `.timeLimit(.minutes(1))`; `SetupRig(screenRecording:accessibility:input:record:probes:bundlePath:relaunch:)` builds the coordinator over `FakePermissions`, `FakeSetupSystem`, `FakeSettingsWindows(.closed)`, `FakeSetupMemory`, `FakeRelauncher`, `FakeSetupWindow(frame: rect(480,300,480,300))`, `FakeDragHelper(layout: AppCoreFixtures.layout)`, `FakePollSleeper(.stepped)` and `AppCoreFixtures.host`; defaults: everything granted, input `.unavailable`, `.fresh`, probes `[.notAccepted]`. Under those defaults the window stays closed at launch: a test that opens it at launch says Screen Recording `.denied`; one that needs it open with Screen Recording granted calls `openFromMenu()` first)
- Launch: `launchOpensInFront` (Screen Recording denied) → `presented.map(\.focus) == [.front]`, `.current == .screenRecording`, `memory.saved.last?.progress == .inProgress`; `launchStaysClosedWhenGranted` → `presented == []`, `system.calls == []`; `launchResumesUnfinishedSetup` (progress `.inProgress`, all granted) → `[.front]`, `.current == .remoteLogin`; `launchAccessibility` (arguments: input `.unavailable` → closed; `.available` → open; `.available` with deferred `[.accessibility]` → closed; Screen Recording granted, accessibility denied); `firstPageWaitsForProbe` (Screen Recording denied, probes `[.accepted]`) → first page's Remote Login row is `.done`.
- Menu and requests: `menuOpensFocusedAndClearsChoices` (deferred both) → `[.focused]`, `saved.last?.deferred == []`; `requestOpensInFront` → `[.front]`; `requestForAccessibilityClearsNotNow` (input `.available`, deferred both) → `saved.last?.deferred == [.remoteLogin]`; `accessibilityRequestIgnoredWithoutInput` (input `.unavailable`, deferred both, `requestNeeded(.accessibility)`) → `presented == []`, `memory.saved == []`; `requestWhileOpenBringsToFront` (Screen Recording denied, open at launch, then `requestNeeded(.screenRecording)`) → focuses `[.front, .front]`, one `.probe` in `system.calls`, `memory.saved.count` unchanged by the request; `refusedRequestMeansReopen` (Screen Recording granted throughout, `requestNeeded(.screenRecording)`) → `.current == .reopen`.
- Revocation: `menuOpenedRaisesOnRevoke` (granted at launch, then `set(.screenRecording, .denied)`, `menuOpened()`) → `[.front]`; `menuOpenedDoesNotNag` (denied at launch, `send(.closed)`, `menuOpened()`) → one presentation only; `declinedAccessibilityRevokeIgnored` (input `.available`, deferred `[.accessibility]`, accessibility granted then denied) → `presented == []`.
- Actions: `openSettingsOnlyOpens` → `system.calls == [.probe, .open(.screenRecording)]`; `openSettingsOffersReopen` → `updates.last?.panel.detail == "Turned it on? Reopen Casement to use it."`; `openSettingsShowsHelper` → `helper.shown == [Point(x: 972, y: 440)]`; `sharingPaneNeitherAsksNorHelps` → `system.calls == [.probe, .open(.sharing)]`, `helper.shown == []`; `neverAsksForAccessibilityWithoutInput` (`send(.chose(.openSettings(.accessibility)))` after launch, menu and a request) → no `.open(.accessibility)`, `helper.shown == []`, nothing awaited; `notNowRemembered` (input `.available`, accessibility denied, `send(.chose(.notNow))`) → `saved.last?.deferred == [.accessibility]`, `.current == .remoteLogin`, last focus `.front`; `notNowClosesHelper` (same, after `.openSettings(.accessibility)`) → `helper.closeCount == 1`; `skipRemembered` (`send(.chose(.skip))`) → `saved.last?.deferred == [.remoteLogin]`, `.current == .done`; `doneClosesAndForgets` → `window.closeCount == 1`, `saved.last?.progress == .idle`; `closedByPersonForgets` → `window.closeCount == 0`, `.idle`.
- Reopen: `reopenSpawnsThenQuits` → `spawned == [RelaunchPlan.command(processID: 4321, bundlePath: "/Users/v/Applications/Casement.app")]` (unwrapped with `#require`), `quitCount == 1`, `saved.last?.progress == .inProgress`; `reopenThenCloseKeepsProgress` (successful reopen, then `send(.closed)`) → `saved.last?.progress == .inProgress`, no save after the reopen; `reopenFailureKeepsRunning` (`.fails`) → `quitCount == 0`; `reopenOutsideBundleDoesNothing` (`bundlePath: "/Users/v/dev/.build/debug"`) → `spawned == []`, `quitCount == 0`.
- [ ] **Step 2: Run to verify failure** — focused run `--filter SetupCoordinatorTests`.
- [ ] **Step 3: Implement.** Keep `SetupCoordinator.swift` under 400 lines and each type body under 250: actions go in a `private` extension in the same file.
- [ ] **Step 4: Run to verify pass**, then `scripts/test.sh` (CasementAppCore ≥ 95%).
- [ ] **Step 5: Commit** — `feat: coordinate the setup window`

### Task 6: Setup coordinator — polling while open

**Files:**
- Modify: `Sources/CasementAppCore/SetupCoordinator.swift`
- Test: `Tests/CasementAppCoreTests/SetupCoordinatorPollingTests.swift`

**Interfaces:**
- Consumes: Task 5 (`SetupRig`, fakes), `FakePollSleeper` (`.stepped`: `advance()`, `waitForPark()`; `.never`: `waitForCancellations(_:)`).
- Produces: `static let pollInterval: Duration = .seconds(1)` on `SetupCoordinator` (`internal`; tests read it through `@testable`). A successful first open starts one poll task (none if one runs); finish cancels it. Each tick: sleep `pollInterval` (a throw ends the loop); read the permissions; probe if `needsProbe`; if the window closed during the probe, stop; redraw (which tracks the helper).

- [ ] **Step 1: Write the failing tests** (`@MainActor`, `.timeLimit(.minutes(1))`; each tick = `sleeper.advance()` then `await sleeper.waitForPark()`; every test opens the window at launch with Screen Recording `.denied` unless it says otherwise)
- `pollsEverySecond` (launch, two ticks) → `sleeper.recorded == [.seconds(1), .seconds(1), .seconds(1)]`.
- `grantTicksOffOnNextPoll` (denied at launch, `set(.screenRecording, .granted)`, tick) → `presented.last?.focus == .front` and `presented.last?.page.current == .reopen`.
- `unchangedPageNotRedrawn` (tick, nothing changed) → `presented.count` and `updates.count` unchanged.
- `rowChangeUpdatesInPlace` (probes `[.notAccepted, .accepted]`, Screen Recording denied, tick) → `updates.last` has `(.remoteLogin, .done)`, `presented.count == 1`.
- `accessibilityTicksOffLive` (input `.available`, granted Screen Recording, accessibility denied → granted, tick) → `.current == .remoteLogin`.
- `remoteLoginProbedUntilOn` (probes `[.notAccepted, .notAccepted, .accepted]`, three ticks) → three `.probe` calls; `skippedRemoteLoginNotProbed` (deferred `[.remoteLogin]`, two ticks) → none.
- `revokeWhileOpenShowsStepAgain` (granted, `openFromMenu()`, denied, tick) → last presentation `.front` with `.current == .screenRecording`.
- `helperFollowsSettings` (`.openSettings(.screenRecording)`, finder `.open([rect(200,75,715,600)])`, tick with an unchanged page) → `helper.moves == [Point(x: 927, y: 665)]`; `helperClosesOnGrant` (then granted, tick) → `helper.closeCount == 1`.
- `pollingStopsOnDone` (`FakePollSleeper(.never)`, launch, `send(.chose(.done))`) → `await sleeper.waitForCancellations(1)`, `sleeper.recorded.count == 1`.
- [ ] **Step 2: Run to verify failure** — focused run `--filter SetupCoordinatorPollingTests`.
- [ ] **Step 3: Implement** the poll task (`[weak self]`, strong only during a tick) in a second `private` extension.
- [ ] **Step 4: Run to verify pass**, then `scripts/test.sh`.
- [ ] **Step 5: Commit** — `feat: poll permissions while setup is open`

### Task 7: Sessions report missing permissions

**Files:**
- Modify: `Sources/CasementAppCore/SessionEvent.swift`, `SessionReplies.swift`, `AppSession.swift` (`reply(_:)` only)
- Create: `Sources/CasementAppCore/SessionEventRelay.swift`; `Tests/CasementAppCoreTests/SessionEventRelayTests.swift`, `SessionRepliesTests.swift`
- Test (modify): `Tests/CasementAppCoreTests/SessionEventTests.swift`, `AppSessionTests.swift`

**Interfaces:**
- Consumes: `PermissionKind` (Task 1).
- Produces:
  - `SessionEvent.permissionMissing(PermissionKind)` (`public` case), description `"permission missing: <rawValue>"`. This is the contract event: slice 2 records `.permissionMissing(.accessibility)` for input refusals and has no event of its own.
  - `SessionReplies.missingPermission(in reply: ErrorReply) -> PermissionKind?` (`internal`): `permissionMissing` → `.screenRecording`, anything else nil.
  - `AppSession.reply(_:)` (stays `private`): for `.error(r)` where `missingPermission(in: r)` names a kind, records `.permissionMissing(kind)` before sending. Every permission refusal (preflight, catalog `-3801`, reader, capture) already passes through it.
  - `public struct SessionEventRelay: SessionLog { init(log: any SessionLog, onPermissionMissing: @escaping @Sendable (PermissionKind) -> Void); func record(_ event: SessionEvent) }` — forwards every event to `log`, then calls `onPermissionMissing` for `.permissionMissing`.

- [ ] **Step 1: Write the failing tests**
- `SessionEventTests.descriptions`: rows `(.permissionMissing(.screenRecording), "permission missing: screenRecording")` and `(.permissionMissing(.accessibility), "permission missing: accessibility")`.
- `SessionRepliesTests.missingPermission` (`@testable`): `SessionReplies.permissionMissing` → `.screenRecording`; `remoteViewingOff`, `unsupported`, `ErrorReply(code: .permissionMissing, message: "other")` → nil.
- `AppSessionTests.missingPermissionReported` (arguments: list with Screen Recording denied; show with it denied; list with catalog `.permissionMissing`; show with capture `.permissionMissing`) → `rig.log.events.filter { $0 == .permissionMissing(.screenRecording) }.count == 1`; `otherErrorsNotReported` (show of window 99; list with catalog `.failed`) → no `.permissionMissing` event. Existing assertions on whole log lists along those paths gain the event deliberately.
- `SessionEventRelayTests`: `forwardsEveryEvent` (`.started`, `.permissionMissing(.screenRecording)`, `.ended(.peerClosed)` → `RecordingLog.events` equal, in order); `raisesSetupOnlyForMissing` (those three plus `.permissionMissing(.accessibility)`) → the closure saw `[.screenRecording, .accessibility]`.
- [ ] **Step 2: Run to verify failure** — focused run `--filter "SessionEventTests|SessionRepliesTests|AppSessionTests|SessionEventRelayTests"`.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run to verify pass**, then `scripts/test.sh`.
- [ ] **Step 5: Commit and open PR 1** — `feat: report missing permissions to setup`. Body: CAS-25; gated logic only, no visible change; links the cross-branch contract (Coordination section) and says whether this PR or slice 2's PR 3 flips `InputSupport.current` (whichever lands last).

---

## PR 2 — `feat/permission-setup-window`

### Task 8: App icon

**Files:**
- Modify: `scripts/build_app.py`, `scripts/test_build_app.py`

**Interfaces:**
- Produces (module level, following the script's style):
  - `ICON_SOURCE = ROOT / "docs" / "assets" / "logo-1024.png"`; `ICON_NAME = "AppIcon"`; `ICON_SIZES = (16, 32, 128, 256, 512)`.
  - `iconset_entries()` → `[(f"icon_{s}x{s}.png", s), (f"icon_{s}x{s}@2x.png", 2 * s)]` for each size, in order (10 pairs, the standard iconset).
  - `make_icon(run, source, app) -> Path` — creates `app / "Contents" / "Resources"` (`assemble` makes only `MacOS` and `Helpers`); makes a fresh `app.parent / "AppIcon.iconset"` (a stale one is removed first); runs `["sips", "-s", "format", "png", "-z", str(n), str(n), str(source), "--out", str(iconset / name)]` per entry, then `["iconutil", "--convert", "icns", "--output", str(app / "Contents" / "Resources" / "AppIcon.icns"), str(iconset)]`; removes the iconset in a `finally`; returns the `.icns` path. Both tools are macOS built-ins and run through `runner` (scrubbed environment, checked, timed).
  - `info_plist(version)` gains `"CFBundleIconFile": "AppIcon"`.
  - `_make_app` runs `make_icon(run, ICON_SOURCE, app)` in its own `_step("icon")` between `assemble` and `sign`, so the signature seals the icon. Signing is otherwise unchanged.

- [ ] **Step 1: Write the failing tests** (`unittest`, `FakeRunner`, temp dirs, as the existing tests do; no tool runs)
- `InfoPlistTests.test_info_plist_exact` gains `"CFBundleIconFile": "AppIcon"`.
- `IconTests(TempDirTestCase)`: `test_iconset_entries` — the 10 pairs exactly, from `("icon_16x16.png", 16)` to `("icon_512x512@2x.png", 1024)`; `test_icon_commands_exact` — `make_icon(fake, src, tmp/"out"/"Casement.app")` records the 10 `sips` commands in entry order, then the `iconutil` command, exactly; `test_returns_icns_path` → `tmp/out/Casement.app/Contents/Resources/AppIcon.icns`; `test_creates_resources_directory` — after `make_icon` on a freshly assembled bundle, `Contents/Resources` is a directory; `test_iconset_removed` — no `tmp/out/AppIcon.iconset` afterwards, also when `FakeRunner(exit_codes={"iconutil": 1})` makes it raise `CalledProcessError`; `test_icon_source_is_1024_png` — the real `ICON_SOURCE` starts with `b"\x89PNG\r\n\x1a\n"` and its IHDR width and height (bytes 16–23, big-endian) are 1024 and 1024.
- `MainTests.test_icon_made_before_signing` — in `fake.commands()`, the `iconutil` command comes before the first `codesign` command.
- [ ] **Step 2: Run to verify failure** — `python3 -I -m unittest discover -s scripts -p test_build_app.py` → `AttributeError: module 'build_app' has no attribute 'iconset_entries'`.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run to verify pass**, then `scripts/test.sh`.
- [ ] **Step 5: Verify the bundle** — `python3 -I scripts/build_app.py` succeeds (its sign step runs `codesign --verify --strict` against both requirements); `plutil -extract CFBundleIconFile raw build/Casement.app/Contents/Info.plist` → `AppIcon`; `file build/Casement.app/Contents/Resources/AppIcon.icns` → `Mac OS X icon`; `iconutil --convert iconset --output <scratch>/check.iconset build/Casement.app/Contents/Resources/AppIcon.icns` yields 10 files; `codesign --verify --strict --verbose=2 build/Casement.app` → valid; `codesign -d --entitlements - build/Casement.app` prints none; no `build/AppIcon.iconset` remains.
- [ ] **Step 6: Commit** — `feat: give Casement.app its icon`

### Task 9: System adapters

**Files:**
- Create in `Sources/CasementMac/`: `MacPermissionRequests.swift`, `WorkspaceSettingsOpener.swift`, `SettingsWindowFinder.swift`, `NetworkRemoteLoginProbe.swift`, `DefaultsSetupMemory.swift`, `MacHostFacts.swift`, `ProcessRelauncher.swift`

**Interfaces:**
- Consumes: the seams of Tasks 4–5; `Rect(_: CGRect)`.
- Produces (`public`, ungated, each with a `public init()` unless stated):
  - `MacPermissionRequests: PermissionRequesting` (removed with its seam in Task 11b) — `.screenRecording` → `CGRequestScreenCaptureAccess()`; `.accessibility` → `AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)` (the documented value of `kAXTrustedCheckOptionPrompt`, which Swift 6 imports as a mutable global and rejects).
  - `WorkspaceSettingsOpener: SettingsOpening` — `URL(string: pane.address)` → `NSWorkspace.shared.open(_:)`.
  - `SettingsWindowFinder: SettingsWindowFinding` — PID of the first `NSRunningApplication` with `SettingsWindow.appBundleID` (or nil), and every `CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)` entry read raw as `WindowListEntry` (`kCGWindowOwnerPID`, `kCGWindowLayer`, `kCGWindowBounds` via `CGRect(dictionaryRepresentation:)`); returns `SettingsWindow.from(entries, settingsPID:)`. Bounds and owner PID need no Screen Recording.
  - `NetworkRemoteLoginProbe: RemoteLoginProbing` — `NWConnection(host: RemoteLoginCheck.host, port: RemoteLoginCheck.port, using: .tcp)` on its own serial queue; each `NWConnection.State` is translated case for case to `ProbeConnectionState`, and `RemoteLoginCheck.timeout` to `.timedOut`; the first non-nil `RemoteLoginProbe(connection:)` is the answer. Translate each state as it arrives and resume on the first non-nil answer, so a refused connection (`ECONNREFUSED`, which arrives as `.waiting` or `.failed`) answers at once rather than after the timeout, keeping the poll near 1 s. Plumbing only: resume exactly once (continuation in a `Mutex`), then cancel the connection.
  - `DefaultsSetupMemory: SetupMemory` — `UserDefaults.standard` read in each call; `load` = `SetupRecord(storedDeferred: <array for "SetupDeferredSteps" or []>, storedProgress: <string for "SetupProgress">)`; `save` writes `storedDeferred` and `storedProgress` under those keys.
  - `enum MacHostFacts { static func read() -> HostFacts }` — `NSUserName()`, `SCDynamicStoreCopyLocalHostName(nil) as String?`, `NSHomeDirectory()`, `Bundle.main.bundlePath`, `ProcessInfo.processInfo.processIdentifier`.
  - `@MainActor ProcessRelauncher: AppRelaunching` — `spawn`: `Process` with `executableURL` = first element, `arguments` = the rest, standard input, output and error `FileHandle.nullDevice`, `try run()`, no wait; when the spawn throws, log the error's NSError domain and code only (or an adapter enum case) through `os.Logger` (never `localizedDescription`, which can carry the bundle path or the user name), then rethrow; `quit()` → `NSApp.terminate(nil)`.

- [ ] **Step 1: Implement** the seven adapters. No branching beyond the translations above; every decision they need lives in Tasks 3 and 4.
- [ ] **Step 2: Verify** — `env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" LANG=en_US.UTF-8 swift build` (no warnings); `scripts/test.sh` green.
- [ ] **Step 3: Commit** — `feat: add macOS adapters for setup`

### Task 10: Setup window and drag helper panel

**Files:**
- Create: `Sources/CasementMac/SetupWindowController.swift`, `DragHelperPanel.swift`

**Interfaces:**
- Consumes: `SetupWindowShowing`, `DragHelperShowing`, `SetupPage`, `SetupText`, `ScreenLayout`.
- Produces (`public`, `@MainActor`, ungated):
  - `final class SetupWindowController: NSObject, NSWindowDelegate, SetupWindowShowing { init() }` — a titled, closable `NSWindow` (`SetupText.windowTitle`, `isReleasedWhenClosed = false`, `collectionBehavior = [.moveToActiveSpace]`, centred on first show). Content rebuilt from the page: one line per row (mark, bold title, secondary reason), then the panel's message, its detail as a selectable wrapping label (so the connect commands can be copied), and one button per `SetupButton`; buttons are a private `NSButton` subclass whose `acceptsFirstMouse(for:)` is true. `present`: `.front` → `orderFrontRegardless()` only; `.focused` → `NSApp.activate()` then `makeKeyAndOrderFront(nil)`. `windowWillClose` sends `.closed` unless `close()` started it. `frame` is the visible window's frame as `Rect` in AppKit space (bottom-left, y up; the doc comment says so), else nil.
  - `final class DragHelperPanel: NSObject, NSWindowDelegate, DragHelperShowing { init(bundleURL: URL) }` — `NSPanel` with `[.titled, .closable, .utilityWindow, .nonactivatingPanel]`, title `SetupText.helperTitle`, `level = .floating`, `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]`, `hidesOnDeactivate = false`, `becomesKeyOnlyIfNeeded = true`. Content: a private icon view (`NSWorkspace.shared.icon(forFile:)` of the bundle; `acceptsFirstMouse` true; `NSDraggingSource` that drags `bundleURL as NSURL` with `.copy`) and `SetupText.helperMessage`. `show(at:onClose:)` sets the origin (AppKit space) and `orderFrontRegardless()`; `layout()` = `ScreenLayout(primaryHeight: NSScreen.screens.first?.frame.height ?? 0, visibleFrames: NSScreen.screens.map { Rect($0.visibleFrame) })`. With Task 8, the bundle's icon is Casement's own.
  - The setup window shows the app's icon (`NSApp.applicationIconImage`, 64 points) above the rows.

- [ ] **Step 1: Implement** both classes; no decision beyond rendering and ordering.
- [ ] **Step 2: Verify** — `env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" LANG=en_US.UTF-8 swift build`; `scripts/test.sh`.
- [ ] **Step 3: Commit** — `feat: add setup window and drag helper`

### Task 11: Menu, CLI wording and wiring

**Files:**
- Modify: `Sources/CasementAppCore/MenuText.swift`, `SessionReplies.swift`; `Sources/CasementCLI/LaunchPlan.swift`; `Sources/CasementMac/StatusMenu.swift`, `ScreenRecordingPermission.swift` (remove `requestIfNeeded()`; its doc says it reads both permissions and asks for neither); `Sources/CasementApp/AppDelegate.swift`; `README.md`
- Test: `Tests/CasementAppCoreTests/MenuTextTests.swift`, `AppSessionTests.swift`; `Tests/CasementCLITests/LaunchPlanTests.swift`

**Interfaces:**
- Consumes: everything above.
- Produces:
  - `MenuText.statusLines(shareCount: Int) -> [String]` (the `screenRecording:` parameter and "Screen Recording not granted" go); `public static let setUpTitle = "Set Up Casement…"`; `public static func permissionsLine(screenRecording: Permission, accessibility: Permission, input: InputSupport) -> MenuLine`; `public struct MenuLine: Equatable, Sendable { title: String; role: MenuLineRole; public init(title:role:) }` (the explicit init lets `MenuTextTests`, which don't use `@testable`, build expected values); `public enum MenuLineRole: Equatable, Sendable { case inform, opensSetup }`.
  - `SessionReplies.permissionMissing.message` = `"Casement.app doesn't have Screen Recording permission. Its setup window is waiting on the Mac's screen."` (the contract's refusal text; if slice 2 is already in, `SessionReplies.accessibilityMissing` takes its contract text in the same commit, and tests compare with the constants).
  - `StatusMenu.init(permissions: any PermissionReading, input: InputSupport, onSetUp: @escaping @MainActor () -> Void, onOpen: @escaping @MainActor () -> Void)` — redraw adds the permissions line after the status lines (enabled with `onSetUp` as its action only for `.opensSetup`) and "Set Up Casement…" (always enabled, `onSetUp`) above Quit; `menuNeedsUpdate` calls `onOpen()`, then redraws.
  - `LaunchPlan.commands(resolvedExecutable:)` (a deliberate CLI change, departing from the design's "the CLI needs no change": plain `open` activates the app and would take focus): both commands open in the background, `/usr/bin/open -g <bundle>` and `/usr/bin/open -g -b org.vinnyt.casement`, so an app started by the CLI never activates (`-g` a named constant).
  - `AppDelegate`: a lazily built `SetupCoordinator` over the Task 9–10 adapters, `ScreenRecordingPermission()`, `ClockSleeper()`, `MacHostFacts.read()` and `InputSupport.current`; the menu's `onSetUp` → `Task { await setup.openFromMenu() }`, `onOpen` → `Task { await setup.menuOpened() }`; `SessionDependencies.log` = `SessionEventRelay(log: OSLogSessionLog(), onPermissionMissing: { [weak self] kind in Task { @MainActor in await self?.setup.requestNeeded(kind) } })`; in `claimed(_:)` the `requestIfNeeded()` call and its comment become `Task { await setup.launched() }` (a second copy still quits before this). The coordinator, its window and its panel are built only after the socket claim: the relay captures the delegate weakly and touches the lazy `setup` only when a refusal arrives, so a second copy that quits at once never builds them.
  - README "Permissions": the first sentence becomes "The first time it runs, Casement.app opens a setup window on the Mac that walks you through each permission: it opens the right page of System Settings, and a small helper beside it holds Casement's icon to drag into the list if Casement isn't there. Screen Recording takes effect once Casement reopens; the window has a button for that. **Set Up Casement…** in the menu opens the window again." The table stays.

- [ ] **Step 1: Write the failing tests**
- `MenuTextTests`: `statusLines` (arguments 0/1/2 as before, new signature); delete `screenRecordingDenied`; `permissionsLine` (arguments): `(.granted, .granted, .unavailable)` → `MenuLine(title: "Permissions: Screen ✓", role: .inform)`; `(.denied, .granted, .unavailable)` → `("Permissions: Screen ✗", .opensSetup)`; `(.granted, .denied, .unavailable)` → `("Permissions: Screen ✓", .inform)`; `(.granted, .granted, .available)` → `("Permissions: Screen ✓  Input ✓", .inform)`; `(.granted, .denied, .available)` → `("Permissions: Screen ✓  Input ✗", .opensSetup)`; `setUpTitle` → `"Set Up Casement…"` (U+2026).
- `AppSessionTests.permissionMissing` constant → the new message (deliberate wording change): the test's literal becomes `SessionReplies.permissionMissing` (`@testable`), per the contract's "constants, never literals".
- `LaunchPlanTests`: both commands carry `-g` (test first; see it fail).
- [ ] **Step 2: Run to verify failure** — focused run `--filter "MenuTextTests|AppSessionTests|LaunchPlanTests"`.
- [ ] **Step 3: Implement** the text, then `StatusMenu`, `AppDelegate`, the removal and the README.
- [ ] **Step 4: Verify** — `scripts/test.sh` green; `python3 -I scripts/build_app.py --install`; `codesign -d --entitlements -` on the app and helper print nothing; `pgrep -x Casement` prints one PID.
- [ ] **Step 5: Commit** — `feat: wire setup into the menu and app`

### Task 11b: No macOS permission alert; announce a grant (owner, live test)

At the live test the owner saw macOS's own "Casement would like to record this computer's screen and audio" alert over the setup window and asked for the System Settings page alone, and for a success message once Casement runs with the grant. These override the earlier design where they conflict.

**Files:**
- Modify: `Sources/CasementAppCore/SetupCoordinator.swift`, `SetupRules.swift`, `SetupSteps.swift`, `SetupText.swift`, `SetupSeams.swift`; `Sources/CasementMac/DefaultsSetupMemory.swift`, `SetupWindowController.swift`, `ScreenRecordingPermission.swift` (doc); `Sources/CasementApp/AppDelegate.swift`
- Delete: `Sources/CasementMac/MacPermissionRequests.swift`
- Test: `Tests/CasementAppCoreTests/SetupCoordinatorTests+Actions.swift`, `SetupCoordinatorTests+Notice.swift` (new), `GrantNoticeTests.swift` (new), `SetupRulesTests.swift`, `SetupTextTests.swift`, `SetupRig.swift`; `Tests/CasementTestSupport/FakeSetupSystem.swift`

**Interfaces:**
- Removes: `PermissionRequesting` and `SetupDependencies.requests` (Task 5); `FakeSetupSystem`'s request call and `SetupSystemCall.request`; `MacPermissionRequests` (Task 9) and its wiring (Task 11).
- `SetupText.helperMessage` = "Drag this icon into the list, then turn Casement on. Already listed? Just turn it on."
- `SetupRecord` gains `public var awaiting: Set<PermissionKind>`; `init(deferred:progress:awaiting:)`; `init(storedDeferred:storedProgress:storedAwaiting:)` (unknown names dropped); `storedAwaiting: [String]` in `PermissionKind` order. `DefaultsSetupMemory` keeps it under `SetupAwaitingGrants`. Every record change keeps the fields it doesn't touch.
- `SetupPage` gains `public let notice: String?` (above the rows). `SetupText.notice(for: Set<PermissionKind>) -> String?`: "✓ Screen Recording is on. Casement can now show your windows." and "✓ Accessibility is on. You can now type and click into windows.", one line each in `PermissionKind` order, nil when empty. `struct GrantNotice { kinds; step: SetupStep?; static let empty; func shown(on:) -> GrantNotice }` in `SetupFacts.notice`: tied to the step it first shows with, empty once another step is current.
- `SetupRules.grantsInEffect(awaiting:screenRecording:accessibility:input:) -> Set<PermissionKind>`: Screen Recording when `.ready`; Accessibility when granted and input `.available`. `SetupTrigger.granted`: focus `.front`, record unchanged.
- `SetupCoordinator`: `.openSettings(pane)` opens the pane (no request); for a permission's pane it also inserts it into `awaiting`, shows the helper, then redraws (every pane redraws). `launched()` and `menuOpened()` announce first: awaited grants in effect leave `awaiting` and become the notice, and the window opens for `.granted`; each poll announces after its probe, then redraws. Any window event ends the notice.
- `SetupWindowController` renders the notice as a bold line between the icon and the rows, each ✓ in system green, accessibility label = the text.

- [x] **Step 1: Tests first** — `openSettingsOnlyOpens` (`system.calls == [.probe, .open(.screenRecording)]`), `openAccessibilitySettings`; `helperText`; stored form, round trip and clearing rules keep `awaiting`; `GrantNoticeTests`; `SetupCoordinatorTests.Notice` (awaiting on open, launch announces in front with nothing missing, above the next step, both at once, Accessibility live, no notice while a reopen is pending, the notice stays with its step and goes on a press, on close and on a step change, menu open announces once).
- [x] **Step 2: Run to verify failure**, each for the expected reason (a `.request` call before `.open`; the old helper text; missing `awaiting`, `GrantNotice`, `grantsInEffect`, `.granted`; nothing announced).
- [x] **Step 3: Implement**; delete the dead request code.
- [x] **Step 4: Verify** — focused suites, then `scripts/test.sh`.
- [x] **Step 5: Commit** in small steps (`feat:`, `refactor:`, `docs:`).

### Task 11c: Confetti on a grant (owner, live test)

After the Reopen showed "✓ Screen Recording is on", the owner asked for confetti. `SetupPage` gains `public let celebrates: Bool`, true only on the page where a grant notice first appears (`GrantNotice.isUnshown`: kinds, not yet tied to a step); the coordinator keeps the page as it stays on screen (`settled`, `celebrates: false`), so a poll or a second showing of the same notice neither redraws nor replays it, and a later grant celebrates again. `SetupWindowController.update` plays `ConfettiBurst` (new, CasementMac) when the page celebrates: a `CAEmitterLayer` in Casement's logo colours along the window's top edge, emission tapering off over 0.5 s, every piece faded out and the layer removed after 1.5 s; no sound, no hit-testing, no focus change; nothing with Reduce Motion on.

- [x] **Tests first** — `GrantNoticeTests.celebrates` (first appearance true, a redraw of the same notice false, no notice false); `SetupCoordinatorTests.Notice` `celebratesOnce`, `laterGrantCelebrates`, `celebratesInPlace`; seen failing (no `celebrates`; then an extra redraw on the next poll).
- [x] **Implement**, then `scripts/test.sh`. Commits `feat: celebrate a grant notice once`, `feat: play confetti for a new grant notice`, `docs: add confetti to the grant notice`.

### Task 11d: The setup window's look, design A2 (owner, 2026-12-01)

The owner found the flow right but the window plain, and chose design A2 from the setup mockups (`.superpowers/sdd/2026-12-01-permission-setup/setup-mockup/index.html`): checklist cards in Casement's teal, finished steps collapsed to one line. The design's "Visuals" section records the key values. No behaviour changes: `.front` never activates, every button acts on the first click, Esc and ⌘W close as the close button, the helper stays a non-activating floating panel on all Spaces dragging the bundle as `.copy`, the confetti plays once per notice and takes no clicks.

**Files:**
- Create: `Sources/CasementAppCore/GrantNotice.swift`, `SetupPage.swift` (pure moves out of `SetupSteps.swift`, which sat at the 400-line limit); `Sources/CasementMac/SetupPalette.swift`, `SetupButtons.swift`, `SetupViews.swift`, `SetupPageView.swift`; `Tests/CasementAppCoreTests/SetupPageTests.swift`
- Modify: `Sources/CasementAppCore/SetupSteps.swift`, `SetupText.swift`; `Sources/CasementMac/SetupWindowController.swift`, `DragHelperPanel.swift`, `ConfettiBurst.swift`
- Test: `SetupPageTests`, `SetupStepsTests`, `SetupTextTests`, `GrantNoticeTests`, `SetupCoordinatorTests+Notice.swift`

**Interfaces (CasementAppCore, gated):**
- `SetupRow` gains `public let number: Int` (from 1; Reopen takes Screen Recording's), `public var symbolName: String` (`checkmark.circle.fill` done, `"\(number).circle.fill"` current, `"\(number).circle"` to do) and `public var caption: String?` (the reason only while to do and non-empty).
- `SetupPage` gains `public let subtitle: String`: `SetupText.subtitle(step:of:)` = "3 quick steps · Step 1 of 3", Reopen not counted, so the count never jumps. `SetupPage.notice` becomes `[GrantLine]` (empty when nothing to announce); `public struct GrantLine { headline; detail; spoken }`: "Screen Recording is on." / "Casement can now show your windows." (the "✓ " goes; the window draws a symbol).
- `public enum ButtonEmphasis { prominent, standard, link }`; `SetupButton` gains `emphasis`: "Not now" and "Skip" are links; of the others the last is prominent, so once System Settings was opened for Screen Recording, Reopen Casement is prominent and Open System Settings standard.
- `SetupPanel` gains `public let commands: [String]`: on Ready, `SetupText.connectCommands(_:)` (the ssh line and the helper's `show Safari` line, each copied whole), with `detail` = "Connect from another computer:"; empty elsewhere. `connectDetail(_:)` goes.
- `SetupText`: `copyTitle` "Copy", `copiedTitle` "Copied", `spokenCopy(of:)` "Copy <command>"; `helperMessage` splits into `helperAction` "Drag this icon into the list, then turn Casement on." and `helperHint` "Already listed? Just turn it on."; `helperIconName` "Casement.app, drag into the list".

**AppKit (CasementMac, ungated, renders only):**
- Window `[.titled, .closable, .fullSizeContentView]`, transparent title bar, title hidden (VoiceOver reads it); content view an `NSVisualEffectView` (`.underWindowBackground`, `.behindWindow`, `.active`) that pages come and go inside, so the confetti plays on it above the page and a redraw doesn't cut the burst.
- Cards are self-drawn rounded views (`CardView`) in dynamic `SetupPalette` colours (A2 light/dark values); SF Symbols with palette colours; the prominent button is a self-drawn teal capsule (it stays teal while the window isn't key; Return presses it when key); links are borderless in the link colour; Copy buttons copy to `NSPasteboard` and read "Copied" for 1.5 s, at a fixed width; commands are selectable monospaced labels wrapping at any character.
- Drag helper: `.fullSizeContentView`, transparent title bar, translucent backdrop; the icon in a dashed teal ring, lifting 2 points with a shadow under the pointer.
- `ConfettiBurst`: the logo's teal (`#3FB8AF`) joins the colours; the CGContext's bits per component and row length are named.
- Polish (review): VoiceOver reads a one-line row as one element (`SetupText.spokenRow(_:)`, tested) and hears "Copied" after a copy; the Copy title's restore checks for cancellation; single-line labels truncate at the tail (a row's caption before its name); the prominent button fades while disabled; one `HexColor` helper serves the palette and the confetti.

- [x] **Tests first** for every gated change, each seen failing for its reason (missing `number`, `subtitle`, `symbolName`, `caption`; missing `emphasis`; `GrantLine` not found; missing `commands`; missing helper strings).
- [x] **Implement**; scrubbed `swift build` clean; `scripts/test.sh`. Commits: `refactor: move GrantNotice to its own file`, `refactor: move the setup page model to its file`, `feat: number the setup steps and count them`, `feat: give each setup button an emphasis`, `feat: split the grant notice into two lines`, `feat: list the Ready commands to copy`, `feat: split the drag helper's text`, `feat: rebuild the setup window as checklist cards`, `feat: restyle the drag helper as a card`, `feat: add the logo's teal to the confetti`, `refactor: name the confetti bitmap values`, `docs: record the setup window's A2 look`.

### Task 12: Owner acceptance at the Mac (or over Screen Sharing)

**Files:**
- Modify: `docs/superpowers/specs/2026-12-01-permission-setup-design.md` — one sentence under "Detecting grants" saying what preflight did on macOS 26.6.2, and the System Settings URLs as verified. Also amend "When the window opens": in "When the CLI started the app" (`:172-173`), "so the CLI needs no change" becomes: the CLI launches Casement in the background with `open -g`; in "From the menu" (`:175`), the "Screen Recording not granted" line becomes the "Permissions: Screen ✗" line, which opens it. (These two amendments were made in the PR 2 pre-merge round.)

Controller first: `tccutil reset ScreenCapture org.vinnyt.casement`, `defaults delete org.vinnyt.casement SetupDeferredSteps`, `defaults delete org.vinnyt.casement SetupProgress`, `defaults delete org.vinnyt.casement SetupAwaitingGrants` (missing keys are fine), then `python3 -I scripts/build_app.py --install`. Owner, at the Mac; report what you saw for each:
- [ ] **Fresh grant:** while typing in TextEdit, the setup window appears in front and your typing keeps landing in TextEdit. Cards: Screen Recording current (teal card, ①), then Remote Login and Ready on one line each; the header says "3 quick steps · Step 1 of 3". **Open System Settings** → no macOS alert appears; the Screen & System Audio Recording page opens; the helper floats beside System Settings. Casement isn't in the list: drag the helper's icon into it, or add it with **+** → Casement appears; turn it on → within about a second the step ticks and **Reopen Casement** is current (or, if it doesn't tick, "Turned it on? Reopen Casement to use it." is shown: say which). Reopen → Casement quits and comes back on its own, `pgrep -x Casement` shows one PID, and the window shows the green notice "Screen Recording is on." / "Casement can now show your windows." above the next step, with Screen Recording collapsed to a green check and its name, and the header at "Step 2 of 3" (it stays "of 3" while Reopen shows). The menu says "Permissions: Screen ✓". If macOS offers its own "Quit & Reopen" instead, use it once: the window comes back with the same line. The next button press, or the next step, removes the line; a later relaunch doesn't show it again.
- [ ] **Look (design A2):** compare each state with the mockup in light and dark (System Settings › Appearance): the teal accent and tinted current card, done steps collapsed to one line, steps to do with their reason, one filled teal button per card (it stays teal while the window is behind another app's), "Skip" and "Not now" as teal links, the hidden title with only the close button live, the translucent backdrop. Once System Settings was opened for Screen Recording, **Reopen Casement** is the filled button. With the window key, Return presses the filled button. Nothing is clipped at the bottom on any page.
- [ ] **Confetti:** when "Screen Recording is on." first appears after a Reopen, a short confetti burst falls from the top of the window, once; the next poll, a menu open or a CLI retry doesn't replay it, and clicks on the buttons work during it. With System Settings › Accessibility › Display › Reduce motion on, a grant shows the notice without confetti.
- [ ] **Drag helper:** `tccutil reset ScreenCapture org.vinnyt.casement`, reopen Casement, **Open System Settings** (no macOS alert). Casement isn't in the list: drag the icon from the helper into it → Casement appears. If System Settings refuses the drop (no green +, list unchanged), change the drag's mask in `BundleIconView.draggingSession(_:sourceOperationMaskFor:)` from `.copy` to `.link` and try again; never `.generic` or `.move` (a stray drop on Finder could then move Casement.app). The helper is a translucent card with only a close button, Casement's icon in a dashed teal ring that lifts a little under the pointer. It stays above System Settings, follows it when moved, shows on another Space, closes when System Settings quits, and its close button works.
- [ ] **Remote Login:** turn Remote Login off; **Set Up Casement…** (window takes focus) → Remote Login ●; **Open Sharing Settings** lands on General › Sharing; turn it on → ticks within about a second; no Local Network prompt appears. Turn it off again, **Skip** → hidden; it comes back from **Set Up Casement…**.
- [ ] **Remote trigger without focus:** close the window; turn Screen Recording off for Casement; type in TextEdit; over SSH (another computer, or `ssh localhost` in Terminal) run `~/Applications/Casement.app/Contents/Helpers/casement list` → it prints the new "setup window is waiting" message; the window comes to the front and TextEdit keeps your keystrokes. Repeat the `list` three times quickly → still one window.
- [ ] **CLI start without focus:** quit Casement; type in TextEdit; over SSH run `~/Applications/Casement.app/Contents/Helpers/casement list` → Casement starts in the background and TextEdit keeps focus and your keystrokes.
- [ ] **Keys after Reopen:** right after Reopen brings Casement back, type a few keys → say which app has them. Expected: the app that was active before Reopen, not Casement; the window is in front without focus.
- [ ] **Keys in the window:** open the window from the menu (it takes focus). On Ready, each command's **Copy** puts the whole command on the pasteboard (paste in TextEdit: one line, no stray characters) and reads "Copied" for about 1.5 s without the box changing size; selecting a command and pressing ⌘C copies it too. VoiceOver reads each Copy button as "Copy" and its command, announces "Copied" after a press, and reads each one-line row as one element ("Done: Screen Recording"). ⌘W closes the window as its close button does (a relaunch doesn't reopen it unless something is missing). Open it again; ⌘Q quits Casement.
- [ ] **Reopen reliability:** across the Reopen checks above, Casement comes back every time. If it once doesn't (LaunchServices may not have seen the exit yet), note it; the fix would be a short pause before `open` or `open -n`.
- [ ] **Accessibility (only if `InputSupport.current` is `.available` when PR 2 merges):** `tccutil reset Accessibility org.vinnyt.casement`, reopen → the window has an Accessibility step and the menu an Input ✗ mark; **Not now** hides it and a relaunch doesn't reopen the window for it; over SSH, typing into a `show` brings the window back with the step; granting it ticks within about a second without a reopen, and the green notice "Accessibility is on." / "You can now type and click into windows." shows above the next step.
- [ ] **Icon:** the setup window, the drag helper and Finder (`~/Applications/Casement.app`) show Casement's icon, not the generic app icon.
- [ ] **Menu and Done:** "Permissions: Screen ✗" is clickable and opens the window with focus; with everything on, Ready shows a large green check, "Casement is ready.", and `ssh <you>@<name>.local` and `~/Applications/Casement.app/Contents/Helpers/casement show Safari` in monospaced boxes (the long one wraps inside its box), selectable; **Done** closes it, and a relaunch doesn't reopen it.
- [ ] **Controller:** record results; make the spec edit; commit `docs: record setup acceptance on macOS 26`; open PR 2 (CAS-25). Its body lists each check, states that every macOS 15 path (URLs, grant detection, dropping Casement into an empty list, helper placement) is unverified, and states the switch's value and which PR flipped it.
