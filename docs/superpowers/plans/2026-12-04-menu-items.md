# Menu Bar Items Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Casement's menu gets "Stop all sharing", "Allow remote viewing", "Open at Login" and "Install Command-Line Tool…", and the app keeps the display awake while anything is shared.

**Architecture:**
- The rules live in `CasementAppCore` and are tested with fakes:
  - stopping shares from outside a session;
  - the persisted switch;
  - the power assertion;
  - registering the login item once;
  - planning the tool link;
  - the menu's items.
- `CasementMac` holds thin adapters: UserDefaults, IOKit, `SMAppService`, the file system, `NSAppleScript`, `NSAlert`.
- `CasementApp` wires them up.
- This is PR 1 of the design. Updates (PR 2) have their own plan, `2026-12-04-self-updates.md`.

**Tech Stack:** Swift 6, AppKit, ServiceManagement, IOKit, Swift Testing.

**Spec:** `docs/superpowers/specs/2026-12-04-menu-and-updates-design.md`, Part 1.

## Global Constraints

- Swift 6 language mode, strict concurrency, `.treatAllWarnings(as: .error)`, macOS 15 minimum, no third-party dependencies in this PR.
- Swift Testing only (`@Suite`, `@Test("plain-English behaviour")`, `#expect`, `#require`); never XCTest. Fakes live in `Tests/CasementTestSupport`, never in `Sources/`.
- swift-format strict (100 columns). SwiftLint strict: files ≤ 400 lines, types ≤ 250 lines, function bodies ≤ 50 lines, cyclomatic complexity ≤ 10, identifiers ≥ 3 characters except `id, x, y, i, ok`. No force unwrap, `try!` or IUO. Every public declaration has a `///` comment.
- Coverage ≥ 95% lines for each gated module (CasementCore, CasementCLI, CasementPOSIX, CasementCodeSign, CasementAppCore).
- Focused run: `env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" LANG=en_US.UTF-8 swift test --filter <Suite>`. Full run: `scripts/test.sh`. Never run SwiftPM with the full shell environment; never print the environment; never `--no-verify`; never disable commit signing.
- macOS APIs only behind protocols we own: every new macOS call sits in a `CasementMac` adapter; every decision sits in `CasementAppCore`.
- Logs: `SessionEvent`s only. Never an app name, title, path or key.
- Agents never install, launch or quit Casement.app.
- Visibility: new declarations are `internal` unless another module uses them. No existing `private` member is widened; a task that needs one stops and asks.
- Named constants for fixed text; enums instead of boolean parameters; early returns; braces always. Conventional Commits ≤ 50 characters, signed.
- **Protocol stays at version 1.** No new message types or error codes.
- **Fixed text** (tests compare by constant name):
  - Stop reply: `SessionReplies.stoppedAtMac` = `ErrorReply(code: .internal, message: "Sharing was stopped at the Mac.")`.
  - Menu titles: `Stop all sharing`, `Allow remote viewing`, `Open at Login`, `Install Command-Line Tool…`.
  - Power assertion name: `Casement is sharing a window`.
  - Install messages (title / body):
    - installed: `Command-line tool installed` / `Run casement after you ssh in to this Mac. For one-line commands such as "ssh <this Mac> casement", add this line to ~/.zshenv on this Mac:`, with the copyable line `export PATH="/usr/local/bin:$PATH"` and the buttons `Copy Line` and `OK`;
    - already installed: `The command-line tool is already installed` / `/usr/local/bin/casement points to this copy of Casement.`;
    - Homebrew: `Homebrew installed the command-line tool` / `/opt/homebrew/bin/casement is already there, so Casement left /usr/local/bin alone.`;
    - blocked: `Something else is at /usr/local/bin/casement` / `Casement didn't replace it. Move or delete it, then try again.`;
    - failed: `Casement couldn't install the command-line tool` / `macOS refused to make the link. Try again, or make it yourself: sudo ln -s <helper> /usr/local/bin/casement`, where `<helper>` is the bundle's helper path, quoted as in Task 5's test 3.
  - A cancelled password prompt shows nothing.
- **Defaults keys:** `allowRemoteViewing` (Bool, missing means allowed), `loginItemOffered` (Bool).
- **Paths:** link `/usr/local/bin/casement`; Homebrew's link `/opt/homebrew/bin/casement`; the helper is `Contents/Helpers/casement` inside the running bundle.

