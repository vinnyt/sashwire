# Require Finished Setup Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Casement serves nothing over SSH until Screen Recording and
Accessibility are both granted, and every `casement` command says so:
finish setup at the Mac first.

**Architecture:**
- Task 1 is app-side. `AppSession` refuses list, show, the installed-app
  list and launch with `setupNeeded` while `missingSetup()` names a
  permission. Input then stops the share.
- Task 2 is CLI-side and comes after CAS-64 merges. A `.permissionMissing`
  after the first frame opens the picker with the message, and the
  title-row refusal notice is removed. The README and specs change with it.
- The two tasks ship as one pull request.

**Tech Stack:** Swift 6, Swift Testing, the fakes in
`Tests/CasementTestSupport`.

**Spec:** `docs/superpowers/specs/2026-12-03-require-setup-design.md`.

## Global Constraints

- Swift 6 language mode, strict concurrency, `.treatAllWarnings(as: .error)`, macOS 15 minimum, no third-party dependencies.
- Swift Testing only (`@Suite`, `@Test("plain-English behaviour")`, `#expect`, `#require`); never XCTest. Fakes live in `Tests/CasementTestSupport`, never in `Sources/`.
- swift-format strict (100 columns). SwiftLint strict: files ≤ 400 lines, types ≤ 250 lines, function bodies ≤ 50 lines, cyclomatic complexity ≤ 10, identifiers ≥ 3 characters except `id, x, y, i, ok`. No force unwrap, `try!` or IUO. Every public declaration has a `///` comment.
- Coverage ≥ 95% lines for each gated module (CasementCore, CasementCLI, CasementPOSIX, CasementCodeSign, CasementAppCore).
- Focused run: `env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" LANG=en_US.UTF-8 swift test --filter <Suite>`. Full run: `scripts/test.sh`. Never run SwiftPM with the full shell environment; never print the environment; never `--no-verify`; never disable commit signing.
- Logs: `SessionEvent`s only. Never an app name, title, bundle identifier, path or key.
- Agents never install, launch or quit Casement.app.
- Visibility: new declarations are `internal` unless another module uses them. No existing `private` member is widened; a task that needs one stops and asks.
- Named constants for fixed text; enums instead of boolean parameters; early returns; braces always. Conventional Commits ≤ 50 characters, signed.
- **Protocol stays at version 1.** No new message types or error codes.
- **Permissions are read when each request arrives**, through `dependencies.permissions`. A grant or revocation counts from the next request, and no cached value is kept.
- **Fixed text:** `SessionReplies.setupNeeded` (`.permissionMissing`) = `Casement isn't set up on this Mac yet. Finish setup at the Mac first (Casement menu › ` + `MenuText.setUpTitle` + `), then try again.` Tests compare by constant name.

## Review Focus

1. A permission revoked between two requests: the next request must be refused. A permission granted between two requests: the next request must be served, with no restart of the app or the session.
2. Input arriving while setup is unfinished must release every held key and button before the share stops. No event may be posted.
3. The setup window must come forward once per run of refusals, not once per refusal. The picker asks every 2 s, so per-refusal would mean every 2 s.
4. The remote viewing switch being off still wins over setup for `show` and `launch`.
5. Task 2: no exit path leaves the terminal unrestored after the picker opens because of a refusal mid-show.

---

### Task 1: The app refuses every request until setup is finished

**Files:**
- Modify: `Sources/CasementAppCore/AppSession.swift`: gate `listRequest`, `show`, `appsRequest`, `launch`; input while setup is unfinished. The file is 344 lines. If the gate pushes it past 400, move the request gate into a new `Sources/CasementAppCore/SetupGate.swift`.
- Modify: `Sources/CasementAppCore/SessionReplies.swift`: the new `setupNeeded` text; remove `permissionMissing` and `accessibilityMissing` and `missingPermission(in:)` once nothing uses them, and update the comments that describe view-only input.
- Modify: wherever input refusal lives today (`grep -rn accessibilityMissing Sources`): the share is stopped and `setupNeeded` is sent.
- Modify: `Sources/CasementAppCore/SetupText.swift`: `message(of: .accessibility)`.
- Test: the existing `AppSession` and share suites (`grep -rln "setupNeeded\|accessibilityMissing\|permissionMissing" Tests`), and the `SetupText` suite.

