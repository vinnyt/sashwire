# Slice 3, part 1: window picker and launch — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `casement` with no arguments opens a text window picker over SSH;
Enter shows the chosen window in place, `Ctrl-]` `w` comes back to it,
**Launch…** and `casement launch <app>` start installed apps, and
`Ctrl-]` `?` lists the keys.

**Architecture:** The wire gains `appsRequest`, `appsReply`, `launchReply`
and a new `launch` body, still at protocol version 1. Casement.app scans
five app folders behind `InstalledAppScanning`, opens a scanned bundle's
URL behind `AppLaunching`, and waits up to 10 s for its first window
without holding up the session. In the CLI, `ShowFlow` becomes the
session: one terminal, one connection, one pane whose content is the
picker (window list or launch list) or a shown window, switched in place.
All picker logic (list state, filtering, layout, keys, launch matching)
is pure and gated; the flow only routes events.

**Tech Stack:** Swift 6.2 tools, Swift 6 mode, Swift Testing; Foundation;
AppKit's `NSWorkspace` and Foundation's `FileManager`/`Bundle` in
CasementMac only.

**Spec:** `docs/superpowers/specs/2026-12-02-picker-and-launch-design.md`
(this plan argues from it; read it first). Parent:
`docs/superpowers/specs/2026-11-30-casement-design.md` (Terminal UX, CLI).
Builds on slice 2 (main at `f51c68d`) and does not redefine its types.

**Tickets:** CAS-37 (E05-03 picker and subcommands), CAS-27 (E04-04
installed apps and launch), CAS-18 (E03-06, the `w` and `?` bindings),
CAS-59 (legacy Caps Lock with prefix letters).

**Depends on:** branch `feat/slice3-picker` (the design doc, `73fb633`,
on `f51c68d`). Three pull requests, merged in order:
PR 1 `feat/slice3-picker` (Tasks 1–4, the Mac side and the wire),
PR 2 `feat/picker-cli` (Tasks 5–12, the session and the window picker),
PR 3 `feat/picker-launch` (Tasks 13–19, the launch list,
`casement launch`, help, the hint and acceptance). Each branch starts
from the one before; each is green under `scripts/test.sh` on its own.

## Global Constraints

Still binding from slices 1 and 2:

- Swift 6 language mode, strict concurrency, `.treatAllWarnings(as: .error)`, macOS 15 minimum, no third-party dependencies.
- Swift Testing only (`@Suite`, `@Test("plain-English behaviour")`, `#expect`, `#require`); never XCTest. Fakes live in `Tests/CasementTestSupport`, never in `Sources/`.
- swift-format strict (100 columns); SwiftLint strict: files ≤ 400 lines, types ≤ 250 lines, function bodies ≤ 50 lines, cyclomatic complexity ≤ 10, identifiers ≥ 3 characters except `id, x, y, i, ok`. No force unwrap, `try!` or IUO; every public declaration has a `///` comment.
- Coverage ≥ 95% lines for each gated module: CasementCore, CasementCLI, CasementPOSIX, CasementCodeSign, CasementAppCore. CasementMac and the executables only translate calls; every decision lives in a gated module.
- Focused run: `env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" LANG=en_US.UTF-8 swift test --filter <Suite>`. Full run: `scripts/test.sh`. Never run SwiftPM with the full shell environment; never print the environment; never `--no-verify`; never disable commit signing.
- Every string from another app or from an app bundle's `Info.plist` reaches the terminal only through `TerminalText.fitted(_:toCells:)`. Strings the app puts on the wire go through `WireLimits.clampedForWire(_:)`.
- Logs: `SessionEvent`s only. Never an app name, title, bundle identifier, path or key.
- Agents never install, launch or quit Casement.app; the controller installs.
- Visibility: each task states the access level of what it adds. New declarations are `internal` unless another module uses them. No existing `private` member is widened; a task that needs one stops and asks the owner.
- Named constants for every protocol value, limit, interval and fixed text; enums instead of boolean parameters; early returns; braces always. Function names normally under 30 characters. Conventional Commits ≤ 50 characters, signed.
- Tests never spawn load generators or busy loops. Timing goes through the injected `Sleeper`/`PollSleeper` fakes, never the wall clock.

New in this plan:

- **Protocol version stays 1** (owner's decision). New type bytes are `appsRequest = 0x10`, `appsReply = 0x11`, `launchReply = 0x12`; existing raw values never change. `launch` (0x04) keeps its byte and gets the body `{ bundleID, folder, fileName }`.
- **No path on the wire.** A folder crosses as one of the labels `applications`, `utilities`, `system`, `systemUtilities`, `home`. Only CasementMac turns a label into a URL.
- **Launch only what was chosen:** on Enter on a launch-list row or from `casement launch`, and only a bundle found in the app's own fresh scan (same folder label, file name and bundle identifier), opened by its scanned URL, never by bundle identifier alone.
- **Every wait has a limit.** The app's launch wait is 40 checks 250 ms apart (10 s). In the picker, Esc and Ctrl-C always work, whatever is waiting.
- **One request at a time where replies can't be told apart:** replies and errors carry no request id. A reply or error answers the oldest request still waiting. While a launch waits the CLI sends nothing; what it wants to send meanwhile is held until the launch's answer.
- **The terminal is restored on every exit path** from the picker as from a show: modes off, images deleted, alternate screen left, cursor shown, raw mode restored.
- **Type names:** `ShowFlow`, `ShowState`, `ShowEvent`, `ShowInbox` and `ShowEnd` keep their names (a rename would touch every CLI test). Their doc comments say they run the session, whose pane shows the picker or a window.

## Fixed text

Tests compare against these constants by name, never by repeating the
text. Untrusted parts are marked ⟨…⟩ and are fitted where drawn.

| Constant | Text |
|---|---|
| `SessionReplies.noSuchApp` (`.noSuchApp`) | `No app with that identifier is installed.` |
| `SessionReplies.couldNotStart(⟨name⟩)` (`.internal`) | `Casement.app couldn't start ⟨name⟩.` |
| `SessionReplies.noWindowYet(⟨name⟩)` (`.internal`) | `⟨name⟩ started but has no window yet.` |
| `SessionReplies.launchBusy` (`.internal`) | `Casement.app is already starting an app.` |
| `SessionReplies.setupNeeded` (`.permissionMissing`) | `Casement isn't set up on this Mac yet. Finish its setup at the Mac (the setup window is open there), then launch again.` |
| `WindowPicker.title` | `Casement — pick a window` |
| `WindowPicker.counts(apps:windows:)` | `1 app · 1 window`, `4 apps · 7 windows` |
| `WindowPicker.reading` | `Reading windows…` |
| `WindowPicker.noMatch` | `No windows match` |
| `WindowPicker.launchLabel` | `Launch…` |
| `WindowPicker.quitFooter` | `↑↓ move · Enter show · Esc quit · Ctrl-] ? keys` |
| `WindowPicker.backFooter` | `↑↓ move · Enter show · Esc back · Ctrl-] ? keys` |
| `WindowPicker.closedNotice(⟨title⟩)` | `⟨title⟩ closed` |
| `WindowPicker.tooSmall` | `The terminal is too small to show a window.` |
| `PickerText.hiddenAbove(n)` / `hiddenBelow(n)` | `3 more above · `, `5 more below · ` |
| `LaunchPicker.title` | `Launch an app` |
| `LaunchPicker.counts(_:)` | `1 app`, `12 apps` |
| `LaunchPicker.reading` | `Reading apps…` |
| `LaunchPicker.noMatch` | `No apps match` |
| `LaunchPicker.starting(⟨name⟩)` | `Starting ⟨name⟩…` |
| `LaunchPicker.footer` | `↑↓ move · Enter start · Esc back · Ctrl-] ? keys` |
| `LaunchPicker.detail(⟨fileName⟩, folder)` | `⟨fileName⟩ · /Applications` |
| `WindowTitle.hint(n)` | `  +1 window, prefix w`, `  +2 windows, prefix w` |
| `LaunchFlow.started(⟨name⟩, windows:)` | `Started ⟨name⟩ (1 window).`, `Started ⟨name⟩ (2 windows).` |
| `CLIFailure.noInstalledApp(⟨query⟩)` | `no installed app matches '⟨query⟩'.` |
| `LaunchFlow.ambiguous(⟨query⟩, count:)` | `'⟨query⟩' matches 3 apps:` |
| `LaunchFlow.more(n)` | `  …and 4 more` |
| `CLIFailure.noTerminal` | `casement needs a terminal. Run it with ssh -t.` |
| `CLIRunner` usage summary | `usage: casement [list \| show <app name \| window id> \| launch <app name> \| --version]` |
| missing launch target | `launch needs an app name` |

`AppFolder.displayPath`: `/Applications`, `/Applications/Utilities`,
`/System/Applications`, `/System/Applications/Utilities`,
`~/Applications`.

`HelpText.lines`, in order:

```
Keys after Ctrl-]
  q        quit
  w        windows
  ?        this help
  Ctrl-]   send Ctrl-]
  other    send the key with ⌘
Any key closes this.
```

## Calls this plan makes (the spec left them open)

- **Hidden rows** are counted at the start of the footer
  (`3 more above · 5 more below · ` then the key hint), so the list keeps
  a fixed number of rows and scrolling stays simple.
- **App-name column:** the widest fitted app name among the rows that
  have a second column, at most 24 cells, then two spaces.
- **Picker rows:** 2-cell marker (`▸ ` selected, two spaces otherwise);
  the selected row in reverse video padded to the full width; status
  lines (`Reading windows…`, a refusal, `No windows match`) dim, as one
  banner line above the rows. Below 4 terminal rows the footer is left
  out.
- **Paste in the picker** adds its text to the filter, control
  characters and line breaks dropped.
- **Launch… arrives in PR 3** (Task 13), so PR 2's picker on main never
  shows a row that does nothing.
- **Apps reply size:** a bundle whose identifier or file name is longer
  than `maxStringBytes` is left out (it can't be cut and still name the
  bundle); names are clamped; if the reply still exceeds
  `maxControlBytes`, apps are dropped from the end of the sorted list.
- **During the launch wait** a catalog error counts as "no window yet".
  A second launch in the same session while one waits is refused with
  `launchBusy`.
- **The setup window throttle** (spec, "The setup window and repeated
  refusals") is done by recording `.permissionMissing(.screenRecording)`
  once per run of refusals, so the log line is throttled with it.
- **`casement launch` matching** runs in three tiers, each case-
  insensitive: file name without `.app` equal to the query; then name
  equal; then name or file name starting with the query. One match in a
  tier wins; several in a tier print candidates; none goes to the next
  tier. Candidates go to standard error; no match prints no candidates.

## Review Focus

1. **Hostile text in names and titles** (escape sequences, bidi
   overrides, wide characters, 4 096-byte names) in picker rows, the
   header notice (`⟨title⟩ closed`), launch messages and `casement
   launch` candidates. Expected: fitted, no row wraps or exceeds the
   terminal's columns (Task 9 `hostileTextStaysInRow`, Task 15
   `candidatesFitted`, Task 3 `hostileNameClamped`).
2. **The list changes under the selection** during a refresh: the
   selected window closes, the list shrinks below the scroll position,
   or the filter leaves nothing. Expected: the selection moves to the
   first row, the scroll clamps, nothing traps (Task 8
   `shrinkBelowTop`, `filterLeavesNothing`).
3. **A tiny or shrinking terminal while the picker is up** (3 rows by 10
   columns; 24 rows to 3 while scrolled). Expected: header, filter and at
   least one row; the footer dropped below 4 rows; the selection stays in
   view (Task 9 `threeRowTerminal`, Task 11 `resizeRedrawsPicker`).
4. **A silent or slow app while the picker waits** (no list reply; no
   launch reply). Expected: Esc, Ctrl-C and `Ctrl-]` `q` still work, and
   requests don't pile up: one list request waits at a time (Task 11
   `noRequestPileUp`, `quitWhileListWaits`; Task 14
   `escapeWhileStarting`).
5. **Switching fast:** `w` then Enter on another window before the old
   share's last frame arrives. Expected: no frame of the old window is
   drawn over the picker or the new window (Task 6
   `dropsOtherWindowsFrames`, Task 12 `staleFrameAfterHideIgnored`).

---

### Task 1: Wire messages for installed apps and launch

**Files:**
- Modify: `Sources/CasementCore/Wire/MessageType.swift`, `Message.swift`, `ControlPayloads.swift`, `WireLimits.swift`, `WireDecoder.swift`
- Create: `Sources/CasementCore/Wire/InstalledApps.swift` (the new payloads, keeps `ControlPayloads.swift` under 400 lines)
- Modify: `Sources/CasementAppCore/AppSession.swift` (exhaustive switch only)
- Test: `Tests/CasementCoreTests/Wire/InstalledAppMessageTests.swift`, `ControlMessageTests.swift`, `WireConstantsTests.swift`

**Interfaces:**
- Produces (all `public`, in CasementCore):
  - `enum AppFolder: String, Codable, CaseIterable, Sendable { case applications, utilities, system, systemUtilities, home }` with `var displayPath: String` (values in Fixed text).
  - `struct InstalledApp: Codable, Equatable, Sendable { bundleID: String; name: String; folder: AppFolder; fileName: String }`, memberwise `init`, and `var target: LaunchTarget`.
  - `struct LaunchTarget: Codable, Hashable, Sendable { bundleID: String; folder: AppFolder; fileName: String }`, memberwise `init`.
  - `Message.appsRequest`, `Message.appsReply([InstalledApp])`, `Message.launch(LaunchTarget)` (replaces `launch(name:)`), `Message.launchReply(AppEntry)`.
  - `MessageType.appsRequest = 0x10`, `.appsReply = 0x11`, `.launchReply = 0x12`.
  - `WireLimits.maxInstalledApps = 4096`.