## Review Focus

1. Stop all sharing or remote viewing off while a key or button is held: every key and button is released before the stream stops, and nothing is posted after (Task 1, test 3).
2. A share that ended on its own just before Stop all: no reply is sent for it, and a show started after the stop is untouched (Task 1, tests 4 and 5).
3. Remote viewing off and back on: the next show is served with no restart, and the switch survives a relaunch through the store (Task 2, tests 2 and 3).
4. The path at `/usr/local/bin/casement` changes between the check and the password prompt: the commands never overwrite a regular file. A helper path with a space or a quote is quoted correctly (Task 5, tests 2 and 3).
5. The power assertion never leaks or sticks: a failed hold is retried on the next change, 1 → 0 → 1 holds again, and quitting releases it (Task 3).

---

### Task 1: Stop every share from outside its session

**Files:**
- Modify: `Sources/CasementAppCore/ShareRegistry.swift`: each share's stopper; `stopAll(_:)`.
- Modify: `Sources/CasementAppCore/ShareController.swift`: pass the stopper when adding the share.
- Modify: `Sources/CasementAppCore/SessionReplies.swift`: `stoppedAtMac`.
- Modify: `Sources/CasementAppCore/SessionState.swift` only if taking a share by its registry ID needs a new `ShareMatch` case.
- Test: `Tests/CasementAppCoreTests/ShareRegistryTests.swift`, new `Tests/CasementAppCoreTests/AppSessionTests+StopAll.swift`; update every existing `add(…)` caller.

**Interfaces:**
- Produces:
  - `public enum StopReason: Equatable, Sendable { case stoppedAtMac, remoteViewingOff }`.
  - `ShareRegistry.add(appName:windowTitle:sshClient:onStop:) -> UInt64`, where `onStop: @escaping @Sendable (ErrorReply) async -> Void`.
  - `public func stopAll(_ reason: StopReason) async`. It returns once every stopper has finished. `.stoppedAtMac` sends `SessionReplies.stoppedAtMac` and `.remoteViewingOff` sends `SessionReplies.remoteViewingOff`.

- [ ] **Step 1: Write the failing tests:**
  1. "stopAll hands each share's stopper the reason's reply": two adds whose stoppers record replies. `stopAll(.stoppedAtMac)` makes both record `SessionReplies.stoppedAtMac`; a second registry with `.remoteViewingOff` records `SessionReplies.remoteViewingOff`.
  2. "stopAll with nothing shared does nothing", and returns.
  3. "a share stopped from the menu releases its input before the capture stops": a session shows a window and holds a key and a button down. Then `stopAll(.stoppedAtMac)` runs. The poster's releases come before `FakeStream.onStop`, the stream is stopped, the registry is empty, and the session's last sent message is `.error(SessionReplies.stoppedAtMac)`.
  4. "a share that already ended gets nothing from stopAll": the window closes (the existing `.noSuchWindow` path), then `stopAll`. No further message is sent.
  5. "the session can show again after a stop": after `stopAll`, a new `show` is served and registered.
  6. "stopAll stops every session's share": two sessions, one window each; both get the reply and the registry is empty.
- [ ] **Step 2: Run them and see them fail** for the missing API.
- [ ] **Step 3: Implement.** Store each share's stopper next to its `Share`, and run the stoppers outside the actor's state change, so a stopper's own `remove` doesn't race the iteration. The `ShareController` stopper takes the share by its registry ID, never "whichever is shared", so it can't stop a later share of the same session. It stops the share through the existing `stop(_:)` path, which releases input first. It sends the reply only when it took a share.
- [ ] **Step 4: Run `scripts/test.sh`.** It must pass with no warnings and coverage ≥ 95%.
- [ ] **Step 5: Commit:** `feat: stop every share from the menu`.

### Task 2: The "Allow remote viewing" switch

**Files:**
- Modify: `Sources/CasementAppCore/Seams.swift`: `SharingSettingsStore`.
- Create: `Sources/CasementAppCore/SharingSwitch.swift`.
- Create: `Sources/CasementMac/DefaultsSharingSettings.swift`. Delete `Sources/CasementMac/FixedSharingSettings.swift`.
- Modify: `Sources/CasementApp/AppDelegate.swift`: one `DefaultsSharingSettings` shared by the sessions and the switch.
- Modify: `Tests/CasementTestSupport/FakeSettings.swift`: conform to the store, recording each set.
- Test: new `Tests/CasementAppCoreTests/SharingSwitchTests.swift`; one test in `AppSessionTests+Refusals.swift`.