**Interfaces:**
- Consumes: `AppSession.missingSetup() -> PermissionKind?` (exists), `noteMissing(_:)` (exists, throttled per run), `MenuText.setUpTitle`.
- Produces: `SessionReplies.setupNeeded` with the new text; every refusal of an unfinished setup uses it. Task 2 relies on that reply's code being `.permissionMissing`.

- [ ] **Step 1: Write the failing tests:**
  1. "every window request is refused until setup is finished": parameterised over `listRequest`, `show`, `appsRequest`, `launch`, and over the missing permissions screenRecording-only, accessibility-only and both. Each reply is `setupNeeded`. Nothing is listed, scanned, captured or opened (the fakes record no calls).
  2. "a finished setup serves every request": both permissions granted; each request is answered as today.
  3. "remote viewing off wins over setup for show and launch".
  4. "a permission granted between requests counts from the next request": refused, then the fake grants, then the same request is served.
  5. "a permission revoked between requests counts from the next request".
  6. "a run of setup refusals brings setup forward once": three refusals, with one `.permissionMissing(kind)` logged, kind = the first missing permission (Screen Recording before Accessibility). After a served request, a new run logs again.
  7. "input while setup is unfinished stops the share": a share holds a key down and a button. Accessibility is revoked, then input arrives. The held key and button are released first, no event is posted, the capture stops, and the reply is `setupNeeded`.
  8. "setupNeeded names the setup menu item": the message contains `MenuText.setUpTitle`.
  9. "the Accessibility step says Casement can't be used without it": exact `SetupText.message(of: .accessibility)`.
- [ ] **Step 2: Run them and see them fail** for the right reason.
- [ ] **Step 3: Implement** the smallest change. Reuse `missingSetup()` and `noteMissing(_:)`. One gate function serves all four requests.
- [ ] **Step 4: Run `scripts/test.sh`.** It must pass with no warnings and coverage ≥ 95%. CLI tests that depended on `accessibilityMissing` or `permissionMissing` texts: update them to `setupNeeded` without changing CLI behaviour (that's Task 2), and say which ones in the report.
- [ ] **Step 5: Commit:** `feat: refuse requests until setup is done`.

### Task 2: The CLI leaves the window and says to finish setup

Dispatched after CAS-64 (`fix/follow-new-window`) merges and this branch is rebased onto it.

**Files:**
- Modify: `Sources/CasementCLI/ShowFlow+Switch.swift`: the `.permissionMissing` branch of `handleServerError(_:_:)`, and `windowError` for a refused hint list.
- Modify: `Sources/CasementCLI/ShownWindow.swift`: remove `notice` and its title-row branch.
- Modify: `README.md`: every line that promises viewing without Accessibility or describes the title-row refusal. Usage says setup at the Mac comes first.
- Modify: `docs/superpowers/specs/2026-12-02-picker-and-launch-design.md` and the slice 2 design's view-only lines: a pointer to the new design.
- Test: the session suites covering `permissionMissing` and `showNotice`.

**Interfaces:**
- Consumes: Task 1's `setupNeeded` (`.permissionMissing`); `leaveWindow`, `openPicker(notice:returnTo:)`; CAS-64's follow wait.
- Produces: nothing new.

- [ ] **Step 1: Write the failing tests:**
  1. "a permission refusal after the first frame opens the picker with the message": hide is sent, and the picker header carries the app's message with no return window; Esc there quits.
  2. "a refused hint list stops the window": `.permissionMissing` answering the hint's list behaves the same way.
  3. "the picker keeps asking while setup is unfinished and lists once it is done".
  4. "a refusal during the follow wait opens the picker with the message" (CAS-64's wait).
  5. "casement list and casement launch print setupNeeded and exit 1"; "casement show refused before its first frame prints it and exits 1".
  6. "the terminal is restored after a refusal mid-show, on every exit".
- [ ] **Step 2: Run them and see them fail.**
- [ ] **Step 3: Implement**, and remove the title-row notice path.
- [ ] **Step 4: Run `scripts/test.sh`.**
- [ ] **Step 5: Update the docs** (README and specs).
- [ ] **Step 6: Commit:** `feat: say to finish setup when refused`.
