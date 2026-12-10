# Ask before updating

Date: 2026-12-04. Short design for a change the owner chose in conversation.

## Why

0.2.0 arrived on the owner's Mac silently: it downloaded, installed and relaunched with no question. That was the 0.1.0 design ("Automatic updates never ask anything at the Mac"). Seeing it happen, the owner chose **"Ask first, at the Mac"**: Sparkle's standard "A new version is available" window, with Install / Remind Me Later / Skip. The owner accepts what this costs: while nobody is at the Mac, updates wait.

## Decisions

**The owner's:**
- **Ask first,** in Sparkle's standard update window.
- **After "Remind Me Later"**, ask again **24 hours later**, or **at once if a newer version than the one put off comes out**.
- **"Wait until I'm not typing"** (added 2026-12-04, after the final review): a scheduled update's window comes forward only after **10 seconds with no keyboard or mouse input**, so a stray Return can't install it. Until then the menu offers "Install Update X.Y.Z…".

**Claude's calls** (in the conversation; the owner can correct them):
- **The window comes to the front** when a scheduled check finds an update, once the person is idle (above). A menu bar app's windows otherwise open behind others; Sparkle logs a warning about exactly this.
- **Install Update still never cuts off a CLI.** It installs the moment none is connected, as now (`UpdateInstaller.shouldPostpone`).
- **The menu shows "Install Update X.Y.Z…"** while an update was found but not installed or skipped. Choosing it shows Sparkle's window.
- **Checks stay every 5 minutes.**
- **The window's "Automatically download and install updates in the future" box stays,** unticked. Ticking it brings back today's silent installs, and the `UpdateInstaller` path for them is kept.
- **The installed 0.2.0 has automatic install on,** so it would install the next update silently. Before the `v0.2.1` tag is pushed, Sparkle's `SUAutomaticallyUpdate` preference is set off on the owner's Mac (a user default, which overrides Info.plist), so 0.2.0 asks too: `docs/RELEASING.md`, "0.2.1 only: before pushing the `v0.2.1` tag". For that one update, 0.2.0 behaves as 0.2.0 does: its window may open behind others, and its Remind Me Later asks again within 5 minutes.
- **A cancelled download counts as Remind Me Later,** so the window doesn't come back with the next 5-minute check.

## How

- **Info.plist** (`scripts/sparkle_bundle.py`, `scripts/release.py` and their tests): `SUAutomaticallyUpdate` becomes `false`. `SUEnableAutomaticChecks` stays `true`.
- **The rule lives in `CasementAppCore`** (an `UpdateReminder`, tested). It takes the remembered "put off" record (version, time), the version found, the kind of check and the time now, and decides whether to show:
  - a check from the menu always shows;
  - a background check shows unless the same version was put off less than 24 hours ago.

  "Put off" means Remind Me Later (`SPUUserUpdateChoiceDismiss`). Install or Skip clears the record; Sparkle remembers skipped versions itself. Versions are compared as exact text (`SUAppcastItem.displayVersionString`, the same field everywhere), so any other version, a newer one included, shows at once. The record lives in user defaults.
- **The Sparkle adapter (`SparkleUpdates`):**
  - Holds a background check back by throwing from `updater(_:shouldProceedWithUpdate:updateCheck:)` when the rule says not yet. That aborts quietly, and `UpdateInstaller.updateAborted()` does nothing before the server stops.
  - Records Remind Me Later from `updater(_:userDidMake:forUpdate:state:)`.
  - Tells the menu about a waiting version from `shouldProceedWithUpdate`, which Sparkle calls before `didFindValidUpdate` (a held-back check never reaches the latter). It clears it when none is found or the person chooses Install or Skip.
  - Records a cancelled download (`userDidCancelDownload(_:)`) as Remind Me Later for the version chosen for install.
  - Implements Sparkle's gentle-reminder contract (`supportsGentleScheduledUpdateReminders`, `standardUserDriverShouldHandleShowingScheduledUpdate(_:andInImmediateFocus:)`, `standardUserDriverWillHandleShowingUpdate(_:forUpdate:state:)`). Sparkle shows a scheduled update itself only when `UpdateWindowWait` (in `CasementAppCore`, tested) says the person has been idle for 10 s and Remind Me Later doesn't hold the version back; Casement then activates (`activate(ignoringOtherApps:)`), so the window is in front. Otherwise the wait polls every 2 s and, once idle, calls `checkForUpdates()`, which Sparkle shows in focus. It stops on `standardUserDriverDidReceiveUserAttention(forUpdate:)` or `standardUserDriverWillFinishUpdateSession()`, and never activates for a held-back version.
  - Reads idle time with `CGEventSource.secondsSinceLastEventType(.combinedSessionState, …)` (`EventSourceIdleTime`), which needs no permission.
- **The menu:** an "Install Update X.Y.Z…" item while one is waiting, above "Check for Updates…". Its text and visibility are decided in `CasementAppCore` (`MenuText`, `MenuActions`).

## Approaches

1. **Sparkle's standard window, plus a small reminder rule** (chosen). It's the window the owner asked for, and adds little code and no custom UI.
2. **A custom update window** (Sparkle's `SPUUserDriver`) in the setup window's style. It looks better, but it means rewriting Sparkle's install UI and its edge cases (download progress, errors, relaunch). Not worth it now.
3. **Silent updates with a notification after.** Offered; the owner chose to be asked first.

## Not changing

- The feed, the 5-minute checks and the release process.
- `UpdateGate`: installs still wait for no CLI.
- Silent-install support, kept behind the window's checkbox.

## Owner checks (after the release that carries this, 0.2.1)

1. Before the `v0.2.1` tag, `defaults read org.vinnyt.casement SUAutomaticallyUpdate` prints `0` on the Mac running 0.2.0. 0.2.0 then asks before installing 0.2.1 (its window may be behind; its Remind Me Later asks again within 5 minutes). Install works and relaunches once no CLI is connected.
2. For a later release, the window appears in front within about 5 minutes, but only after 10 seconds without typing or moving the mouse; while you type, the menu shows "Install Update X.Y.Z…" and the window waits. Remind Me Later keeps it away until the next day, and the menu shows "Install Update X.Y.Z…" meanwhile.
3. A newer version during that day asks at once.