**Interfaces:**
- Consumes: Task 1's `ShareRegistry.stopAll(_:)`.
- Produces:
  - `public protocol SharingSettingsStore: SharingSettings { func setRemoteViewing(_ value: RemoteViewing) }`.
  - `public final class SharingSwitch: Sendable`, built with `init(store: any SharingSettingsStore, registry: ShareRegistry)`. It has `func current() -> RemoteViewing` and `func set(_ value: RemoteViewing) async`. `set` stores the value first; `.disallowed` then runs `registry.stopAll(.remoteViewingOff)`.

- [ ] **Step 1: Write the failing tests:**
  1. "turning remote viewing off stores it and stops every share with the remote viewing reply".
  2. "turning it on stores it and stops nothing".
  3. "a show refused while off is served once it is back on, with no restart": same session, `FakeSettings` flipped between requests.
  4. "current reads the store".
- [ ] **Step 2: Run them and see them fail.**
- [ ] **Step 3: Implement.** `DefaultsSharingSettings` reads the key `allowRemoteViewing` from `UserDefaults.standard`; a missing value means `.allowed`.
- [ ] **Step 4: Run `scripts/test.sh`.**
- [ ] **Step 5: Commit:** `feat: persist the remote viewing switch`.

### Task 3: Keep the display awake while sharing

**Files:**
- Modify: `Sources/CasementAppCore/Seams.swift`: `DisplaySleepBlocking`.
- Create: `Sources/CasementAppCore/AwakeKeeper.swift`.
- Create: `Sources/CasementMac/PowerAssertionBlocker.swift`.
- Modify: `Sources/CasementApp/AppDelegate.swift`: the registry's change task feeds the keeper the share count; `applicationShouldTerminate` stops the keeper.
- Create: `Tests/CasementTestSupport/FakeSleepBlocker.swift`.
- Test: new `Tests/CasementAppCoreTests/AwakeKeeperTests.swift`.

**Interfaces:**
- Produces:
  - `public protocol DisplaySleepBlocking: Sendable { func block() -> Bool; func unblock() }`.
  - `public final class AwakeKeeper: Sendable`, built with `init(blocker: any DisplaySleepBlocking)`. It has `func sharesChanged(count: Int)` and `func stop()`. It holds the block exactly while the count is above zero.

- [ ] **Step 1: Write the failing tests:**
  1. "counts 1, 2, 1, 0 block once and unblock once".
  2. "a count of zero at the start does nothing".
  3. "a failed block is tried again on the next change": `block()` returns false once.
  4. "1, 0, 1 blocks twice".
  5. "stop unblocks a held block, and does nothing otherwise".
- [ ] **Step 2: Run them and see them fail.**
- [ ] **Step 3: Implement.** The state goes behind a `Mutex`, as in `AppServer`. The adapter calls `IOPMAssertionCreateWithName` with `kIOPMAssertPreventUserIdleDisplaySleep`, level on, and the name `Casement is sharing a window`, and keeps the assertion ID for `IOPMAssertionRelease`.
- [ ] **Step 4: Run `scripts/test.sh`.**
- [ ] **Step 5: Commit:** `feat: keep the display awake while sharing`.

### Task 4: Open at Login

**Files:**
- Create: `Sources/CasementAppCore/LoginItems.swift`: status, seams and controller.
- Create: `Sources/CasementMac/MainAppLoginItem.swift` and `Sources/CasementMac/DefaultsLoginItemMemory.swift`.
- Modify: `Sources/CasementApp/AppDelegate.swift`: `launched()` after a claimed socket only (a second copy that quits never registers).
- Create: `Tests/CasementTestSupport/FakeLoginItems.swift`.
- Test: new `Tests/CasementAppCoreTests/LoginItemControllerTests.swift`.