- [ ] **Step 1: Write the failing tests** in `InstalledAppMessageTests.swift` (and update `ControlMessageTests`' `.launch(name:)` rows to `.launch(LaunchTarget(...))`):

```swift
@Test("new messages survive encode and decode") func roundTrips()
// for each of: .appsRequest,
//   .appsReply([notes, InstalledApp(bundleID: "com.x", name: "a\u{1B}[2Jb", folder: .home,
//                                   fileName: "X.app")]),
//   .launch(LaunchTarget(bundleID: "com.apple.Notes", folder: .system, fileName: "Notes.app")),
//   .launchReply(AppEntry(pid: 7, bundleID: "com.apple.Notes", name: "Notes",
//                         windows: [WindowEntry(id: 9, title: "", width: 600, height: 400)]))
#expect(try decodeAll(encode(message)) == [message])

@Test("new type bytes") func typeBytes()
#expect(MessageType.appsRequest.rawValue == 0x10)  // 0x11 appsReply, 0x12 launchReply

@Test("appsRequest with a body is malformed") func appsRequestBody()
@Test("more than maxInstalledApps apps is malformed both ways") func tooManyApps()
// 4097 apps: encode throws .malformed(.appsReply); a hand-framed body decodes to .malformed(.appsReply)
@Test("an unknown folder label is malformed") func unknownFolder()   // "folder":"downloads"
@Test("an over-long file name or identifier is malformed") func overlongStrings()
// fileName of maxStringBytes + 1 bytes, in appsReply and in launch
@Test("launchReply with no windows is malformed") func launchReplyNeedsWindow()
@Test("folders cross as fixed labels and show as paths") func folderLabels()
#expect(AppFolder.allCases.map(\.rawValue)
    == ["applications", "utilities", "system", "systemUtilities", "home"])
#expect(AppFolder.home.displayPath == "~/Applications")
```

- [ ] **Step 2: Run** `swift test --filter InstalledAppMessage` (scrubbed). Expected: build failure (types missing).
- [ ] **Step 3: Implement.** `appsRequest` is body-less like `listRequest` (decoder rejects a body; `jsonPayload` is nil). `appsReply` sends an internal `AppsList { apps }` payload validating count and each string; `launch` sends `LaunchTarget` (strings checked); `launchReply` sends the `AppEntry` (its own `validate()`, plus non-empty `windows` and at most `maxListWindows`). In `AppSession.handle`, `.appsRequest` and `.launch` answer `.unsupported` (Task 3 replaces this), `.appsReply` and `.launchReply` are `.protocolError`. Fix any other exhaustive switch over `Message` the same way.
- [ ] **Step 4: Run** the suite, then `scripts/test.sh`. Expected: all pass, coverage gate passes.
- [ ] **Step 5: Commit** `feat: add installed-app and launch messages`.

### Task 2: Installed-app scan and launcher seams

**Files:**
- Create: `Sources/CasementAppCore/SessionDependencies.swift` (first commit: a pure move of `SessionDependencies` out of `AppSession.swift`, `refactor: move SessionDependencies to own file`)
- Create: `Sources/CasementAppCore/InstalledAppList.swift`, `Sources/CasementAppCore/LaunchSeams.swift`
- Create: `Sources/CasementMac/FolderAppScanner.swift`, `Sources/CasementMac/WorkspaceAppLauncher.swift`
- Modify: `Sources/CasementApp/AppDelegate.swift`, `Tests/CasementAppCoreTests/SessionRig.swift`, `AppServerTests.swift`, `Tests/CasementEndToEndTests/EndToEndTests.swift` (construction sites)
- Create: `Tests/CasementTestSupport/FakeAppScanner.swift`, `FakeLauncher.swift`
- Test: `Tests/CasementAppCoreTests/InstalledAppListTests.swift`

**Interfaces:**
- Consumes: `InstalledApp`, `LaunchTarget`, `AppFolder` (Task 1).
- Produces (all `public`, CasementAppCore):
  - `struct ScannedBundle: Equatable, Sendable { folder: AppFolder; fileName: String; url: URL; bundleID: String?; displayName: String?; bundleName: String? }`, memberwise `init`.
  - `protocol InstalledAppScanning: Sendable { func bundles() async -> [ScannedBundle] }` — the `.app` bundles directly inside the five folders, read fresh on each call.
  - `struct LaunchFailure: Error, Equatable {}`; `protocol AppLaunching: Sendable { func open(_ url: URL) async throws(LaunchFailure) -> Int32 }` — opens and activates the bundle at `url`; its process ID.
  - `struct LaunchDependencies: Sendable { scanner: any InstalledAppScanning; launcher: any AppLaunching }`; `SessionDependencies` gains `launching: LaunchDependencies` (last init parameter).
  - `enum InstalledAppList`: `static func apps(from: [ScannedBundle], excludingBundleID: String) -> [InstalledApp]`; `static func bundle(for: LaunchTarget, in: [ScannedBundle], excludingBundleID: String) -> ScannedBundle?`; `static func name(of: ScannedBundle) -> String`.
  - Test support: `FakeAppScanner(_ bundles: [ScannedBundle])` with `callCount`; `FakeLauncher(_ answer: FakeLauncher.Answer)` with `enum Answer { case started(pid: Int32), fails }`, `opened: [URL]`.

- [ ] **Step 1: Write the failing tests** (`InstalledAppListTests`; fixtures `AppCoreFixtures.notesBundle` = `.system`, `Notes.app`, `/System/Applications/Notes.app`, `com.apple.Notes`, display `Notes`):

```swift
@Test("the name is the display name, else the bundle name, else the file name") func names()
#expect(InstalledAppList.name(of: bundle(display: "Notes", name: "N")) == "Notes")
#expect(InstalledAppList.name(of: bundle(display: " \u{200B}", name: "N")) == "N")  // blank skipped
#expect(InstalledAppList.name(of: bundle(display: nil, name: nil, file: "Foo.app")) == "Foo")
@Test("a bundle without an identifier, or Casement itself, is left out") func leftOut()
@Test("two copies of one app are both listed") func twoCopies()
// Xcode.app and Xcode-beta.app, same bundle ID → two InstalledApps, folder and fileName kept
@Test("apps are sorted by name ignoring case, then folder order, then file name") func order()
@Test("at most maxInstalledApps are listed") func capped()          // 4100 bundles → 4096
@Test("an over-long identifier or file name leaves the bundle out") func overlong()
@Test("a long name is clamped for the wire") func clampedName()     // 5000-byte name
@Test("the reply always fits a control message") func fitsReply()
// 4096 bundles with 4096-byte names: WireEncoder.encode(.appsReply(apps)) doesn't throw,
// and apps is a prefix of the unfitted sorted list
@Test("a launch target finds only its exact bundle") func findsBundle()
// same folder + fileName + bundleID → found; wrong ID, folder or own app → nil
```

- [ ] **Step 2: Run** `--filter InstalledAppList`. Expected: build failure.
- [ ] **Step 3: Implement** the rules in `InstalledAppList` (blank means `TerminalText.isBlank`; names clamped with `WireLimits.clampedForWire`; the fit is a binary search on the count, measuring with `WireEncoder.encode(.appsReply(prefix))`). Wire `launching:` at every construction site; tests use the fakes. CasementMac:
  - `FolderAppScanner: InstalledAppScanning` maps the labels to `/Applications`, `/Applications/Utilities`, `/System/Applications`, `/System/Applications/Utilities` and `FileManager.default.homeDirectoryForCurrentUser/Applications`; lists each with `contentsOfDirectory(at:includingPropertiesForKeys:options: .skipsHiddenFiles)`, keeps `pathExtension == "app"`, reads `Bundle(url:)` (`bundleIdentifier`, `object(forInfoDictionaryKey:)` for `CFBundleDisplayName` and `CFBundleName`); a missing folder gives nothing. The reads run on a serial dispatch queue of its own, as `MacPeerVerifier` does.
  - `WorkspaceAppLauncher: AppLaunching` calls `NSWorkspace.shared.openApplication(at:configuration:)` with `activates = true` and returns `processIdentifier`; any error is `LaunchFailure`.
  - `AppDelegate.dependencies` passes `LaunchDependencies(scanner: FolderAppScanner(), launcher: WorkspaceAppLauncher())`.
- [ ] **Step 4: Run** the suite and `scripts/test.sh`. Expected: pass.
- [ ] **Step 5: Commit** `feat: scan installed apps behind a seam`.

### Task 3: The session answers apps requests and launches

**Files:**
- Create: `Sources/CasementAppCore/LaunchRunner.swift`
- Modify: `Sources/CasementAppCore/AppSession.swift`, `SessionState.swift`, `SessionReplies.swift`
- Modify: `Tests/CasementTestSupport/FakeCatalog.swift` (scripted answers)
- Test: `Tests/CasementAppCoreTests/AppSessionTests+Launch.swift`

**Interfaces:**
- Consumes: Task 2's seams, `CatalogFilter.apps(from:excludingBundleID:)`.
- Produces:
  - `SessionReplies.noSuchApp`, `.launchBusy`, `.couldNotStart(_ name: String)`, `.noWindowYet(_ name: String)` (Fixed text; the two with a name pass the whole message through `WireLimits.clampedForWire`).
  - `LaunchRunner` (internal struct): `static let checkInterval: Duration = .milliseconds(250)`, `static let checkLimit = 40`.
  - `SessionState.startLaunch(_ work: @escaping @Sendable () async -> Void) -> LaunchStart` with `enum LaunchStart { case started, busy, ending }`: runs `work` as a tracked share-style task (so `drain()` waits for it), at most one at a time; teardown cancels it.
  - `FakeCatalog(sequence: [[CatalogWindow]])`: each call answers the next list, the last one repeating.

- [ ] **Step 1: Write the failing tests** (`SessionRig` gains `scanner:` and `launcher:` parameters; `sleeper` is a `FakePollSleeper`):

```swift
@Test("appsRequest is answered with the installed apps in order") func appsAnswered()
#expect(sent == [.appsReply(InstalledAppList.apps(from: bundles, excludingBundleID: own))])
@Test("launch opens the scanned URL and replies with the app's entry") func launchReplies()
// launcher .started(pid: 77); catalog has a pid-77 Notes window → .launchReply(entry for pid 77)
#expect(launcher.opened == [AppCoreFixtures.notesBundle.url])
@Test("a launch for a bundle not in the scan is noSuchApp, and nothing opens") func unknownBundle()
@Test("a launch is refused while remote viewing is off") func refusedViewingOff()
@Test("a launch is refused without Screen Recording, and logs it") func refusedNoRecording()
@Test("a failed open says the app couldn't start") func openFails()
#expect(sent.last == .error(SessionReplies.couldNotStart("Notes")))
@Test("the wait checks every 250 ms until a window appears") func waitsForWindow()
// catalog sequence: [], [], [notesWindow] → reply after two sleeps of 250 ms
#expect(sleeper.durations == [.milliseconds(250), .milliseconds(250)])
@Test("the wait gives up after 40 checks") func givesUp()
#expect(sleeper.durations == Array(repeating: .milliseconds(250), count: 40))
#expect(sent.last == .error(SessionReplies.noWindowYet("Notes")))
@Test("a second launch while one waits is refused") func secondLaunchBusy()
@Test("a listRequest is answered while a launch waits") func waitDoesNotBlock()
@Test("the session ending cancels the wait; no launchReply goes out") func endCancelsWait()
@Test("a hostile app name can't make a refusal too long to send") func hostileNameClamped()
// 5000-byte name, open fails → the sent error's message ≤ WireLimits.maxStringBytes
```

- [ ] **Step 2: Run** `--filter AppSessionTests`. Expected: the new tests fail (`.unsupported` replies).
- [ ] **Step 3: Implement.** `.appsRequest` → `reply(.appsReply(InstalledAppList.apps(...)))`. `.launch(target)`: refuse with `remoteViewingOff` / `permissionMissing` (the same checks, in the same order, as `ShareController.plan`) through `answer`; then `state.startLaunch`; `.busy` replies `launchBusy`. The work: scan, `InstalledAppList.bundle(for:...)` or `noSuchApp`; `launcher.open(url)` or `couldNotStart(name)`; then check the catalog, sleeping `checkInterval` between checks, up to `checkLimit` sleeps: the first `CatalogFilter.apps` entry whose `pid` is the launched one and has a window wins (`launchReply`); a catalog error counts as no window; a cancelled sleep returns without replying; after the last check, `noWindowYet(name)`. Its replies go out through the session's `reply(_:)` (pass a closure), so permission logging applies. Update `AppSession`'s doc comment for the new messages.
- [ ] **Step 4: Run** the suite and `scripts/test.sh`. Expected: pass.
- [ ] **Step 5: Commit** `feat: answer installed apps and launches`.

### Task 4: Raise setup once per run of refusals

**Files:**
- Modify: `Sources/CasementAppCore/AppSession.swift`, `SessionState.swift`
- Test: `Tests/CasementAppCoreTests/AppSessionTests+Refusals.swift`

**Interfaces:**
- Produces: `SessionState.claimMissingNotice() -> Bool` (true the first time since the last success, and marks it claimed) and `SessionState.requestSucceeded()` (clears the claim).

- [ ] **Step 1: Write the failing tests:**

```swift
@Test("two Screen Recording refusals in a row log the permission once") func refusalsLogOnce()
// listRequest twice, Screen Recording denied → log has one .permissionMissing(.screenRecording)
@Test("a refusal after a success logs again") func refusalAfterSuccess()
// denied list, granted list (FakePermissions.set), denied list → two events
@Test("a successful show counts as a success") func showResets()
@Test("each session keeps its own count") func perSession()   // two rigs, one shared log
```

- [ ] **Step 2: Run** `--filter AppSessionTests`. Expected: `refusalsLogOnce` fails (two events).
- [ ] **Step 3: Implement** in `AppSession.reply(_:)`: a Screen Recording refusal records `.permissionMissing` only when `claimMissingNotice()` is true; any reply that isn't `.error` calls `requestSucceeded()`; `answer(_:)` calls it when the request succeeds (a show or resize with no reply). Document the rule in the session's doc comment.
- [ ] **Step 4: Run** the suite and `scripts/test.sh`.
- [ ] **Step 5: Commit** `feat: raise setup once per run of refusals`. Open PR 1 (CAS-27).

### Task 5: Make room in ShowFlow

**Files:**
- Create: `Sources/CasementCLI/ShowState.swift` (commit 1, a pure move: `refactor: move ShowState to its own file`)
- Create: `Sources/CasementCLI/ShownWindow.swift`
- Modify: `ShowFlow.swift`, `ShowFlow+Loop.swift`, `ShowFlow+Input.swift`, `ShowFlow+Cleanup.swift`, `Tests/CasementCLITests/ShowRig.swift`

**Interfaces:**
- Produces: `struct ShownWindow` (internal) holding what one shown window needs: `window: ResolvedWindow`, `forwarder: InputForwarder`, `pointer`, `notice`, `pane`, `lastFrame`, `framesDrawn`, `shownImage` (moved from `ShowState`, same meanings). `ShowState.shown: ShownWindow?` (nil while no window is shown); `ShowState.init(sender:)`. `startSession` builds the `ShownWindow`, including its forwarder (the probe's modes are known by then).

- [ ] **Step 1:** Commit 1, the move, with no other change; run the CLI suites. Expected: pass unchanged.
- [ ] **Step 2: Write the failing test** in `ShowFlowEntryTests`: `@Test("nothing is hidden when no window was shown") func noHideWithoutWindow()` — a step-driven state with `shown == nil` cleans up without sending `.hide`.
- [ ] **Step 3: Implement** the extraction; every `state.window`/`state.forwarder`/`state.lastFrame` read becomes `state.shown`'s; the cleanup hides `state.shown`'s window when there is one (and no send is under way), instead of keying on `stage >= .sharing`. Behaviour of `casement show` is unchanged.
- [ ] **Step 4: Run** the CLI and end-to-end suites, then `scripts/test.sh`. Expected: pass; no existing test's expectations change.
- [ ] **Step 5: Commit** `refactor: hold the shown window in ShownWindow`.

### Task 6: Read every reply; filter frames in the inbox

**Files:**
- Modify: `Sources/CasementCLI/AppLink.swift`, `ShowInbox.swift`, `ShowFlow.swift`, `ShowFlow+Loop.swift`
- Test: `Tests/CasementCLITests/ShowInboxTests.swift`, `AppLinkTests.swift`, `ShowFlowLoopTests.swift`

**Interfaces:**
- Produces:
  - `AppLink.next() async throws(CLIFailure) -> Message` — like `reply()` but returns `.error(reply)` as a message; `reply()` is built on it.
  - `ShowInbox.showFrames(of windowID: UInt32?)` — from then on `post` drops frames of any other window (nil: all frames); a waiting frame of another window is discarded at once.
  - The replies reader posts every message as `.server(message)` and ends with `.serverClosed` or `.linkFailed`. The flow's `handleServerError(_:)` keeps today's rules: an error before the shown window's first frame ends the run with `.failed(.server(reply))`; after it, `.permissionMissing` becomes the title-row notice and anything else ends the run.

- [ ] **Step 1: Write the failing tests:**

```swift
@Test("frames of other windows are dropped") func dropsOtherWindowsFrames()
// showFrames(of: 42); post frame(41), frame(42) → next() == .frame(42) only
@Test("switching windows discards a waiting frame of the old one") func switchDiscards()
@Test("next returns an error reply as a message") func nextReturnsError()
@Test("after a frame, an error other than permissionMissing ends the run with its message")
func otherErrorEnds()
@Test("after a frame, permissionMissing becomes the title-row notice and reading goes on")
func noticeKeepsReading()
```

- [ ] **Step 2: Run** `--filter ShowInbox` and `--filter AppLink`. Expected: build failure.
- [ ] **Step 3: Implement**; `startSession` calls `showFrames(of:)` before sending `show`.
- [ ] **Step 4: Run** the CLI suites and `scripts/test.sh`. Every existing show test passes unchanged.
- [ ] **Step 5: Commit** `refactor: route every app message to the flow`.

### Task 7: Prefix `w` and `?`, and Caps Lock in legacy mode

**Files:**
- Modify: `Sources/CasementCLI/PrefixKeys.swift`, `InputForwarder.swift`, `InputForwarder+Keys.swift`, `ShowFlow+Input.swift`
- Test: `Tests/CasementCLITests/PrefixKeysTests.swift`, `InputForwarderTests.swift`

**Interfaces:**
- Produces: `PrefixDecision.windows`, `.help`; `ForwardAction.windows`, `.help`; `PrefixKeys(keyboard: KeyboardProtocol)`; `PrefixKeys.reserved == ["|", "-", "o", "m", "x"]`. `ShowFlow.forward` handles `.windows` and `.help` even before the first frame (as `.quit` is); until Tasks 12 and 16 they do nothing.

- [ ] **Step 1: Write the failing tests:**

```swift
@Test("prefix w opens the windows; prefix ? the help") func boundKeys()
@Test("in legacy mode an uppercase bound or reserved letter acts as lowercase") func legacyCaps()
// legacy: W → .windows, O/M/X → .swallow, Q → .quit
@Test("in Kitty mode Shift-W after the prefix is sent with Command") func kittyShiftW()
// Kitty: W with .shift → .sendWithCommand; w with .capsLock only → .windows
@Test("w and ? are no longer reserved") func reservedSet()
```

- [ ] **Step 2: Run** `--filter PrefixKeys`. Expected: build failure.
- [ ] **Step 3: Implement.** In legacy mode the typed character is lowercased (ASCII letters only) before matching bound and reserved characters; Kitty mode is unchanged. Update the type's diagram comment.
- [ ] **Step 4: Run** the CLI suites and `scripts/test.sh`.
- [ ] **Step 5: Commit** `feat: bind prefix w and ?`.

### Task 8: The picker's list

**Files:**
- Create: `Sources/CasementCLI/PickList.swift`, `Sources/CasementCLI/WindowRow.swift`
- Test: `Tests/CasementCLITests/PickListTests.swift`, `WindowRowTests.swift`

**Interfaces:**
- Produces (internal):
  - `protocol PickRow: Sendable { associatedtype Key: Hashable & Sendable; var key: Key { get }; func matches(_ query: String) -> Bool }`.
  - `enum PickerFilter { static func matches(_ query: String, in fields: [String]) -> Bool }` — empty query matches; else a field contains it ignoring case and diacritics.
  - `struct PickList<Row: PickRow>`: `init(pinned: Row? = nil)`; `query: String`; `rows: [Row]` (matching items in order, then the pinned row, which is never filtered); `matchCount: Int`; `selectedIndex: Int`; `selected: Row?`; `top: Int`; `mutating func setItems(_:)`, `type(_ text: String)`, `deleteBackward()`, `clearQuery()`, `move(by:)` (clamped), `moveToFirst()`, `moveToLast()`, `select(_ index: Int)` (ignored out of range), `scroll(toShow visible: Int)`. After `setItems` or a query change the selection stays on the row with the same key, else goes to row 0; `top` is clamped to the rows.
  - `enum WindowRow: PickRow { case window(ResolvedWindow), launch }`, key `WindowRowKey` (`.window(UInt32)`, `.launch`); a window row matches its app name or title; `static func rows(_ apps: [AppEntry]) -> [WindowRow]` in list order.

- [ ] **Step 1: Write the failing tests:**

```swift
@Test("the filter ignores case and diacritics") func filterFolds()
#expect(PickerFilter.matches("cafe", in: ["Le Café"]))
@Test("the selection stays on the same window across a refresh") func keepsSelection()
@Test("the selection goes to the first row when its row is gone") func selectionReset()
@Test("the pinned row is always last and never filtered") func pinned()
@Test("moving clamps at both ends") func clampedMoves()
@Test("scrolling keeps the selection in view") func scrollFollows()
@Test("shrinking below the scroll position clamps it") func shrinkBelowTop()
// 30 rows, top 20, setItems(5 rows) → top 0..4, selectedIndex valid
@Test("a filter that leaves nothing selects nothing safely") func filterLeavesNothing()
@Test("window rows keep list order and match name or title") func windowRows()
```

- [ ] **Step 2: Run** `--filter PickList`. Expected: build failure.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** and `scripts/test.sh`.
- [ ] **Step 5: Commit** `feat: add the picker list`.

### Task 9: Drawing a picker page

**Files:**
- Create: `Sources/CasementCLI/PickerText.swift`
- Modify: `Sources/CasementCore/Terminal/TerminalControl.swift`
- Test: `Tests/CasementCLITests/PickerTextTests.swift`, `Tests/CasementCoreTests/Terminal/TerminalControlTests.swift`

**Interfaces:**
- Produces:
  - `TerminalControl.drawRow(_ row: Int, _ text: String) -> String` (public): `moveCursor(row:column: 0)` + erase line + `text`. `text` must already be fitted.
  - `struct PickerLine: Equatable, Sendable { primary: String; secondary: String; style: Style }`, `enum Style { case plain, dimDetail, dim }` — `primary`/`secondary` are untrusted; `dimDetail` dims only `secondary`.
  - `struct PickerPage: Equatable, Sendable { title, counts: String; notice: String?; query: String; banner: String?; lines: [PickerLine]; selected: Int?; top: Int; footer: String }`.
  - `enum PickerText`: `static let appColumnCells = 24`; `static func listRows(terminalRows: Int, banner: Bool) -> Int`; `static func rowTexts(_ page: PickerPage, columns: Int, rows: Int) -> [String]` (one string per screen row, SGR included); `static func screen(_ page: PickerPage, columns: Int, rows: Int) -> String` (each row through `drawRow`); `static func lineIndex(atScreenRow: Int, page: PickerPage, rows: Int) -> Int?`; `hiddenAbove(_:)`, `hiddenBelow(_:)`.
- Layout (rows from 0): header; filter `> ` + query + `▏`; the banner if any, then the lines from `top`; the footer on the last row when there are at least 4 rows. Header: the notice when set; else the title, and the counts right-aligned when title + 2 + counts fit. Selected line: SGR 7 … SGR 0, padded to the width. Dim: SGR 2 … SGR 0.

- [ ] **Step 1: Write the failing tests** (assert with `CellWidth.of`, prefixes and suffixes, never exact padding):

```swift
@Test("the header puts the counts at the right edge") func headerCounts()
#expect(CellWidth.of(text[0]) == 60 && text[0].hasSuffix("2 apps · 3 windows"))
@Test("a notice replaces the header") func noticeHeader()
@Test("rows line up in an app column of at most 24 cells") func appColumn()
@Test("the selected row is reverse video across the width") func selectedRow()
@Test("hidden rows are counted in the footer") func hiddenCounts()
@Test("hostile text stays inside its row") func hostileTextStaysInRow()
// names with ESC [2J, U+202E, 東京, 4096 bytes: every row's cells ≤ columns, no ESC but our SGR
@Test("three rows hold the header, the filter and one row") func threeRowTerminal()
@Test("a click maps to the line under it") func clickRow()
#expect(TerminalControl.drawRow(2, "x") == "\u{1B}[3;1H\u{1B}[2Kx")
```

- [ ] **Step 2: Run** `--filter PickerText`. Expected: build failure.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** and `scripts/test.sh`.
- [ ] **Step 5: Commit** `feat: draw picker pages`.

### Task 10: Picker keys and the window picker's state

**Files:**
- Create: `Sources/CasementCLI/PickerKeys.swift`, `Sources/CasementCLI/WindowPicker.swift`
- Test: `Tests/CasementCLITests/PickerKeysTests.swift`, `WindowPickerTests.swift`

**Interfaces:**
- Consumes: `PickList`, `WindowRow`, `PickerText`, `PrefixKeys(keyboard:)`.
- Produces (internal):
  - `enum PickerCommand: Equatable { case type(String), deleteBackward, clearQuery, move(Int), pageUp, pageDown, first, last, choose, click(row: Int), back, quit, help }`.
  - `struct PickerKeys`: `init(modes: InputModes)`; `mutating func commands(for: TerminalInput, cell: CellSize) -> [PickerCommand]`. Text keys (no Control, Alt or Super) → `.type`; Backspace; Ctrl-U `.clearQuery`; ↑/Ctrl-P `.move(-1)`, ↓/Ctrl-N `.move(1)`; Page Up/Down; Home `.first`, End `.last`; Enter `.choose`; Esc `.back`; Ctrl-C (`ShowFlow.isInterrupt`) `.quit`; through `PrefixKeys`: `q` `.quit`, `?` `.help`, every other decision nothing. Releases do nothing; repeats act as presses. A left press is `.click(row:)` (cells: `y − 1`, at least 0; pixels: `y / cell.height`); wheel up/down `.move(∓1)`. A paste's text, without control characters or line breaks, is `.type`.
  - `struct WindowPicker`: `static let refreshInterval: Duration = .seconds(2)`; the Fixed-text constants; `list: PickList<WindowRow>` (no pinned row until Task 13); `status: PickerStatus` (`.reading`, `.listed`, `.refused(String)`); `notice: String?`; `returnWindow: ResolvedWindow?`; `mutating func listed(_ apps: [AppEntry])`, `refused(_ message: String)`, `note(_ notice: String)`, `handle(_ command: PickerCommand, terminalRows: Int) -> PickerOutcome`, `page(terminalRows: Int) -> PickerPage` (scrolls, then builds).
  - `enum PickerOutcome: Equatable { case redraw, quit, help, show(ResolvedWindow), openLaunchList }`.
- Rules: every command first clears the notice. Esc with a `returnWindow` is `.show(returnWindow)`, else `.quit`. Enter on a window row is `.show`, on nothing `.redraw`. A click selects the line under it, then acts as Enter. Page moves by the list's visible rows. The banner: `reading` while reading, the refusal's message when refused, `noMatch` when listed with no match. Counts cover the matching rows (distinct apps by pid); empty while not listed. The footer is `backFooter` with a `returnWindow`, else `quitFooter`. Window rows: primary the app name, secondary the title; a blank title (`TerminalText.isBlank`) leaves the secondary empty, so the row shows the app name alone.

- [ ] **Step 1: Write the failing tests:**

```swift
@Test("keys map to picker commands in legacy and Kitty modes") func keyMap()
@Test("prefix q quits and prefix ? helps; other prefix keys do nothing") func prefixInPicker()
@Test("a click and the wheel become choose and move") func mouse()
@Test("a paste types into the filter without control characters") func pasteTypes()
@Test("Esc quits, or goes back to the window the picker was opened over") func escape()
@Test("Enter shows the selected window") func enterShows()
@Test("a refusal replaces the rows until the list arrives") func refusalBanner()
@Test("the notice lasts until the next key") func noticeClears()
@Test("counts follow the filter") func countsFollowFilter()
#expect(WindowPicker.counts(apps: 1, windows: 1) == "1 app · 1 window")
```

- [ ] **Step 2: Run** `--filter PickerKeys` and `--filter WindowPicker`. Expected: build failure.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** and `scripts/test.sh`.
- [ ] **Step 5: Commit** `feat: add picker keys and window picker`.

### Task 11: `casement` opens the picker

**Files:**
- Create: `Sources/CasementCLI/ShowFlow+Picker.swift`, `Sources/CasementCLI/PickerRequests.swift`
- Modify: `ShowFlow.swift` (`SessionStart`, `run`), `ShowFlow+Loop.swift`, `ShowState.swift`, `ShowInbox.swift` (`ShowEvent.tick`), `CLIRunner.swift`, `CLIFailure.swift` (`noTerminal` text)
- Test: `Tests/CasementCLITests/PickerFlowTests.swift`, `PickerRequestsTests.swift`, `PickerRig.swift`

**Interfaces:**
- Consumes: Tasks 5, 6, 10.
- Produces:
  - `enum SessionStart { case picker, window(ShowTarget) }`; `ShowFlow.run(_ start: SessionStart, environment: CLIEnvironment) async -> CLIOutcome`. `CLIRunner`: `.interactive` → `.picker`, `.show(t)` → `.window(t)`.
  - `ShowEvent.tick(UInt64)`; `ShowState.picker: WindowPicker`, `keys: PickerKeys`, `requests: PickerRequests`, `ticker: Task<Void, Never>?`, `tickToken: UInt64`. A ticker task sleeps `interval` on the session's `Sleeper` and posts `.tick(token)`, until cancelled; a tick of an older token is ignored. The cleanup cancels it first.
  - `struct PickerRequests` (internal): `enum Kind { case list, apps, launch }`; `isEmpty`; `mutating func send(_ kind: Kind) -> Bool` (true: send now; false: held because a launch waits); `mutating func answered() -> (kind: Kind?, release: [Kind])` (removes the oldest; when it was the launch, returns the held kinds to send now, at most one `.list`); `mutating func clear()`.
- Behaviour with the picker up: on entering the window list (start, and later from Tasks 12 and 14) draw the page, ask for the list (`requests.send(.list)`) and start the ticker at `WindowPicker.refreshInterval`. A tick asks for the list only when `requests.isEmpty`. `listReply` → `picker.listed`, pops a waiting `.list`; an `.error` answers the oldest request: a `.list` → `picker.refused(message)`; with nothing waiting it is dropped. Input → `keys.commands` → `picker.handle` → `.redraw` draws, `.quit` throws `.quit`, `.help`/`.show`/`.openLaunchList` do nothing yet (Tasks 12, 14, 16). A resize measures and redraws the whole page. Session start for the picker: raw mode, probe, enter session with input modes, draw, `clientInfo`, list request; a terminal below `PaneLimits` still fails with `terminalTooSmall`.

- [ ] **Step 1: Write the failing tests** (`PickerRig` runs `CLIRunner.run([])` against a `FakeLink` that answers hello and stays open; tests `push` replies):

```swift
@Test("casement with no arguments draws the picker and asks for the list") func opensPicker()
// sends: hello, clientInfo, listRequest; first page shows WindowPicker.reading
@Test("the list arrives and is drawn") func listDrawn()
@Test("typing filters the rows") func typingFilters()
@Test("Ctrl-C, Esc and prefix q quit and restore the terminal") func quitPaths()
// each: exit success, writes end with ShowRig.leave, raw mode restored
@Test("a tick asks again only when no list request waits") func noRequestPileUp()
// step rig: post .tick twice with no reply → one more listRequest, not two
@Test("a refused list shows the message, then the list once granted") func refusalThenList()
@Test("quitting works while a list request waits") func quitWhileListWaits()
@Test("a resize redraws the picker") func resizeRedrawsPicker()
// 24 → 3 rows while scrolled: the redraw has header, filter, the selected row
@Test("held requests go out when the launch is answered") func heldRequests()  // PickerRequests
```

- [ ] **Step 2: Run** `--filter PickerFlow` and `--filter PickerRequests`. Expected: build failure.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** the CLI and end-to-end suites and `scripts/test.sh`.
- [ ] **Step 5: Commit** `feat: open the window picker`.

### Task 12: Switch between the picker and a window

**Files:**
- Create: `Sources/CasementCLI/ShowFlow+Switch.swift`
- Modify: `ShownWindow.swift` (`origin`), `ShowFlow+Picker.swift`, `ShowFlow+Loop.swift`, `ShowFlow+Input.swift`
- Test: `Tests/CasementCLITests/PickerSwitchTests.swift`

**Interfaces:**
- Produces: `enum ShowOrigin { case command, picker }` on `ShownWindow`; `ShowFlow.showWindow(_ window: ResolvedWindow, origin: ShowOrigin, _ state: inout ShowState)`; `ShowFlow.openPicker(notice: String?, returnTo: ResolvedWindow?, _ state: inout ShowState)`.
- Behaviour:
  - **Picker → window** (`.show(w)`): with no usable pane (`ShowGeometry.paneSize` nil) the picker stays with `WindowPicker.tooSmall`. Otherwise stop the ticker, clear the requests, `inbox.showFrames(of: id)`, write clear screen + title row, send `show(pane)`, make the `ShownWindow` (new forwarder) with `origin: .picker`.
  - **Window → picker** (`ForwardAction.windows`): send `hide`, write `FrameDrawing.deleteImages`, `showFrames(of: nil)`, drop the `ShownWindow`, open the picker with `returnTo` the window.
  - **Errors in a window:** before its first frame, origin `.picker` → open the picker with the message as notice and no `returnTo`; origin `.command` → end the run as today. After a frame, `.noSuchWindow` → open the picker with `WindowPicker.closedNotice(title)`; `.permissionMissing` stays the title-row notice; anything else ends the run.
  - Every open of the picker follows Task 11's entry (draw, ask, ticker).

- [ ] **Step 1: Write the failing tests:**

```swift
@Test("Enter shows the window and frames are drawn") func enterShows()
@Test("prefix w hides the window and opens the picker") func prefixWOpensPicker()
// sends .hide(windowID: 42); writes deleteImages; picker footer is backFooter
@Test("Esc in that picker shows the window again") func escapeReturns()
@Test("a closed window brings the picker back with a notice") func closedNotice()
@Test("casement show also returns to the picker when its window closes") func showToPicker()
@Test("a refused show keeps the picker with the app's message") func refusedShow()
@Test("a refused casement show at start still ends the run") func refusedAtStart()
@Test("a frame of the hidden window isn't drawn over the picker") func staleFrameAfterHideIgnored()
@Test("quitting from a window that came from the picker hides it once") func quitHidesOnce()
```

- [ ] **Step 2: Run** `--filter PickerSwitch`. Expected: failures.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** the CLI and end-to-end suites and `scripts/test.sh`.
- [ ] **Step 5: Commit** `feat: switch between picker and window`. Open PR 2 (CAS-37, CAS-18, CAS-59).

### Task 13: The launch list's state and the Launch… row

**Files:**
- Create: `Sources/CasementCLI/LaunchPicker.swift`
- Modify: `Sources/CasementCLI/WindowPicker.swift` (pinned `.launch`)
- Test: `Tests/CasementCLITests/LaunchPickerTests.swift`, `WindowPickerTests.swift`

**Interfaces:**
- Consumes: `PickList`, `PickerText`, `PickerCommand`, `InstalledApp`.
- Produces:
  - `WindowPicker.list` is `PickList(pinned: .launch)`; the Launch… line is primary `launchLabel`; Enter or a click on it is `.openLaunchList`. With windows listed but none matching, the banner is `noMatch` above Launch….
  - `struct AppRow: PickRow { app: InstalledApp; isDuplicate: Bool }`, key `LaunchTarget`, matches name or file name.
  - `struct LaunchPicker`: Fixed-text constants; `status` (`.reading`, `.listed`, `.refused(String)`, `.starting(InstalledApp)`); `notice: String?`; `mutating func listed(_ apps: [InstalledApp])`, `refused(_ message: String)` (banner), `failed(_ message: String)` (notice; a start ends), `handle(_ command: PickerCommand, terminalRows: Int) -> LaunchOutcome`, `page(terminalRows: Int) -> PickerPage`.
  - `enum LaunchOutcome: Equatable { case redraw, quit, help, back, start(InstalledApp) }`.
- Rules: a row is a duplicate when another installed app has the same name ignoring case; its secondary is `LaunchPicker.detail(fileName, folder)`, style `.dimDetail`; other rows have no secondary. Enter on a row → `.start(app)` and status `.starting`, whose line reads `starting(name)`; Enter while starting does nothing; Esc → `.back` whether or not starting.

- [ ] **Step 1: Write the failing tests:**

```swift
@Test("Launch… is always last and opens the launch list") func launchRow()
@Test("No windows match sits above Launch…") func noMatchAboveLaunch()
@Test("duplicate names show file name and folder") func duplicates()
// Xcode.app and Xcode-beta.app both "Xcode" → secondaries "Xcode.app · /Applications", …
@Test("Enter starts the app and the row says so") func enterStarts()
@Test("Esc goes back, also while starting") func escapeBack()
@Test("a failure shows in the header and the list stays") func failureNotice()
#expect(LaunchPicker.counts(1) == "1 app")
```

- [ ] **Step 2: Run** `--filter LaunchPicker`. Expected: build failure.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** and `scripts/test.sh`.
- [ ] **Step 5: Commit** `feat: add the launch list`.

### Task 14: Launching from the picker

**Files:**
- Create: `Sources/CasementCLI/ShowFlow+Launch.swift`
- Modify: `ShowState.swift` (`launcher: LaunchPicker?`), `ShowFlow+Picker.swift`
- Test: `Tests/CasementCLITests/LaunchListFlowTests.swift`

**Interfaces:**
- Consumes: Tasks 11–13, `Message.appsRequest`/`.launch`/`.launchReply`.
- Behaviour:
  - `.openLaunchList`: stop the ticker, `launcher = LaunchPicker()`, draw, `requests.send(.apps)` (send `appsRequest` when it returns true).
  - With the launch list up, input goes to `launcher.handle`; `.back` drops it and enters the window list (Task 11's entry); `.start(app)` sends `launch(app.target)` through `requests.send(.launch)`.
  - `appsReply` answering `.apps` → `launcher?.listed`; an error answering `.apps` → `launcher?.refused(message)`.
  - `launchReply(entry)` answering `.launch`: with a launch list that is starting, show `ResolvedWindow(app: entry, window: entry.windows[0])` with origin `.picker`; otherwise (Esc was pressed) drop it. An error answering `.launch` → `launcher?.failed(message)`, or dropped with no launch list. Kinds `answered()` releases are sent then.
  - Ticks send nothing while the launch list is up.

- [ ] **Step 1: Write the failing tests:**

```swift
@Test("Launch… asks for the apps and lists them") func listsApps()
@Test("Enter sends launch and the reply shows the first window") func launchShows()
// sends .launch(LaunchTarget(bundleID: "com.apple.Notes", folder: .system, fileName: "Notes.app"))
@Test("a launch error shows in the header") func launchError()
@Test("Esc while starting goes back and the late reply is ignored") func escapeWhileStarting()
// push .launchReply after Esc: no .show sent; window list drawn
@Test("nothing else is sent while a launch waits") func oneRequestAtATime()
// ticks and a reopened Launch… send nothing until the launch is answered
```

- [ ] **Step 2: Run** `--filter LaunchListFlow`. Expected: failures.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** the CLI suites and `scripts/test.sh`.
- [ ] **Step 5: Commit** `feat: launch apps from the picker`.

### Task 15: `casement launch <app>`

**Files:**
- Create: `Sources/CasementCLI/LaunchMatch.swift`, `Sources/CasementCLI/LaunchFlow.swift`
- Modify: `CLICommand.swift`, `CLIRunner.swift`, `CLIFailure.swift`, `AppLink.swift`
- Test: `Tests/CasementCLITests/LaunchMatchTests.swift`, `LaunchFlowTests.swift`, `CLICommandTests.swift`

**Interfaces:**
- Produces:
  - `CLICommand.launch(String)` (words joined and trimmed, as `show`), `.missingLaunchTarget`; the usage summary and message in Fixed text.
  - `AppLink.installedApps() async throws(CLIFailure) -> [InstalledApp]`; `AppLink.launch(_ target: LaunchTarget) async throws(CLIFailure) -> AppEntry`.
  - `enum LaunchMatch { static func match(_ query: String, in apps: [InstalledApp]) -> LaunchMatchResult }`, `enum LaunchMatchResult: Equatable { case found(InstalledApp), none, several([InstalledApp]) }` — the three tiers in "Calls this plan makes".
  - `struct LaunchFlow { init(environment:); func run(_ query: String) async -> CLIOutcome }`; `CLIFailure.noInstalledApp(String)`.
- Output: found and launched → stdout `LaunchFlow.started(name, windows:)` + `\n`, exit 0. None → `casement: ` + `noInstalledApp` message, exit 1. Several → stderr `casement: ` + `ambiguous(query, count:)`, then up to 10 lines `  ⟨name⟩  ⟨fileName⟩  ⟨folder path⟩` (name and file name fitted to `ListText.appCells`), then `more(n)` past 10; exit 1. A server error prints as any `.server` failure. It never touches the terminal.

- [ ] **Step 1: Write the failing tests:**

```swift
@Test("an exact file name wins over a shared name") func fileNameFirst()
// "Xcode" → Xcode.app; "xcode-beta" → Xcode-beta.app
@Test("an exact name, then a unique prefix") func nameThenPrefix()   // "notes", "not"
@Test("several matches in one tier are ambiguous") func severalInTier()
@Test("launch prints Started with the window count") func startedOutput()
#expect(outcome.standardOutput == LaunchFlow.started("Notes", windows: 2) + "\n")
@Test("no match fails without candidates") func noMatch()
@Test("several matches list up to 10 candidates") func candidates()
@Test("candidates are fitted") func candidatesFitted()
@Test("launch with no name is a usage error") func missingName()
```

- [ ] **Step 2: Run** `--filter LaunchMatch` and `--filter LaunchFlow`. Expected: build failure.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** and `scripts/test.sh`.
- [ ] **Step 5: Commit** `feat: add casement launch`.

### Task 16: Help overlay

**Files:**
- Create: `Sources/CasementCLI/HelpText.swift`, `Sources/CasementCLI/ShowFlow+Help.swift`
- Modify: `ShowState.swift` (`helpOpen`), `ShowFlow+Picker.swift`, `ShowFlow+Launch.swift`, `ShowFlow+Input.swift`, `ShowFlow+Loop.swift`
- Test: `Tests/CasementCLITests/HelpTests.swift`

**Interfaces:**
- Produces: `enum HelpText { static let lines: [String]; static func screen(columns: Int, rows: Int) -> String }` — clear screen, then each line through `drawRow`, fitted to the columns, lines past the rows left out.
- Behaviour: `.help` (picker outcome, launch outcome, `ForwardAction.help`) sets `helpOpen` and draws `HelpText.screen`; over a window it first writes `FrameDrawing.deleteImages`. While open: the first key press, tap or repeat of a non-modifier key closes it and goes nowhere; a key release still reaches the forwarder (a key it sent down gets its up); other input is dropped; frames update `lastFrame` without drawing; list and apps replies update state without drawing. Closing redraws the content: the picker page, or clear screen + title row + the last frame.

- [ ] **Step 1: Write the failing tests:**

```swift
@Test("prefix ? in the picker shows the help; the next key closes it unsent") func pickerHelp()
@Test("prefix ? over a window covers the frame; closing redraws it") func windowHelp()
@Test("a frame while help is open is drawn only after it closes") func framesWait()
@Test("the help lists the bindings that work") func helpLines()
#expect(HelpText.lines.first == "Keys after Ctrl-]")
```

- [ ] **Step 2: Run** `--filter Help`. Expected: build failure.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** and `scripts/test.sh`.
- [ ] **Step 5: Commit** `feat: show the key help`.

### Task 17: New-window hint

**Files:**
- Create: `Sources/CasementCLI/WindowTitle.swift`
- Modify: `ShownWindow.swift`, `ShowFlow+Switch.swift`, `ShowFlow+Loop.swift`, `ShowFlow+Input.swift`
- Test: `Tests/CasementCLITests/WindowHintTests.swift`

**Interfaces:**
- Produces: `enum WindowTitle { static func hint(_ extra: Int) -> String; static func row(_ title: String, extra: Int, columns: Int) -> String }` — the title fitted to `columns` minus the hint's cells, then the hint (the whole row cut to `columns`); no hint for 0. `ShownWindow.startWindows: Int` (the app's window count in the list the show came from: `ResolvedWindow.app.windows.count`), `extraWindows: Int`, `hintWaiting: Bool`; `ShownWindow.hintInterval: Duration = .seconds(3)`.
- Behaviour: while a window is shown, the ticker runs at `hintInterval`; a tick sends `listRequest` unless `hintWaiting`. A `listReply` sets `extraWindows = max(0, count − startWindows)` for the app with the shown window's pid (0 if gone) and redraws the title row when it changed. The title row is always `WindowTitle.row` unless a notice replaces it. Every show starts at 0.

- [ ] **Step 1: Write the failing tests:**

```swift
@Test("one more window adds the singular hint") func oneMore()
#expect(WindowTitle.hint(1) == "  +1 window, prefix w")
@Test("the hint survives a long title") func longTitle()
// 200-cell title, 40 columns: the row ends with the hint, cells == 40
@Test("a tick asks for the list once at a time") func hintPolls()
@Test("a new window in the shown app redraws the title row") func hintDrawn()
@Test("a new show starts the count at zero") func hintResets()
```

- [ ] **Step 2: Run** `--filter WindowHint`. Expected: build failure.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** and `scripts/test.sh`.
- [ ] **Step 5: Commit** `feat: hint at new windows`.

### Task 18: End to end, and the docs

**Files:**
- Modify: `Tests/CasementEndToEndTests/EndToEndTests.swift` (and its rig), `README.md`
- Test: `Tests/CasementEndToEndTests/PickerEndToEndTests.swift`

- [ ] **Step 1: Write the failing tests** over the real socket pair (fake catalog, capture, scanner and launcher):

```swift
@Test("the picker lists, Enter shows, the first frame is drawn, prefix q quits")
func pickerEndToEnd()
@Test("casement launch starts an app and reports its windows") func launchEndToEnd()
// FakeLauncher .started(pid: 77), catalog with a pid-77 Notes window
#expect(outcome.standardOutput == LaunchFlow.started("Notes", windows: 1) + "\n")
@Test("prefix w and Esc round-trip over the socket") func switchEndToEnd()
```

- [ ] **Step 2: Run** `--filter EndToEnd`. Expected: the new tests fail only if earlier tasks left a gap; fix that gap in its own module, with its own test.
- [ ] **Step 3: Update the README:** usage no longer "(planned)" for what works: `ssh -t my-mac casement`, `casement list`, `casement show`, `casement launch Notes`; the key table marks `w`, `?` and `q` as working and the rest as coming.
- [ ] **Step 4: Run** `scripts/test.sh`.
- [ ] **Step 5: Commit** `test: picker and launch end to end`.

### Task 19: Owner acceptance

**Files:**
- Create: `docs/acceptance/2026-12-picker-and-launch.md`

- [ ] **Step 1 (controller):** install a release build
  (`python3 -I scripts/build_app.py --configuration release --install`,
  quit Casement.app, `open -g ~/Applications/Casement.app`).
- [ ] **Step 2 (owner, Ghostty over SSH, `ssh -t`):** record each as
  pass/fail with notes:
  1. `casement` opens the picker; typing filters; ↑↓, Page, Home/End, the
     wheel and a click move and choose.
  2. Enter shows the window with no flicker; `Ctrl-]` `w` returns; Esc
     goes back to it.
  3. Close the shown window on the Mac: the picker returns with
     "⟨title⟩ closed".
  4. Launch… → Notes (not running) starts and shows; a running app with
     no window gets a new one; Esc while starting goes back.
  5. Two copies of one app (if present) show file name and folder.
  6. `casement launch Notes` from a script prints "Started Notes (…)";
     `casement launch xyz` fails; an ambiguous name lists candidates.
  7. `Ctrl-]` `?` in the picker and over a window; the next key closes
     it and isn't typed.
  8. Cmd-N in the shown app: the title row shows "+1 window, prefix w".
  9. Revoke Screen Recording: the picker shows the refusal, the setup
     window comes forward once (not every 2 s); grant it: the list
     returns.
  10. Ctrl-C, Esc and `Ctrl-]` `q` from the picker leave the shell
      clean; Caps Lock on, `Ctrl-]` `W` still opens the picker in a
      legacy terminal.
- [ ] **Step 3:** record the results, known limits and the build's
  commit in the acceptance file; commit `docs: record picker acceptance`;
  open PR 3 (CAS-37, CAS-27, CAS-18).