**Interfaces:**
- Produces:
  - `public enum LoginItemStatus: Equatable, Sendable { case enabled, disabled, requiresApproval, unavailable }`.
  - `public protocol LoginItemService: Sendable`, with `status() -> LoginItemStatus`, `register() -> Bool`, `unregister() -> Bool` and `openSystemSettings()`.
  - `public protocol LoginItemMemory: Sendable`, with `wasOffered() -> Bool` and `markOffered()`.
  - `public final class LoginItemController: Sendable`, built with `init(service:memory:)`. It has `launched()`, `status() -> LoginItemStatus` and `toggle()`.

- [ ] **Step 1: Write the failing tests:**
  1. "the first launch registers and remembers it".
  2. "a later launch doesn't register again, even when the item is off".
  3. "a failed registration isn't remembered, so the next launch tries again".
  4. "toggle unregisters an enabled item and registers a disabled one".
  5. "toggle opens System Settings when approval is needed, and does nothing when unavailable".
- [ ] **Step 2: Run them and see them fail.**
- [ ] **Step 3: Implement.** The adapter wraps `SMAppService.mainApp`. Its status maps `.enabled`, `.notRegistered`, `.requiresApproval` and `.notFound` to the four cases. `register()` and `unregister()` return false on a thrown error. `openSystemSettings()` calls `SMAppService.openSystemSettingsLoginItems()`. The memory uses the key `loginItemOffered`.
- [ ] **Step 4: Run `scripts/test.sh`.**
- [ ] **Step 5: Commit:** `feat: open at login`.

### Task 5: Install Command-Line Tool

**Files:**
- Create: `Sources/CasementAppCore/ToolInstall.swift`: path state, plan, commands, seams.
- Create: `Sources/CasementAppCore/ToolInstaller.swift`: the flow.
- Create: `Sources/CasementAppCore/ToolInstallText.swift`.
- Create: `Sources/CasementMac/FileToolPathInspector.swift`, `Sources/CasementMac/AppleScriptRunner.swift` and `Sources/CasementMac/ToolInstallAlert.swift`.
- Modify: `README.md`: installing the tool, the `~/.zshenv` line for one-liners, and uninstalling (`sudo rm /usr/local/bin/casement`).
- Create: `Tests/CasementTestSupport/FakeToolInstall.swift`.
- Test: new `Tests/CasementAppCoreTests/ToolInstallTests.swift` and `ToolInstallerTests.swift`.

**Interfaces:**
- Produces:
  - `public enum ToolPathState: Equatable, Sendable { case missing, link(to: String), otherFile }`.
  - `public enum ToolLink: Equatable, Sendable { case create, replace }`.
  - `public enum ToolInstallStep: Equatable, Sendable { case alreadyInstalled, homebrewInstalled, blocked, link(ToolLink) }`.
  - `ToolInstallPlan.step(helper: String, existing: ToolPathState, homebrewLinkExists: Bool) -> ToolInstallStep`.
  - `ToolInstallCommand.shell(_ link: ToolLink, helper: String) -> String` and `ToolInstallCommand.appleScript(shell: String) -> String`.
  - `public enum ToolInstallOutcome: Equatable, Sendable { case installed, cancelled, failed }`.
  - `public struct ToolInstallMessage: Equatable, Sendable`, with `title`, `body` and `copyLine: String?`.
  - The seams, all `@MainActor`, since `NSAppleScript` and `NSAlert` need the main thread:
    - `ToolPathInspecting`, with `state(at:) -> ToolPathState` and `exists(at:) -> Bool`;
    - `PrivilegedRunning`, with `run(appleScript:) -> ToolInstallOutcome`;
    - `ToolInstallPresenting`, with `show(_ message: ToolInstallMessage)`.
  - `@MainActor public final class ToolInstaller`, built with `init(helper:inspector:runner:presenter:)`. It has `install()`.

- [ ] **Step 1: Write the failing tests:**
  1. "the plan" (parameterised):
     - a link to `helper` → `.alreadyInstalled`, checked first;
     - Homebrew's link exists → `.homebrewInstalled`;
     - a link to another `…/Casement.app/Contents/Helpers/casement` → `.link(.replace)`;
     - a link anywhere else → `.blocked`;
     - `.otherFile` → `.blocked`;
     - `.missing` → `.link(.create)`.
  2. "the commands never overwrite a regular file":
     - `.create` is exactly `/bin/mkdir -p /usr/local/bin && /bin/ln -s '<helper>' /usr/local/bin/casement`. `ln -s` without `-f` fails when anything is already there.
     - `.replace` is exactly `/bin/test -L /usr/local/bin/casement && /bin/ln -sfh '<helper>' /usr/local/bin/casement`. It acts only while the path is still a link.
  3. "paths are quoted": a helper path `/Applications/My Apps/Ca'se.app/Contents/Helpers/casement` gives `'/Applications/My Apps/Ca'\''se.app/Contents/Helpers/casement'`. `appleScript(shell:)` escapes `\` and `"` and gives `do shell script "<escaped>" with administrator privileges`.
  4. "the installer runs the link and shows the installed message with the copy line".
  5. "a cancelled prompt shows nothing; a failed one shows the failure message, which names the helper".
  6. "already installed, Homebrew and blocked show their messages without running anything".
- [ ] **Step 2: Run them and see them fail.**
- [ ] **Step 3: Implement:**
  - `FileToolPathInspector` reads the path with `lstat` semantics through `FileManager`: `attributesOfItem` type and `destinationOfSymbolicLink`. It never follows the link.
  - `AppleScriptRunner` runs `NSAppleScript`. Error number −128 maps to `.cancelled`, and any other error to `.failed`.
  - `ToolInstallAlert` shows an `NSAlert`. When `copyLine` is set, it adds `Copy Line`, which puts the line on `NSPasteboard.general`.
- [ ] **Step 4: Run `scripts/test.sh`.**
- [ ] **Step 5: Commit:** `feat: install the command-line tool`.

### Task 6: The menu

**Files:**
- Create: `Sources/CasementAppCore/MenuActions.swift`.
- Modify: `Sources/CasementMac/StatusMenu.swift`, adding `Sources/CasementMac/StatusMenu+Actions.swift` if the type nears 250 lines.
- Modify: `Sources/CasementApp/AppDelegate.swift`: route each action. Move the wiring into `AppDelegate+Menu.swift` if the file nears 400 lines.
- Modify: `README.md`: the menu as it now is.
- Test: new `Tests/CasementAppCoreTests/MenuActionsTests.swift`.

**Interfaces:**
- Consumes:
  - `ShareRegistry.stopAll(.stoppedAtMac)` (Task 1);
  - `SharingSwitch` (Task 2);
  - `LoginItemController` (Task 4);
  - `ToolInstaller` (Task 5).
- Produces:
  - `public enum MenuAction: Equatable, Sendable { case stopAllSharing, allowRemoteViewing, openAtLogin, installCommandLineTool }`.
  - `public struct MenuActionItem: Equatable, Sendable`, with `action`, `title`, `isEnabled` and `isChecked`.
  - `MenuActions.upper(shareCount: Int, remoteViewing: RemoteViewing) -> [MenuActionItem]`.
  - `MenuActions.lower(loginItem: LoginItemStatus) -> [MenuActionItem]`.
  - Plan B's last task adds `checkForUpdates` to `lower`.

- [ ] **Step 1: Write the failing tests:**
  1. "the upper items are Stop all sharing, then Allow remote viewing". Stop all is enabled only when `shareCount > 0` and is never checked. Allow remote viewing is always enabled and checked exactly when `.allowed`.
  2. "the lower items are Open at Login, then Install Command-Line Tool…". Open at Login is checked only when `.enabled` and disabled only when `.unavailable`. Install is always enabled and unchecked.
  3. The titles equal the Global Constraints' strings.
- [ ] **Step 2: Run them and see them fail.**
- [ ] **Step 3: Implement.** `StatusMenu` draws, in order:
  - the status lines and the share lines;
  - a separator;
  - the upper items;
  - the permissions line;
  - `Set Up Casement…`;
  - the lower items;
  - `Quit Casement`.

  It reads the switch and the login item status each time the menu opens. Choosing an item calls one `@MainActor (MenuAction) -> Void` handler, which `AppDelegate` routes: `stopAllSharing` to `registry.stopAll(.stoppedAtMac)`, `allowRemoteViewing` to `SharingSwitch.set` with the opposite of `current()`, `openAtLogin` to `toggle()`, and `installCommandLineTool` to `install()`.
- [ ] **Step 4: Run `scripts/test.sh`, then `python3 -I scripts/build_app.py`.** The app bundle builds and signs; don't install or open it.
- [ ] **Step 5: Commit:** `feat: add the menu's sharing and setup items`.
