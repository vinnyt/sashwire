# Windows on Other Spaces and in the Dock (issue 40) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The picker and `sashwire list` also list windows that aren't on
the Mac's screen, tagged `in Dock`, `hidden` or `other Space`. Showing
one asks in the pane first, then brings it onto the screen and shares
it. When its last share ends, it goes back as it was.

**Architecture:** Two pull requests from one plan. Each ships alone with
a green suite.

- **Part 1 (Tasks 1–9): the Dock and hidden apps.**
  - The wire: an optional `place` on each listed window.
  - The app reads where off-screen windows are, in AppCore
    (`CatalogPlaces`), through a new Accessibility seam.
  - The CLI tags those rows and asks before showing one. Only the ask's
    confirmation sends the person's agreement (`PaneSize.bringHere`).
  - `SharePlanner` refuses an off-screen window shown without that
    agreement, before anything changes. With it, it brings the window
    here, then waits up to 2 s for it to come on screen
    (`WindowBringer`).
  - An app-wide record notes what each show changed (`BroughtWindows`),
    so the window's last share sends it back.
  - The Mac's menu notes where each window came from.
  - A share ends with its own message when its window leaves the
    screen.
- **Part 2 (Tasks 10–12): other Spaces and full screen.**
  - Windows on other Spaces are listed.
  - Showing one makes its app frontmost so macOS switches Space.
  - If it doesn't switch, the refusal names the Mission Control setting.
  - Nothing switches the Mac back.

**Tech Stack:** Swift 6 and SwiftPM, with Swift Testing.

- ScreenCaptureKit: `SCShareableContent`.
- Accessibility: `kAXMinimizedAttribute` and `kAXFrontmostAttribute`.
- `NSRunningApplication`: `isHidden`, `unhide()` and `hide()`.
- JSON bodies through synthesized `Codable`.

**Spec:** `docs/research/2026-12-12-other-spaces-and-dock.md`. The parts
this plan builds:

- §6 "Proposed build" and "Proposed Done when";
- §4 "Proposed handling" and "Putting things back";
- §5, options 1 to 3;
- §3, for the facts about each API.

The owner took every default in §8; Decisions below records them.
Conventions come from `AGENTS.md`, `docs/TESTING.md` and
`docs/superpowers/specs/2026-11-30-casement-design.md`.

**Conflicts with the open splits pull request (`origin/feat/splits-keys`):**

- Expected in `Sources/SashwireCLI/WindowPicker.swift`:
  - Task 4 moves `handle`'s body into a private `handled`.
  - Splits rewrites that body as `edit` plus `outcome`.
  - Resolve by keeping splits' body and renaming its entry point as
    Task 4 does.
- Expected in `Sources/SashwireCLI/WindowFollow.swift`: Task 3 and splits
  change the same line of `newWindow`.
- Expected in `Sources/SashwireCLI/ShowFlow+Picker.swift`: Task 4 adds
  a `.bringHere` case to the switch on the picker's outcome, where
  splits adds `.leave` and rewords the `.show` case's comment. Keep
  both.
- Expected in `Sources/SashwireCLI/ShowFlow+Switch.swift`: Task 4 adds
  `bringHere:` to `showWindow` and changes its `send(.show(pane))` line.
  Splits rewords its doc, adds the same-window question before the
  send, and changes the forwarder and title lines. Keep both. The
  question's later show (`ShowFlow+SameWindow`) passes no agreement,
  which is safe: a window another pane shows is on screen.
- Expected in `docs/superpowers/specs/2026-11-30-casement-design.md`:
  splits edits just above "Wire format:", and Task 1 adds sentences
  after the wire-format block, about 20 lines apart. Keep both.
- Both pull requests edit `README.md` and `docs/SECURITY-MODEL.md`, but
  in separate places. Task 9 deliberately adds no new known limit, since
  splits edits the last one.
- Nothing else this plan touches is in splits: no other `ShowFlow*`
  file, no other doc, no rig, and no file under `PickerText`,
  `ListText`, `TargetResolver`, AppCore or SashwireMac.

## Global Constraints

**Rules from AGENTS.md and `docs/TESTING.md`**
- TDD: see each test fail first. A compile error for a missing symbol
  counts.
- Swift Testing only.
- No warnings, and none silenced.
- No force unwraps, `try!`, force casts or implicitly unwrapped
  optionals.
- Original code only.
- `scripts/test.sh` must pass with ≥ 95% line coverage per gated module.
  SashwireMac, `sashwire` and SashwireApp are ungated, so keep logic out
  of them.

**SwiftLint (`strict: true`) and swift-format**
- Limits: files ≤ 400 lines, type bodies ≤ 250, function bodies ≤ 50,
  complexity ≤ 10, lines ≤ 120.
- Near the limit:
  - `AXElements.swift` is at 398: add nothing to it. New Mac code goes
    in `AXWindowPlaces.swift`.
  - `PickerText.swift` 389, `AppSession.swift` 384,
    `CaptureTrackerTests.swift` 359, `ShareController.swift` 345.
  - `startSharing` is at 47 body lines; Task 6 extracts a helper first.
  - `WindowPickerTests.swift` 332, `WindowFollowTests.swift` 331,
    `CatalogFilterTests.swift` 294.
- New tests go in the new files each task names.

**macOS APIs**
- Only behind protocols we own, with fakes in `Tests/SashwireTestSupport`.
- Documented API only. Not allowed: CGS or SkyLight calls, the Dock's
  Accessibility tree, pressing Window-menu items, reading the Mission
  Control defaults key.
- `_AXUIElementGetWindow` (CAS-66) stays the only private call.
- The capture, the reader and the tracker keep `ShareableContent.onScreen()`.
  Only the catalog reads all windows.

**Security**
- Every string from another app reaches the terminal only through
  `TerminalText.fitted(_:toCells:)`.
- Logs hold only `SessionEvent`s: fixed text and numbers.
- Nothing changes on the Mac before every check of the show has passed:
  remote viewing, setup, the window listed, the pane's size.
- The Mac's screen changes only for a show whose request says the person
  agreed (`bringHere: .agreed`). The app enforces this; the CLI sends it
  only from the ask's confirmation.

**Wire**
- `protocolVersion` stays **2**.
- Each `WindowEntry` in JSON may carry the key `place`, with the value
  `"dock"`, `"hiddenApp"` or `"otherSpace"`.
- The key is left out for a window on screen. A missing key means on
  screen.
- `PaneSize`, the payload of `show` (and of `resize`, which ignores it),
  may carry the key `bringHere` with the value `"agreed"`. It is left
  out when nil; a missing key means not agreed.

**Exact copy (verbatim)**

| What | Text |
|---|---|
| Tags | `in Dock`, `hidden`, `other Space` |
| Ask, Dock | `Brings this window out of the Dock on the Mac.` |
| Ask, hidden app | `Unhides the app on the Mac: all its windows show.` |
| Ask, other Space | `Switches the Mac's screen to another Space.` |
| Ask suffix | ` Enter: show · Esc: back` |
| Refusal: window didn't come | `The window didn't come onto the Mac's screen.` |
| Refusal: shown without agreement | `The window isn't on the Mac's screen. Pick it again to bring it here.` |
| Refusal: Mac didn't switch | `Turn on Mission Control's "switch to a Space with open windows" setting. The Mac may have switched Space.` |
| Share end | `The window went to the Dock or another Space.` |
| Menu notes | ` from the Dock`, ` from a hidden app`, ` from another Space` |
| CLI failure | `window N isn't on the Mac's screen. Run 'sashwire' and pick it to bring it there.` |
| Log event | `window N not sent back` |

- Every refusal uses error code `.internal`.
- The "Mac didn't switch" refusal's first sentence is 72 cells, so on an
  80-column header the setting's name always shows.

**Timing**
- The on-screen wait reads every 100 ms, 20 times after the first read
  (2 s).
- Sending back makes 3 tries, 200 ms apart, as for putting a window back
  (issue 10).

**Platforms**
- Checked on macOS 26 only. The README says macOS 15 is untested for
  this.

**Commands**
- "Run `<Suite>`" means:
  `env -i HOME="$HOME" PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin LANG=en_US.UTF-8 TMPDIR="$(getconf DARWIN_USER_TEMP_DIR)" swift test --filter <Suite>`.
  A pass prints `Test run with … passed`.
- Before every commit, run the whole gate:
  `scripts/test.sh > .superpowers/<task>.log 2>&1`, then read its tail.
- Never print the environment.

**Tracked files and commit messages**
- No `#` followed by a digit (write "issue 40").
- No issue or pull URLs of this repository.
- No local user names, host names or home paths. Before each commit,
  check the staged diff with the command in `.superpowers/agent-rules.md`.

**Commits**
- One per task.
- Conventional Commits; subject ≤ 50 characters, imperative mood; body
  wrapped at 72.
- Signed, never `--no-verify`.
- Every message ends, after a blank line, with exactly:
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`

**Line numbers** in this plan may be stale: find code by its symbol name.

## Decisions (made in this plan; open to change)

**The owner's answers to §8**
- Build both parts.
- Ask once per show, in the pane, and note where the window came from in
  the Mac's menu. No on/off switch.
- After a window's frame is put back, send it back to the Dock and hide
  its app again. Never switch the Mac back to a Space.
- List full-screen windows as `other Space`, and never take a window out
  of full screen.
- List an off-screen window only when its title isn't blank
  (`TerminalText.isBlank`).
- Check on macOS 26 only.

**The wire**
- I checked how decoding behaves, both with a throwaway script and in the
  code:
  - `WindowEntry`, `AppEntry` and `AppList` use synthesized `Codable`.
  - `JSONDecoder` ignores keys it doesn't know.
  - A missing optional decodes as nil, and nil encodes as no key.
  - So `protocolVersion` stays 2.
- A value the reader doesn't know fails the whole message as
  `.malformed`. So `WindowPlace` ships with all three cases in Part 1,
  and no case may ever be removed.
- Version skew is not a concern: the CLI is a link into the app bundle,
  so the two always match.
- The agreement is `PaneSize.bringHere: BringHere?`, where
  `enum BringHere: String { case agreed }`. A `Bool?` field is ruled
  out: SwiftLint's `discouraged_optional_boolean` is on, and a plain
  `Bool` would need hand-written decoding to default to false. The
  optional enum keeps synthesized `Codable`, and existing `show` bytes
  stay unchanged when it is nil.

**Where windows are**
- Where each window is gets decided in AppCore (`CatalogPlaces`), not in
  the Mac adapter as §6 suggests, so the rules are tested.
  `AXWindowPlaces` only reads and writes.
- `.hiddenApp` wins over `.dock`: a minimised window of a hidden app is
  tagged `hidden`, so its ask is the hidden app's ("Unhides the app on
  the Mac: all its windows show."), which covers everything that
  changes. Showing it unhides the app, then un-minimises the window;
  putting it back minimises it, then hides the app, as recorded.
- The agreement (`bringHere: .agreed`) isn't tied to a place. The ask
  always shows the row's current place: a list that arrives during the
  ask updates its text (Task 4).

**Putting windows back**
- What a show changed is kept in a new record, `BroughtWindows`, not in
  `FittedWindows` as §4 suggests. Two reasons:
  - a share that stops before its first fit never joins `FittedWindows`;
  - hiding an app depends on every window of that app, not just one.
- Every share joins `BroughtWindows`, from `WindowBringer.bring` in
  `SharePlanner.plan` until `ActiveShare.stop`. A window already on
  screen joins with an empty change. Every path that drops the plan in
  between calls `WindowBringer.leave` exactly once.

**Part 1 limits**
- Part 1 lists no `.otherSpace` window, and showing one is refused as
  today (`noSuchWindow`).
- Part 1's new end of a share still covers a window that moves to
  another Space.

**The CLI**
- The ask lives in `WindowPicker`, in its `asking` state:
  - Enter on a tagged row, or a click on one, asks in the header.
  - Enter again, or a click on the same row, shows the window with the
    person's agreement: the picker's outcome is `.bringHere(window)`,
    and only that outcome sends `bringHere: .agreed`.
  - Esc closes the ask.
  - Any other command closes it and acts as usual.
  - Esc back to a window that is now tagged asks too.
- No other show path sends the agreement: Esc back, `sashwire show`,
  the follow and launch all send `bringHere` nil. When the app refuses
  such a show before its first frame, `handleServerError` acts as it
  does today for the show's origin: a show from the picker, Esc back
  included, reopens the picker with the message, where the row is
  tagged and Enter asks; any other, such as `sashwire show`, ends the
  run with the message. `sashwire show <id>` refuses a tagged id itself
  first (`windowAway`), so it meets the app's refusal only when the
  window left the screen in between.
- `sashwire show <id>` of a tagged window is refused
  (`CLIFailure.windowAway`).
- `sashwire show <app>` takes the app's first window on screen.
- The follow never moves to a tagged window.
- Part 2's launch reply carries only windows on screen. No CLI launch
  change is needed.
- `sashwire list` adds the tag as a fourth tab-separated field, on tagged
  lines only.

**The new end of a share**
- It uses code `.internal`. The CLI already handles that code after the
  first frame: it opens the picker, with Esc back to the window, and
  doesn't follow. So the CLI needs no change for it.

**Closed by construction: Esc back before the list arrives.** Esc back
to a window that just left the screen, pressed before the picker's first
list arrives, still has the old on-screen place, so the CLI sends the
show without asking. That show carries no agreement, so the app refuses
it before changing anything (Task 6), and the picker opens where the row
is tagged.

**Accepted gaps (reported, not fixed)**
- **The wait holds up the session.** A show runs inline in
  `AppSession`'s request loop, so the wait of up to 2 s delays that
  session's other requests, input to its other panes included.
- **Closed but kept windows.** A titled window that an app closes but
  keeps (check 9) is listed with a tag. A share of it ends as "went to
  the Dock or another Space" and isn't followed.
- **A slower list.** Listing asks Accessibility once for each titled
  off-screen window, each ask limited to 0.2 s. A hung app adds up to
  0.2 s per such window.

**Checks 3 to 8 can go either way; the code is safe for both outcomes**
- If Accessibility can't tell whether a window is minimised, it is
  `.otherSpace`:
  - in Part 1 it isn't listed;
  - in Part 2, showing it activates the app, and it is refused after
    2 s if it doesn't come.
- Any window that isn't on screen within 2 s is sent back and the show
  refused, whatever check 4 or 5 finds.
- Nothing waits for an app to become frontmost (check 8).

## Review Focus

1. **A show without the person's agreement,** such as Esc back pressed
   before the list arrives, or any client that skips the ask. The Mac's
   screen must not change, and the show must be refused with the
   "Pick it again" text.
   Tests: `AppSessionTests.BringHere.unagreedShowRefused` (Task 6);
   `WindowPickerAskTests.escBackCarriesNoAgreement` and
   `PickerFlowTests.Steps.escBackSendsNoAgreement` (Task 4).
2. **The list refreshes during an ask.** The picker asks for the list
   every 2 s. The ask must stay on the same window, and Enter must never
   show a different window from the one asked about. Its text must
   follow the window's place as listed now.
   Tests: `WindowPickerAskTests.askSurvivesRelist` and `.askFollowsPlace`
   (Task 4).
3. **Two shares of windows of one hidden app,** in two panes or two
   sessions. Ending one must not hide the app under the other; the app
   is hidden again only when the last ends.
   Test: `WindowBringerTests.hideWaitsForAppsLastShare` (Task 5).
4. **Quitting during the 2 s wait,** in `sashwire` or the app. The window
   must still go back to the Dock.
   Test: `WindowBringerTests.cancelledWaitSendsBack` (Task 5).
5. **Thousands of off-screen windows with long hostile titles.** The
   list must still fit one control message, and every cut must keep each
   window's place.
   Test: `CatalogFilterPlaceTests.placesSurviveCuts` (Task 2).
6. **A tagged window whose title has tabs or line breaks.** In
   `sashwire list` it must still be one line of four fields.
   Test: `ListTextTests.taggedLineStaysOneLine` (Task 3).

## File Structure

**SashwireCore**
- `Sources/SashwireCore/Wire/WindowPlace.swift` (new): the wire enums
  `WindowPlace` and `BringHere`.
- `Sources/SashwireCore/Wire/ControlPayloads.swift`: `WindowEntry.place`
  and `PaneSize.bringHere`.

**SashwireAppCore**
- `CatalogFilter.swift`: `CatalogWindow.place`, the per-window rules
  (`isCandidate`), and the listing order and cap.
- `ListReplyBudget.swift`: its cuts keep `place`.
- `PlaceSeams.swift` (new): `PlaceReading`, `MinimisedState` and
  `WindowBringing`.
- `CatalogPlaces.swift` (new): decides where each off-screen window is.
- `BroughtWindows.swift` (new): the app-wide record of what shows
  changed.
- `WindowBringer.swift` (new): brings a window here, waits for it, and
  sends it back. Also holds `BringDependencies`, `BroughtChange` and
  `Brought`.
- `SharePlanner.swift`, `ShareController.swift`, `SessionState.swift`
  (`ActiveShare`) and `SessionDependencies.swift`: wiring.
- `ShareRegistry.swift` and `MenuText.swift`: where a share's window came
  from.
- `CaptureTracker.swift`, `FrameSink.swift` (`CaptureEnd`),
  `SessionReplies.swift` and `SessionEvent.swift`: the new end, the
  refusals and the log event.
- `AppSession.swift`: the list is placed. `LaunchRunner.swift`: the
  launch reply keeps only on-screen windows (Part 2).

**SashwireMac**
- `ScreenCaptureCatalog.swift`: adds `ShareableContent.all()`.
- `AXWindowPlaces.swift` (new): `PlaceReading` and `WindowBringing`.
- `AccessibilityQueue.swift`: a `places` queue.

**SashwireApp**
- `AppDelegate.swift`: wires in `AXWindowPlaces`.

**SashwireCLI**
- `PlaceText.swift` (new): the tags and the ask notice.
- `PickerPage.swift`: `PickerLine.tag`. `PickerText.swift`: draws the
  tag.
- `WindowPicker.swift`: the tags, the ask and `PickerOutcome.bringHere`.
- `ShowFlow+Picker.swift` and `ShowFlow+Switch.swift`: the confirmed
  show sends `bringHere: .agreed`.
- `ListText.swift`: the fourth field.
- `TargetResolver.swift` and `CLIFailure.swift`: `sashwire show`.
- `WindowFollow.swift`: skips tagged windows.

**Test support**
- `Tests/SashwireTestSupport/FakePlaces.swift` and `FakeBringing.swift`
  (new).

**Docs**
- `README.md`, `docs/SECURITY-MODEL.md` and the design doc's wire
  section.

---

## Part 1: the Dock and hidden apps

### Task 1: A window's place and the person's agreement on the wire

**Files:**
- Create: `Sources/SashwireCore/Wire/WindowPlace.swift`
- Modify: `Sources/SashwireCore/Wire/ControlPayloads.swift` (`WindowEntry`,
  `PaneSize`),
  `docs/superpowers/specs/2026-11-30-casement-design.md` (Wire format)
- Test: Create `Tests/SashwireCoreTests/Wire/WindowPlaceMessageTests.swift`

**Interfaces:**
- Consumes: nothing new.
- Produces:
  - `public enum WindowPlace: String, Codable, Equatable, Sendable, CaseIterable`
    with cases `dock`, `hiddenApp` and `otherSpace`, in that order. Each
    raw value is the case's name.
  - `WindowEntry.place: WindowPlace?`: nil means on screen.
  - `WindowEntry.init(id: UInt32, title: String, width: UInt32, height: UInt32, place: WindowPlace? = nil)`.
    Every existing call compiles unchanged.
  - `public enum BringHere: String, Codable, Equatable, Sendable { case agreed }`,
    in `WindowPlace.swift`. Its doc: the person agreed, in the pane's
    ask, that the show may bring the window onto the Mac's screen.
  - `PaneSize.bringHere: BringHere?`: nil means not agreed.
  - `PaneSize.init(windowID: UInt32, pixelWidth: UInt32, pixelHeight: UInt32, bringHere: BringHere? = nil)`.
    Every existing call compiles unchanged. `resize` carries the same
    payload, and its `bringHere` means nothing.

- [ ] **Step 1: Write the failing tests**

Copy the imports from `ControlMessageTests.swift`. Add a private helper
`notes(_ place: WindowPlace?) -> AppEntry`: pid 200, bundle ID
`com.apple.Notes`, name `Notes`, one window
`WindowEntry(id: 7, title: "Groceries", width: 800, height: 600, place: place)`.

```swift
@Suite("Window places on the wire")
struct WindowPlaceMessageTests {
    @Test("a listed window's place round-trips", arguments: WindowPlace.allCases)
    func placeRoundTrips(place: WindowPlace) throws {
        try expectRoundTrip(.listReply(1, [notes(place)]))
        try expectRoundTrip(.launchReply(1, notes(place)))
    }

    @Test("a window on screen has no place key; places are spelled as on the wire")
    func placeKey() throws {
        let onScreen = String(decoding: try unvalidatedBody(.listReply(1, [notes(nil)])), as: UTF8.self)
        let inDock = String(decoding: try unvalidatedBody(.listReply(1, [notes(.dock)])), as: UTF8.self)
        #expect(!onScreen.contains("place"))
        #expect(inDock.contains(#""place":"dock""#))
        #expect(WindowPlace.allCases.map(\.rawValue) == ["dock", "hiddenApp", "otherSpace"])
    }

    @Test("a list without places, as an app before this change sends it, is all on screen")
    func absentPlace() throws {
        var decoder = try decoderAfterHello()
        decoder.append(framed(type: .listReply, body: Data(
            #"{"apps":[{"bundleID":"com.apple.Notes","name":"Notes","pid":200,"windows":[{"height":600,"id":7,"title":"Groceries","width":800}]}],"requestID":1}"#.utf8)))
        #expect(try decoder.next() == .listReply(1, [notes(nil)]))
    }

    @Test("a place this side doesn't know makes the list malformed")
    func unknownPlace() throws {
        try expectMalformed(framed(type: .listReply, body: Data(
            #"{"apps":[{"bundleID":"com.apple.Notes","name":"Notes","pid":200,"windows":[{"height":600,"id":7,"place":"stage","title":"Groceries","width":800}]}],"requestID":1}"#.utf8)),
            .listReply)
    }

    @Test("a show's agreement round-trips, and a show without it has no key")
    func agreementOnTheWire() throws {
        let agreed = PaneSize(windowID: 7, pixelWidth: 800, pixelHeight: 460, bringHere: .agreed)
        try expectRoundTrip(.show(agreed))
        let body = String(decoding: try unvalidatedBody(.show(agreed)), as: UTF8.self)
        #expect(body == #"{"bringHere":"agreed","pixelHeight":460,"pixelWidth":800,"windowID":7}"#)
        let plain = PaneSize(windowID: 7, pixelWidth: 800, pixelHeight: 460)
        #expect(String(decoding: try unvalidatedBody(.show(plain)), as: UTF8.self)
            == #"{"pixelHeight":460,"pixelWidth":800,"windowID":7}"#)
    }

    @Test("a show without the key, as a CLI before this change sends it, isn't agreed")
    func absentAgreement() throws {
        var decoder = try decoderAfterHello()
        decoder.append(framed(type: .show, body: Data(#"{"pixelHeight":460,"pixelWidth":800,"windowID":7}"#.utf8)))
        #expect(try decoder.next() == .show(PaneSize(windowID: 7, pixelWidth: 800, pixelHeight: 460)))
    }

    @Test("an agreement this side doesn't know makes the show malformed")
    func unknownAgreement() throws {
        try expectMalformed(framed(type: .show, body: Data(
            #"{"bringHere":"maybe","pixelHeight":460,"pixelWidth":800,"windowID":7}"#.utf8)), .show)
    }
}
```

- [ ] **Step 2: Run `WindowPlaceMessageTests`.** Expected: compile errors
  for `WindowPlace`, `BringHere`, `place:` and `bringHere:`.

- [ ] **Step 3: Implement**
  - Add the enum to `WindowPlace.swift`.
  - Add `place` to `WindowEntry` and `bringHere` to `PaneSize`.
    Synthesized coding leaves each key out when it is nil, and no
    `validate` changes.
  - Write a doc comment for each case:
    - `dock`: minimised to the Dock;
    - `hiddenApp`: its app is hidden;
    - `otherSpace`: on another Space or in full screen, or off screen for
      a reason Sashwire can't tell.
  - In the design doc, after the wire-format block, add one sentence: "A
    window entry in `listReply` and `launchReply` may carry `place`
    (`"dock"`, `"hiddenApp"` or `"otherSpace"`), left out for a window on
    screen; a peer that doesn't know the key ignores it, and an unknown
    value is malformed. It needs no version change." Then: "`show`'s
    pane may carry `bringHere` (`"agreed"`), left out unless the person
    agreed in the pane to bring an off-screen window onto the Mac's
    screen; the app brings none without it."

- [ ] **Step 4: Run `WindowPlaceMessageTests`, then `SashwireCoreTests`.**
  Expected: PASS.

- [ ] **Step 5: Run the gate and commit.** Every later task commits the
  same way, with its own subject and a body saying what changed and why.

```bash
scripts/test.sh > .superpowers/task1.log 2>&1; tail -5 .superpowers/task1.log
git add Sources/SashwireCore Tests/SashwireCoreTests docs/superpowers/specs/2026-11-30-casement-design.md
git commit -S -m "feat: add place and agreement to the wire" -m "<body, wrapped at 72>" \
  -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 2: List windows in the Dock and of hidden apps

**Files:**
- Create: `Sources/SashwireAppCore/PlaceSeams.swift`,
  `Sources/SashwireAppCore/CatalogPlaces.swift`,
  `Sources/SashwireMac/AXWindowPlaces.swift`,
  `Tests/SashwireTestSupport/FakePlaces.swift`,
  `Tests/SashwireAppCoreTests/CatalogFilterPlaceTests.swift`,
  `Tests/SashwireAppCoreTests/CatalogPlacesTests.swift`
- Modify: `Sources/SashwireAppCore/CatalogFilter.swift`,
  `ListReplyBudget.swift` (`withoutTitles`, `cut`),
  `SessionDependencies.swift`, `AppSession.swift` (`listing(_:)`);
  `Sources/SashwireMac/ScreenCaptureCatalog.swift`,
  `Sources/SashwireMac/AccessibilityQueue.swift`;
  `Sources/SashwireApp/AppDelegate.swift`
- Modify (tests): `AppCoreFixtures.swift` (`window(...)` gains
  `place: WindowPlace? = nil`), `CatalogFilterTests.swift` (the `isOnScreen: false`
  argument of `leftOut`), `SessionRig.swift`, `AppServerTests.swift`,
  `Tests/SashwireEndToEndTests/EndToEndTests.swift`,
  `PickerEndToEndTests.swift`; create
  `Tests/SashwireAppCoreTests/AppSessionTests+Places.swift`

**Interfaces:**
- Consumes: Task 1's `WindowPlace` and `WindowEntry(…, place:)`.
- Produces:
  - **`CatalogWindow`**
    - The stored `isOnScreen: Bool` becomes `public let place: WindowPlace?`.
    - A computed `public var isOnScreen: Bool { place == nil }` keeps the
      old name.
    - The init becomes
      `init(id:layer:appPID:bundleID:appName:title:frame:place: WindowPlace? = nil)`;
      the `isOnScreen:` label is gone.
  - **`CatalogFilter`** (internal statics in AppCore):
    - `isCandidate(_ window: CatalogWindow, excludingBundleID: String) -> Bool`
      checks the per-window rules whatever the place: layer 0, not
      Sashwire's own, a listable size, and, off screen, a title
      `TerminalText.isBlank` doesn't call blank.
    - `candidate(_ id: UInt32, in: [CatalogWindow], excludingBundleID: String) -> CatalogWindow?`
      finds the first window with that id that passes `isCandidate`.
    - Listing (`apps`, `window`) additionally needs the place rule. In
      Part 1 that is `place != .otherSpace`, in a private
      `isListedPlace(_:)` that Task 10 deletes.
    - `apps(from:excludingBundleID:)` keeps its signature:
      - on-screen windows count first toward `maxListWindows`;
      - each app lists its on-screen windows, then its off-screen ones,
        each group in catalog order;
      - entries carry `place`.
  - **`PlaceSeams.swift`** (public):
    - `enum MinimisedState: Equatable, Sendable { case minimised, notMinimised, unknown }`
    - `protocol PlaceReading: Sendable` with:
      - `func isHidden(pid: Int32) async -> Bool`;
      - `func minimisedState(of target: FocusTarget) async -> MinimisedState`.
  - **`CatalogPlaces`** (internal enum):
    - `static func placed(_ catalog: [CatalogWindow], excludingBundleID: String, reads: any PlaceReading) async -> [CatalogWindow]`.
    - `static func placed(_ window: CatalogWindow, reads: any PlaceReading) async -> CatalogWindow`.
    - The list overload places only off-screen windows that pass
      `isCandidate`. The single-window overload takes a candidate (its
      caller, Task 6's `listedWindow`, passes one; document this) and
      places it only when its `place != nil`. A placed window gets:
      - `.hiddenApp` when its app is hidden, minimised or not;
      - otherwise `.dock` when `.minimised`;
      - otherwise `.otherSpace`.
    - Each pid's `isHidden` is read at most once per call. A window's
      minimised state is read only when its app isn't hidden. Every
      other window passes through unchanged, with nothing read.
  - **`SessionDependencies`**:
    - a new init parameter `places: any PlaceReading`, after `launching:`;
    - a stored `public let places`.
  - **`FakePlaces: PlaceReading`** (public final class):
    - `init(hidden: Set<Int32> = [], minimised: [UInt32: MinimisedState] = [:])`.
      A window not in `minimised` answers `.notMinimised`.
    - Records `hiddenReads: [Int32]` and `minimisedReads: [FocusTarget]`.
  - **`SessionRig.init`** gains `places: FakePlaces = FakePlaces()` and
    stores it as `places`.
  - **`AXWindowPlaces`** (public struct, `public init()`): `PlaceReading`.
    `AccessibilityQueue` gains `static let places`.
- Visibility changes: none. Every new member is new; `isOnScreen` stays
  public.

- [ ] **Step 1: Write the failing tests**

`CatalogFilterPlaceTests` uses its own helpers:
`apps(_:) = CatalogFilter.apps(from:excludingBundleID: Fixtures.ownBundleID)`,
`hostile = String(repeating: "\u{1B}", count: WireLimits.maxStringBytes)`,
and `encodedBytes(_:)` as in `CatalogFilterTests`.

```swift
@Test("windows in the Dock and of hidden apps follow their app's windows on screen, with their place")
// [Fixtures.window(id: 1, title: "Docked", place: .dock), Fixtures.window(id: 2),
//  Fixtures.window(id: 3, title: "Hidden", place: .hiddenApp)]
// == [AppEntry(pid: 100, bundleID: "com.apple.Safari", name: "Safari", windows: [
//      WindowEntry(id: 2, title: "GitHub", width: 1440, height: 900),
//      WindowEntry(id: 1, title: "Docked", width: 1440, height: 900, place: .dock),
//      WindowEntry(id: 3, title: "Hidden", width: 1440, height: 900, place: .hiddenApp)])]

@Test("a window off screen without a title is left out", arguments: [String?.none, "", "   "])
// apps([Fixtures.window(id: 1, title: title, place: .dock)]).isEmpty

@Test("Sashwire's own windows are left out off screen too")
// apps([Fixtures.window(id: 5, bundleID: Fixtures.ownBundleID, place: .dock)]).isEmpty

// Task 10 replaces this test.
@Test("windows on another Space aren't listed yet, but are candidates")
// let away = Fixtures.window(id: 2, place: .otherSpace)
// apps([away]).isEmpty; CatalogFilter.window(2, in: [away], excludingBundleID: own) == nil
// CatalogFilter.candidate(2, in: [away], excludingBundleID: own) == away

@Test("windows on screen count first toward the cap")
// catalog = (1...4096).map { Fixtures.window(id: UInt32($0), place: .dock) } + [Fixtures.window(id: 5000)]
// ids = apps(catalog).flatMap(\.windows).map(\.id)
// ids.count == WireLimits.maxListWindows; Array(ids.prefix(2)) == [5000, 1]; ids.last == 4095

// Review Focus 5.
@Test("every cut keeps each window's place, and the worst case still fits")
func placesSurviveCuts() throws
// apps = (1...4096).map { AppEntry(pid: Int32($0), bundleID: hostile, name: hostile,
//   windows: [WindowEntry(id: UInt32($0), title: hostile, width: .max, height: .max, place: .otherSpace)]) }
// for estimate in [CatalogFilter.jsonBytes, { _ in 1 }, { _ in 0 }] as [ScalarCost]:
//   let fitted = CatalogFilter.fittedToControlMessage(apps, estimate: estimate)
//   try encodedBytes(fitted) <= WireLimits.maxControlBytes
//   fitted.flatMap(\.windows).allSatisfy { $0.place == .otherSpace }
//   fitted.flatMap(\.windows).count == 4096
```

`CatalogPlacesTests`. Here `away(id, pid)` is
`Fixtures.window(id:pid:title: "Notes \(id)", place: .otherSpace)`.

```swift
@Test("a minimised window of an app that isn't hidden is in the Dock")
// FakePlaces(minimised: [2: .minimised]); placed([away(2, 100)]).map(\.place) == [.dock]
// places.hiddenReads == [100]; places.minimisedReads == [FocusTarget(pid: 100, windowID: 2)]

@Test("a hidden app's window is hidden, and isn't asked whether it is minimised")
// hidden: [100] → [.hiddenApp]; places.minimisedReads == []
@Test("a hidden app's minimised window is hidden too: its ask says every window shows")
// hidden: [100], minimised: [2: .minimised] → [.hiddenApp]
@Test("a window neither minimised nor hidden stays on another Space", arguments: [MinimisedState.notMinimised, .unknown])

@Test("windows on screen, untitled ones and Sashwire's own aren't asked about")
// catalog [Fixtures.w42, Fixtures.window(id: 3, title: nil, place: .otherSpace),
//          Fixtures.window(id: 5, bundleID: Fixtures.ownBundleID, place: .otherSpace)]
// placed(catalog) == catalog; places.minimisedReads == []; places.hiddenReads == []

@Test("each app is asked once whether it is hidden")
// [away(2, 100), away(3, 100), away(4, 200)] → places.hiddenReads == [100, 200]

@Test("one window is placed the same way")
// CatalogPlaces.placed(away(2, 100), reads: FakePlaces(minimised: [2: .minimised])).place == .dock

@Test("one window on screen passes through, and nothing is asked")
// CatalogPlaces.placed(Fixtures.w42, reads: places) == Fixtures.w42
// places.hiddenReads == []; places.minimisedReads == []
```

`AppSessionTests+Places.swift`
(`@Suite("App session: places", .timeLimit(.minutes(1)))`, in an
`extension AppSessionTests` as the other `+` files are):

```swift
@Test("the list gives a window in the Dock its place")
// catalog FakeCatalog([Fixtures.w42, Fixtures.window(id: 7, pid: 200, bundleID: "com.apple.Notes",
//   appName: "Notes", title: "Groceries", place: .otherSpace)]), places: FakePlaces(minimised: [7: .minimised])
// [.listRequest(1)] → sent contains .listReply(1, [
//   AppEntry(pid: 200, bundleID: "com.apple.Notes", name: "Notes",
//            windows: [WindowEntry(id: 7, title: "Groceries", width: 1440, height: 900, place: .dock)]),
//   AppEntry(pid: 100, bundleID: "com.apple.Safari", name: "Safari",
//            windows: [WindowEntry(id: 42, title: "GitHub", width: 1440, height: 900)])])
```

In `CatalogFilterTests.leftOut`, the `isOnScreen: false` argument becomes
`Fixtures.window(id: 2, title: nil, place: .dock)`. That window stays
left out in Part 2.

- [ ] **Step 2: Run `CatalogFilterPlaceTests`, `CatalogPlacesTests` and
  `CatalogFilterTests`.** Expected: compile errors for `place:`,
  `CatalogPlaces`, `FakePlaces` and `candidate`.

- [ ] **Step 3: Implement the AppCore side**
  - Do the `CatalogFilter`, `ListReplyBudget`, `PlaceSeams` and
    `CatalogPlaces` changes per Interfaces. `withoutTitles` and `cut`
    pass `place: window.place`; `emptied` goes through `withoutTitles`.
  - In `AppSession.listing(_:)`, the windows go through
    `await CatalogPlaces.placed(_, excludingBundleID: dependencies.ownBundleID, reads: dependencies.places)`
    before `CatalogFilter.apps`. `AppSession.swift` must stay ≤ 400
    lines.
  - Update the doc comments: `CatalogWindow.place`, and `CatalogFilter`'s
    rules and order.

- [ ] **Step 4: Implement the Mac side**
  - In `ScreenCaptureCatalog.swift`, add
    `static func all() async throws(CatalogError) -> SCShareableContent`
    using `excludingDesktopWindows(true, onScreenWindowsOnly: false)`.
    `windows()` uses it, with
    `place: window.isOnScreen ? nil : .otherSpace`.
  - `AXWindowPlaces.isHidden(pid:)`: on the main actor,
    `NSRunningApplication(processIdentifier: pid)?.isHidden ?? false`.
  - `AXWindowPlaces.minimisedState(of:)`:
    - run on `AccessibilityQueue.places`;
    - `AXElements.sharedWindow(target)` gives the window;
    - read `kAXMinimizedAttribute` with `AXUIElementCopyAttributeValue`
      as `raw as? Bool`;
    - any failure, a window not found included, is `.unknown`.
  - In `AppDelegate.dependencies(registry:)`, pass
    `places: AXWindowPlaces()`.
  - Update every other `SessionDependencies(…)` call (rig, AppServerTests,
    EndToEndTests) with `places: FakePlaces()`, and every
    `isOnScreen: true` call site by dropping the argument.

- [ ] **Step 5: Run `CatalogFilterPlaceTests`, `CatalogPlacesTests`,
  `CatalogFilterTests`, `AppSessionTests` and `SashwireEndToEndTests`.**
  Expected: PASS.

- [ ] **Step 6: Run the gate and commit**
  `feat: list windows in the Dock and hidden apps`.

---

### Task 3: Tag windows that aren't on screen in the CLI

**Files:**
- Create: `Sources/SashwireCLI/PlaceText.swift`,
  `Tests/SashwireCLITests/PlaceTextTests.swift`
- Modify: `Sources/SashwireCLI/PickerPage.swift` (`PickerLine`),
  `PickerText.swift` (`lineText`, `hasSecondColumn`),
  `WindowPicker.swift` (`line(_:)` only), `ListText.swift`,
  `TargetResolver.swift`, `CLIFailure.swift`, `WindowFollow.swift`
  (`newWindow`)
- Modify (tests): `AppFixtures.swift`, `ListTextTests.swift`,
  `TargetResolverTests.swift`, `CLIFailureTests.swift`,
  `WindowFollowTests.swift`

**Interfaces:**
- Consumes: Task 1's `WindowPlace` and `WindowEntry.place`.
- Produces:
  - `enum PlaceText` (internal) with
    `static func tag(_ place: WindowPlace) -> String`. It returns
    `in Dock`, `hidden` or `other Space`.
  - `PickerLine` gains `var tag = ""`, declared last. Existing
    `PickerLine(primary:secondary:style:)` calls compile unchanged.
  - The tag's layout lives in `PlaceText`, which `PickerText` calls:
    - `static let tagGapCells = 2`;
    - `struct TagLayout: Equatable { let titleCells: Int; let gapCells: Int }`,
      nested in `PlaceText`;
    - `static func layout(tag: String, titled: Bool, free: Int) -> TagLayout`
      gives the cells the title may take and the plain spaces before
      the tag:
      - no tag: `TagLayout(titleCells: free, gapCells: 0)`;
      - a tag after a title:
        `TagLayout(titleCells: max(free − tagGapCells − CellWidth.of(tag), 0), gapCells: tagGapCells)`,
        so the tag shows whole;
      - a tag after a blank title (`TerminalText.isBlank`):
        `TagLayout(titleCells: 0, gapCells: 0)`.
  - `PickerText.lineText` appends the second column fitted to
    `layout.titleCells`, pads `layout.gapCells` spaces, then appends the
    tag dim (`RowTone.dim`). `RowBuilder`, `RowTone` and `RowMark` stay
    private to `PickerText.swift`: no visibility changes.
  - `PickerLine.hasSecondColumn` (fileprivate, in `PickerText.swift`)
    is also true when `tag` isn't empty. So a tagged row whose title was
    cut to blank still draws its tag where titles start, and counts
    toward the app column like a titled row.
  - Exact rows, with `dim` and `reset` from `PickerText.SGR`, at 80
    columns, nothing selected:
    - `PickerLine(primary: "Notes", secondary: "Groceries", style: .plain, tag: "in Dock")`
      alone: `"  Notes  Groceries  " + dim + "in Dock" + reset`;
    - `PickerLine(primary: "Notes", secondary: "", style: .plain, tag: "in Dock")`
      alone: `"  Notes  " + dim + "in Dock" + reset`;
    - that blank-title line after
      `PickerLine(primary: "Safari", secondary: "GitHub", style: .plain)`:
      `"  Notes   " + dim + "in Dock" + reset` (the app column is 6
      cells).
  - `WindowPicker.line(_:)` sets
    `tag: resolved.window.place.map(PlaceText.tag) ?? ""`.
  - `ListText.render`:
    - a tagged window's line is `id\tapp\ttitle\ttag\n`;
    - untagged lines are unchanged;
    - its doc says "three fields, and a fourth, the tag, for a window
      that isn't on screen".
  - `TargetResolver.resolve`:
    - `.windowID(id)` of a tagged window is `.failure(.windowAway(id))`;
    - `.appName(name)` takes the first window with `place == nil` of the
      first matching app that has one, else `.failure(.noSuchApp(name))`.
  - `CLIFailure.windowAway(UInt32)`, with the message from Global
    Constraints.
  - `WindowFollow.newWindow` passes over windows with a place.
  - `AppFixtures.notes(_:_:)` and `AppFixtures.window(_:_:)` gain a last
    parameter `at place: WindowPlace? = nil`, passed to the
    `WindowEntry`. No overloads; every existing call stays valid.

- [ ] **Step 1: Write the failing tests**

```swift
// PlaceTextTests
@Test("each place has its tag")
// PlaceText.tag(.dock) == "in Dock"; .hiddenApp == "hidden"; .otherSpace == "other Space"

@Test("a tag is drawn dim after the title, and the title is cut first so the tag shows whole")
// page = PickerPage(title: "T", counts: "", notice: nil, query: "", banner: nil, refusal: nil,
//   lines: [PickerLine(primary: "Notes", secondary: "Groceries", style: .plain, tag: "in Dock")],
//   selected: nil, top: 0, footer: "")
// let dim = PickerText.SGR.dim, reset = PickerText.SGR.reset
// PickerText.rowTexts(page, columns: 80, rows: 10)[2] == "  Notes  Groceries  " + dim + "in Dock" + reset
// let narrow = PickerText.rowTexts(page, columns: 24, rows: 10)[2]
// narrow.hasSuffix("  " + dim + "in Dock" + reset); narrow.hasPrefix("  Notes  Groc")
// width of narrow without SGR == 24

@Test("a tagged row whose title was cut to blank draws its tag where titles start")
// lines [PickerLine(primary: "Notes", secondary: "", style: .plain, tag: "in Dock")]
// PickerText.rowTexts(page, columns: 80, rows: 10)[2] == "  Notes  " + dim + "in Dock" + reset
// lines [PickerLine(primary: "Safari", secondary: "GitHub", style: .plain), that line]
// PickerText.rowTexts(page, columns: 80, rows: 10)[3] == "  Notes   " + dim + "in Dock" + reset

@Test("a tag's layout leaves the tag whole")
// PlaceText.layout(tag: "", titled: true, free: 30) == PlaceText.TagLayout(titleCells: 30, gapCells: 0)
// PlaceText.layout(tag: "in Dock", titled: true, free: 30) == PlaceText.TagLayout(titleCells: 21, gapCells: 2)
// PlaceText.layout(tag: "in Dock", titled: true, free: 5) == PlaceText.TagLayout(titleCells: 0, gapCells: 2)
// PlaceText.layout(tag: "in Dock", titled: false, free: 30) == PlaceText.TagLayout(titleCells: 0, gapCells: 0)

@Test("the picker tags a window that isn't on screen")
// var picker = WindowPicker(); picker.listed([AppFixtures.notes(7, "Groceries", at: .hiddenApp)])
// picker.page(terminalRows: 24).lines.first?.tag == "hidden"
// picker.listed([AppFixtures.notes(7, "", at: .dock)]) → lines.first?.tag == "in Dock"
```

```swift
// ListTextTests
@Test("a window that isn't on screen gets its tag as a fourth field")
// ListText.render([AppFixtures.notes(7, "Groceries", at: .dock)]) == "7\tNotes\tGroceries\tin Dock\n"
// ListText.render([AppFixtures.safari]) == "42\tSafari\tGitHub\n"

// Review Focus 6.
@Test("a tagged line stays one line of four fields whatever its title holds")
func taggedLineStaysOneLine()
// title "a\tb\nc\r"; text = ListText.render([AppFixtures.notes(7, title, at: .otherSpace)])
// text.split(separator: "\n").count == 1; text.hasSuffix("\tother Space\n")
// text.split(separator: "\t").count == 4
```

```swift
// TargetResolverTests
@Test("a window id of a window that isn't on screen is windowAway")
// resolve(.windowID(7), in: [AppFixtures.notes(7, "Groceries", at: .dock)]) == .failure(.windowAway(7))

@Test("an app name finds its first window on screen")
// notes = AppEntry(pid: 200, bundleID: "com.apple.Notes", name: "Notes",
//   windows: [AppFixtures.window(7, "Docked", at: .dock), AppFixtures.window(8, "Here")])
// try resolve(.appName("notes"), in: [notes]).get().window.id == 8

@Test("an app whose windows are all off screen is noSuchApp")
// resolve(.appName("Notes"), in: [AppFixtures.notes(7, "G", at: .hiddenApp)]) == .failure(.noSuchApp("Notes"))
```

- In `CLIFailureTests`' message table, add
  `(.windowAway(7), "window 7 isn't on the Mac's screen. Run 'sashwire' and pick it to bring it there.")`.
- In `WindowFollowTests`, add
  `@Test("a window that isn't on screen is never followed to")`. The
  shown window is `ResolvedWindow(app: AppFixtures.notes(7, "Groceries"), window: …)`.
  - With `apps = [Notes with windows 9 (at .dock) and 10]`, `newWindow`
    finds window 10.
  - With only window 9, it finds nil.

- [ ] **Step 2: Run `PlaceTextTests`, `ListTextTests`,
  `TargetResolverTests`, `CLIFailureTests` and `WindowFollowTests`.**
  Expected: compile errors for `PlaceText`, `tag:` and `windowAway`.

- [ ] **Step 3: Implement per Interfaces.**
  - `PickerText.swift` must stay ≤ 400 lines (389 before this task):
    the layout and its constant live in `PlaceText.swift`, and
    `PickerText` only calls them. Change no member's visibility to get
    there. If `PickerText.swift` still can't stay ≤ 400 lines, stop and
    report BLOCKED.
  - In `TargetResolver`, the id lookup stays as it is; check `place`
    only after the window is found.

- [ ] **Step 4: Run the five suites, then `SashwireCLITests`.** Expected:
  PASS.

- [ ] **Step 5: Run the gate and commit**
  `feat: tag off-screen windows in the CLI`.

---

### Task 4: Ask before bringing a window here

**Files:**
- Modify: `Sources/SashwireCLI/WindowPicker.swift`,
  `Sources/SashwireCLI/PlaceText.swift`,
  `Sources/SashwireCLI/ShowFlow+Picker.swift` (`windowCommand`),
  `Sources/SashwireCLI/ShowFlow+Switch.swift` (`showWindow`)
- Create: `Tests/SashwireCLITests/WindowPickerAskTests.swift`
- Modify (tests): `Tests/SashwireCLITests/PickerFlowTests+Steps.swift`

**Interfaces:**
- Consumes:
  - Task 3's `PlaceText`, `AppFixtures.notes(_:_:at:)` and
    `AppFixtures.window(_:_:at:)`;
  - `PickerNotice(text:suffix:)`;
  - Task 1's `BringHere` and `PaneSize.bringHere: BringHere?`.
- Produces:
  - **`PlaceText`**
    - `static let askKeys = " Enter: show · Esc: back"`.
    - `static func ask(_ place: WindowPlace) -> PickerNotice` returns
      `PickerNotice(text: <the place's ask text>, suffix: askKeys)`.
  - **`WindowPicker` state**
    - `private(set) var asking: ResolvedWindow?`.
  - **`WindowPicker.handle(_:terminalRows:)`** keeps its signature. Its
    new body is:
    ```swift
    let open = asking
    asking = nil
    return asked(handled(command, terminalRows: terminalRows), of: command, open: open)
    ```
    - The old body becomes
      `private mutating func handled(_ command: PickerCommand, terminalRows: Int) -> PickerOutcome`,
      unchanged.
    - `private mutating func asked(_ outcome: PickerOutcome, of command: PickerCommand, open: ResolvedWindow?) -> PickerOutcome`
      behaves as follows, in order:
      1. With an ask open, `.choose` gives `.bringHere(open)` and `.back`
         gives `.redraw`.
      2. Otherwise, a `.show(window)` whose window has a place gives
         `.bringHere(window)` if it is `open` (compared by window id:
         the click on the asked row), and otherwise sets
         `asking = window` and gives `.redraw`.
      3. Any other outcome passes through. So Esc back to a window whose
         listed place is still on screen gives `.show`, never
         `.bringHere`.
  - **Other `WindowPicker` changes**
    - `page(terminalRows:)` puts
      `asking.flatMap { $0.window.place.map(PlaceText.ask) } ?? notice`
      in the header.
    - `listed(_:)` relists `asking` by id. The ask closes when the
      window is gone or no longer has a place.
    - `refused(_:)` and `note(_:)` close the ask.
  - **`PickerOutcome`** gains `case bringHere(ResolvedWindow)`, doc:
    "Shows the window the person agreed, in the ask, to bring onto the
    Mac's screen". Only `asked` returns it.
  - **`ShowFlow.showWindow(_:origin:followNotice:bringHere:_:)`** gains
    `bringHere: BringHere? = nil`, before `state`. It sends
    `.show(PaneSize(windowID: pane.windowID, pixelWidth: pane.pixelWidth, pixelHeight: pane.pixelHeight, bringHere: bringHere))`.
    `ShownWindow.pane` keeps the pane without it, so the resize check
    in `ShowFlow+Loop` (`pane != shown.pane`) is unchanged and no
    resize carries it.
  - **`windowCommand`** (`ShowFlow+Picker`): `.show(window)` and
    `.bringHere(window)` both call one new private helper,
    `shown(_ window: ResolvedWindow, bringHere: BringHere?, _ state: inout ShowState) async throws(ShowEnd) -> PickStep`.
    It calls `showWindow(window, origin: .picker, bringHere: bringHere, &state)`
    and returns `state.shown == nil ? .drawn : .left`, keeping today's
    comment. `.show` passes nil; `.bringHere` passes `.agreed`.
  - No other caller passes `bringHere`: `startSession` (`sashwire show`
    and launch), the follow, and Esc back (a `.show` outcome) all send
    it nil. Where the app refuses such a show before its first frame,
    `handleServerError` acts as today: a show from the picker, Esc back
    included, reopens the picker with the refusal; any other origin
    ends the run with it. Nothing changes there.

- [ ] **Step 1: Write the failing tests**

`WindowPickerAskTests` (`@Suite("Window picker: asking before bringing a window here")`).
The fixtures:

- `docked = AppFixtures.notes(7, "Groceries", at: .dock)`;
- `listing = [AppFixtures.safari, docked]`, in this order: the tests
  rely on it (row 2 is Safari, row 3 is Notes). Select the docked row
  with `.move(1)`.
- `rows = 24`.

```swift
@Test("Enter on a tagged row asks in the header and shows nothing")
// handle(.choose) == .redraw; page(terminalRows: rows).notice == PlaceText.ask(.dock)

@Test("Enter again shows the asked window, with the person's agreement")
// .choose, .choose → .bringHere(ResolvedWindow(app: docked, window: docked.windows[0]))

@Test("Esc closes the ask and shows nothing; the next Enter asks again")
// .choose; handle(.back) == .redraw; page().notice == nil; handle(.choose) == .redraw

@Test("any other command closes the ask and does what it does", arguments: [PickerCommand.move(-1), .type("x")])
// .choose then command → asking == nil, notice not the ask

@Test("a click on the asked row shows it; a click on another row closes the ask")
// Rows: 0 header, 1 filter, 2 Safari, 3 Notes. .move(1), .choose (asks for 7)
// handle(.click(row: 3)) == .bringHere(window 7)
// .choose (asks again); handle(.click(row: 2)) == .show(Safari's window); asking == nil

@Test("a row on screen shows at once")
// select Safari: handle(.choose) == .show(…safari…)

@Test("Esc back to a window now in the Dock asks first, then Enter shows it")
// picker.returnWindow = ResolvedWindow(app: AppFixtures.notes(7, "Groceries"), window: …)
// picker.listed(listing)  // relists it with place .dock
// handle(.back) == .redraw; notice == PlaceText.ask(.dock); handle(.choose) == .bringHere(relisted)

// Review Focus 1.
@Test("Esc back before the list arrives shows without agreement; only the ask's confirmation agrees")
func escBackCarriesNoAgreement()
// returnWindow = ResolvedWindow(app: AppFixtures.notes(7, "Groceries"), window: …); no list yet
// handle(.back) == .show(returnWindow)  // not .bringHere: the app decides
// picker.listed(listing); .move(1); handle(.choose) == .redraw; handle(.choose) == .bringHere(window 7)

// Review Focus 2.
@Test("a list arriving during the ask keeps it on the same window")
func askSurvivesRelist()
// .choose (asks for 7); picker.listed([AppFixtures.notes(9, "New", at: .dock), AppFixtures.safari, docked])
// handle(.choose) == .bringHere(window 7)

// Review Focus 2.
@Test("a list that changes the asked window's place changes the ask's text")
func askFollowsPlace()
// .choose (asks for 7 in the Dock); let hidden = AppFixtures.notes(7, "Groceries", at: .hiddenApp)
// picker.listed([AppFixtures.safari, hidden]); page(terminalRows: rows).notice == PlaceText.ask(.hiddenApp)
// handle(.choose) == .bringHere(ResolvedWindow(app: hidden, window: hidden.windows[0]))

@Test("the ask ends when its window leaves the list or comes on screen")
// .choose; listed([AppFixtures.safari]) → page().notice == nil
// .choose again on a fresh docked list; listed([AppFixtures.safari, AppFixtures.notes(7, "Groceries")]) → notice == nil

@Test("a notice from the session closes the ask")
// .choose; note(PickerNotice(text: "x")); asking == nil; page().notice == PickerNotice(text: "x")

@Test("each place has its ask", arguments: WindowPlace.allCases)
// PlaceText.ask(place).suffix == " Enter: show · Esc: back"; text as in Global Constraints;
// CellWidth.of(text + suffix) <= 80
```

Add these tests to `PickerFlowTests+Steps.swift`:

```swift
// The spec's "Asking": nothing is sent before the second Enter, and
// only that show says the person agreed.
@Test("Enter on a row in the Dock asks first; only the second Enter shows it, agreed")
func askBeforeShow() async throws
// fake = FakeLink([], then: .staysOpen); (flow, start) = Rig.steps(over: fake); var state = start
// try await flow.enterWindowList(&state)
// try await flow.handleServerMessage(.listReply(1, [AppFixtures.notes(7, "Groceries", at: .dock)]), &state)
// try await flow.read(Data("\r".utf8), &state)
// state.shown == nil; state.picker.asking?.window.id == 7
// try await flow.read(Data("\r".utf8), &state)
// await fake.waitForSent { $0.contains { if case .show(let pane) = $0 { pane.windowID == 7 } else { false } } }
// the sent show's pane == PaneSize(windowID: 7, …, bringHere: .agreed); state.shown?.pane?.bringHere == nil

// Review Focus 1.
@Test("Esc back before the list arrives sends its show without agreement")
func escBackSendsNoAgreement() async throws
// As `WindowHintTests.Return.escapeBackRecounts`: PickerRig.steps(over: fake, in: terminal),
// kitty modes and keys; showWindow(ShowRig.window, origin: .picker); lastFrame set;
// pickAnother(&state); no list answer; read(PickerSwitchTests.kittyEscape)
// await fake.waitForSent { two .show messages }; both have bringHere == nil
```

- [ ] **Step 2: Run `WindowPickerAskTests` and `PickerFlowTests`.**
  Expected: compile errors for `asking`, `PlaceText.ask` and
  `.bringHere`.

- [ ] **Step 3: Implement per Interfaces.**
  - The ask texts are fixed in Global Constraints.
  - Keep `chosen` and `clicked` as they are.
  - Document `asking`: "The tagged window the header asks about, shown
    by Enter; nil when no ask is open".

- [ ] **Step 4: Run `SashwireCLITests`.** Expected: PASS. Existing picker
  tests pass unchanged: no row they use has a place.

- [ ] **Step 5: Run the gate and commit**
  `feat: ask before bringing a window here`.

---

### Task 5: Bring a window here and send it back

**Files:**
- Create: `Sources/SashwireAppCore/BroughtWindows.swift`,
  `Sources/SashwireAppCore/WindowBringer.swift`,
  `Tests/SashwireTestSupport/FakeBringing.swift`,
  `Tests/SashwireAppCoreTests/BroughtWindowsTests.swift`,
  `Tests/SashwireAppCoreTests/WindowBringerTests.swift`
- Modify: `Sources/SashwireAppCore/PlaceSeams.swift` (`WindowBringing`),
  `SessionReplies.swift`, `SessionEvent.swift`,
  `Sources/SashwireMac/AXWindowPlaces.swift`
- Modify (tests): `SessionEventTests.swift`

**Interfaces:**
- Consumes:
  - Task 2's `PlaceReading`, `FakePlaces` and `CatalogWindow.place`;
  - `FocusTarget`, `AXStep`, `WindowFrameReading`, `PollSleeper`,
    `SessionLog`, `Refusal` and `WindowSnapshot`.
- Produces:
  - **`WindowBringing`** (public protocol, `Sendable`) in
    `PlaceSeams.swift`:
    - `func unminimise(_ target: FocusTarget) async -> AXStep`;
    - `func minimise(_ target: FocusTarget) async -> AXStep`;
    - `func unhide(pid: Int32) async -> AXStep`;
    - `func hide(pid: Int32) async -> AXStep`.
  - **`AXWindowPlaces`** also conforms to `WindowBringing`:
    - minimise and un-minimise set `kAXMinimizedAttribute` (`true as CFBoolean`
      and `false as CFBoolean`) on `AXElements.sharedWindow(target)`'s
      window, on the `places` queue;
    - hide and unhide call `NSRunningApplication.unhide()` and `hide()`
      on the main actor;
    - a false result, or a missing app or window, is `.failed`.
  - **`BroughtChange`** (internal):
    `struct BroughtChange: OptionSet, Equatable, Sendable { let rawValue: UInt8 }`
    with `static let unminimised` (1 << 0) and `unhidApp` (1 << 1).
  - **`Brought`** (internal): `struct Brought: Sendable { let snapshot: WindowSnapshot; let change: BroughtChange }`.
  - **`BroughtWindows`** (internal `final class`, `Sendable`, a `Mutex`
    over its records):
    - `func join(_ target: FocusTarget, change: BroughtChange)` counts a
      share and keeps `change`.
    - `func leave(_ target: FocusTarget) -> BroughtChange` counts a share
      gone and returns what to send back now:
      - `.unminimised` when this was the window's last share and a show
        un-minimised it;
      - `.unhidApp` when no share of any window of the pid remains and a
        show unhid the app.
    - `func sendable(_ change: BroughtChange, of target: FocusTarget) -> BroughtChange`
      returns the part of `change` no share stands in the way of now.
    - `func forget(_ change: BroughtChange, of target: FocusTarget)`
      drops the kept change once it was sent back or given up, unless a
      share stands in the way.
  - **`BringDependencies`** (internal struct):
    `places: any PlaceReading`, `bringing: any WindowBringing`,
    `reader: any WindowFrameReading`, `windows: BroughtWindows`,
    `sleeper: any PollSleeper`, `log: any SessionLog`.
  - **`WindowBringer`** (internal struct, `Sendable`):
    - `init(using: BringDependencies)`;
    - `static let onScreenTries = 20`;
      `static let onScreenWait: Duration = .milliseconds(100)`;
      `static let sendBackTries = 3`;
      `static let sendBackWait: Duration = .milliseconds(200)`.
    - `func bring(_ window: CatalogWindow) async throws(Refusal) -> Brought`
      first acts by place:
      - nil: no action;
      - `.dock`: un-minimise;
      - `.hiddenApp`: unhide, then read `places.minimisedState(of:)`
        and un-minimise when it is `.minimised` (`.hiddenApp` wins over
        `.dock`, Task 2). The change records both, so putting back
        minimises, then hides;
      - `.otherSpace`: throws `SessionReplies.noSuchWindow(id)` and
        changes nothing. This is Part 1 only; Task 11 replaces it.

      Then it waits for the window on screen:
      - It reads `reader.snapshot`. A window with a place is read again
        every `onScreenWait`, up to `onScreenTries` more times. A window
        with no place is read once.
      - Success joins `windows` with the change and returns the snapshot.

      It fails as follows. In every case, what was changed is sent back
      first, and nothing is joined.
      - Read error: `SessionReplies.placing(error)`.
      - A window with no place that isn't found: `noSuchWindow(id)`.
      - A failed step, a wait that ends, or a sleep that throws:
        `SessionReplies.notBroughtHere`.
    - `func leave(_ target: FocusTarget) async` gets `windows.leave` and
      sends back whatever it returns. The tries:
      - run in an unstructured `Task`, as `WindowFitter.restore` does;
      - up to `sendBackTries`, `sendBackWait` apart;
      - each try sends back only `windows.sendable(…)`: minimise first,
        then hide;
      - they stop when nothing is left;
      - when every try fails, log `.windowNotSentBack(windowID:)`;
      - then `forget`. If a share joined meanwhile, nothing is
        forgotten: that share's `leave` sends back later.
    - The failure paths of `bring` use the same tries.
  - `SessionReplies.notBroughtHere` and `SessionEvent.windowNotSentBack(windowID: UInt32)`,
    with the texts from Global Constraints.
  - **`FakeBringing: WindowBringing`** (public final class):
    - `init(unminimise: [AXStep] = [], minimise: [AXStep] = [], unhide: [AXStep] = [], hide: [AXStep] = [], noting: @escaping @Sendable (BringCall) -> Void = { _ in })`.
      Each list answers in order, its last for good; an empty list
      answers `.succeeded`. `noting` sees each call before it answers.
    - `public enum BringCall: Equatable, Sendable { case unminimise(UInt32), minimise(UInt32), unhide(Int32), hide(Int32) }`.
    - Records `calls: [BringCall]`.

- [ ] **Step 1: Write the failing tests**

In `BroughtWindowsTests`, `t42 = FocusTarget(pid: 100, windowID: 42)`
and `t43 = FocusTarget(pid: 100, windowID: 43)`.

```swift
@Test("a window's last share gets back what bringing it changed")
// join(t42, change: .unminimised); join(t42, change: []); leave(t42) == []; leave(t42) == .unminimised

@Test("an app is hidden again only when no share of any of its windows remains")
// join(t42, [.unhidApp]); join(t43, []); leave(t42) == []; leave(t43) == .unhidApp

@Test("a window that was on screen gives nothing back")                      // join(t42, []); leave(t42) == []
@Test("leaving a window that never joined gives nothing back")               // leave(t42) == []

@Test("a share that joins while sending back stands in the way, and keeps the change")
// join(t42, .unminimised); let back = leave(t42); join(t42, [])
// sendable(back, of: t42) == []; forget(back, of: t42); leave(t42) == .unminimised

@Test("what was sent back is forgotten")
// join(t42, [.unminimised, .unhidApp]); let back = leave(t42); forget(back, of: t42)
// join(t42, []); leave(t42) == []
```

In `WindowBringerTests`, the window in the Dock is
`docked = Fixtures.window(id: 42, place: .dock)`. The other fixtures:

- `start = WindowSnapshot(frame: Fixtures.w42.frame, displays: [Fixtures.main])`;
- `t42 = FocusTarget(pid: 100, windowID: 42)`;
- `notBroughtHere = ErrorReply(code: .internal, message: "The window didn't come onto the Mac's screen.")`.

A private
`bringer(reader: [FakeReader.Answer], places: FakePlaces = FakePlaces(), bringing: FakeBringing = FakeBringing(), sleeper: FakePollSleeper = FakePollSleeper(.immediate))`
builds the `WindowBringer` and returns the fakes, the log and the
`BroughtWindows` too.

```swift
@Test("a window on screen is read once and nothing changes")
// Fixtures.w42; reader [.window(start)] → snapshot == start, change == [], calls == [], sleeper.recorded == []

@Test("a window on screen that isn't found is noSuchWindow")       // reader [.window(nil)] → noSuchWindow(42)
@Test("a read that fails is refused as placing, after sending back") // docked; [.failure(.failed)] → placing(.failed); calls [.unminimise(42), .minimise(42)]

@Test("a window in the Dock is taken out and waited for")
// docked; reader [.window(nil), .window(nil), .window(start)] → calls == [.unminimise(42)];
// change == .unminimised; sleeper.recorded == [.milliseconds(100), .milliseconds(100)]

@Test("a hidden app's minimised window is unhidden, then taken out of the Dock, and put back both ways")
// Fixtures.window(id: 42, place: .hiddenApp); places minimised: [42: .minimised]
// → calls == [.unhide(100), .unminimise(42)]; change == [.unhidApp, .unminimised]
// await leave(t42) → calls == [.unhide(100), .unminimise(42), .minimise(42), .hide(100)]

@Test("a hidden app's window that isn't minimised is only unhidden")
// Fixtures.window(id: 42, place: .hiddenApp) → [.unhide(100)], .unhidApp; places.minimisedReads == [t42]

@Test("a window that isn't on screen within 2 s is sent back and refused")
// docked; reader [.window(nil)] → throws notBroughtHere; calls == [.unminimise(42), .minimise(42)]
// sleeper.recorded == Array(repeating: .milliseconds(100), count: 20)

@Test("a step that fails sends back the steps before it")
// Fixtures.window(id: 42, place: .hiddenApp), minimised [42: .minimised], FakeBringing(unminimise: [.failed])
// → notBroughtHere; calls == [.unhide(100), .unminimise(42), .hide(100)]
// reader.requested == []

// Task 11 replaces this test.
@Test("a window on another Space isn't brought here yet")
// Fixtures.window(id: 42, place: .otherSpace) → noSuchWindow(42); calls == []; reader.requested == []

@Test("the last share's leave sends the window back")
// bring(docked) with reader [.window(start)]; await leave(t42) → calls == [.unminimise(42), .minimise(42)]

// Review Focus 3.
@Test("hiding waits for the last share of any of the app's windows")
func hideWaitsForAppsLastShare()
// reader [.window(start)]; bring(Fixtures.window(id: 43, place: .hiddenApp)); bring(Fixtures.w42)
// leave(FocusTarget(pid: 100, windowID: 43)) → calls == [.unhide(100)]
// leave(t42) → calls == [.unhide(100), .hide(100)]

@Test("a share that joins while sending back stops the tries and keeps the change")
func joinDuringSendBack()
// gate = Gate(.held); FakeBringing(minimise: [.failed, .succeeded]); sleeper FakePollSleeper(.held(gate))
// bring(docked) with reader [.window(start)]; let leaving = Task { await bringer.leave(t42) }
// await gate.waitForArrivals(1); _ = try await bringer.bring(Fixtures.w42); gate.release(); await leaving.value
// calls == [.unminimise(42), .minimise(42)]; log.events == []
// await bringer.leave(t42)   // the second share's: the change was kept for it
// calls == [.unminimise(42), .minimise(42), .minimise(42)]

@Test("a send back that keeps failing is logged by window number")
// FakeBringing(minimise: [.failed]); bring(docked); leave(t42)
// calls.filter { $0 == .minimise(42) }.count == 3; sleeper.recorded == [.milliseconds(200), .milliseconds(200)]
// log.events == [.windowNotSentBack(windowID: 42)]

// Review Focus 4.
@Test("cancelling the wait still sends the window back")
func cancelledWaitSendsBack()
// sleeper FakePollSleeper(.stepped); reader [.window(nil)]
// let task = Task { () -> ErrorReply? in
//     do throws(Refusal) { _ = try await bringer.bring(docked); return nil } catch { return error.reply } }
// await sleeper.waitForPark(); task.cancel()
// await task.value == notBroughtHere; calls == [.unminimise(42), .minimise(42)]
```

In `SessionEventTests`' table, add
`(.windowNotSentBack(windowID: 42), "window 42 not sent back")`.

- [ ] **Step 2: Run `BroughtWindowsTests`, `WindowBringerTests` and
  `SessionEventTests`.** Expected: compile errors for the new types.

- [ ] **Step 3: Implement per Interfaces.**
  - `bring` and `leave` each stay under 50 lines: split the act, wait
    and send-back steps into private functions.
  - Document the wait (`onScreenTries` × `onScreenWait` = 2 s) and the
    order of sending back.
  - Implement the Mac adapter's four writes; it is ungated, so keep it
    to the calls.

- [ ] **Step 4: Run the three suites, then `SashwireAppCoreTests`.**
  Expected: PASS.

- [ ] **Step 5: Run the gate and commit**
  `feat: bring windows here and send them back`.

---

### Task 6: Bring a window here when it is shown

**Files:**
- Modify: `Sources/SashwireAppCore/SharePlanner.swift`,
  `ShareController.swift` (`startSharing`, new `startCapture`),
  `SessionState.swift` (`ActiveShare`), `SessionDependencies.swift`,
  `SessionReplies.swift` (`notAgreed`);
  `Sources/SashwireApp/AppDelegate.swift`
- Create: `Tests/SashwireAppCoreTests/AppSessionTests+BringHere.swift`
- Modify (tests): `SessionRig.swift`, `SessionStateTests.swift` (both
  sites that build `ActiveShare`), `AppServerTests.swift`,
  `Tests/SashwireEndToEndTests/EndToEndTests.swift`

**Interfaces:**
- Consumes:
  - Task 2's `CatalogFilter.candidate` and `CatalogPlaces.placed(_:reads:)`;
  - Task 5's `WindowBringer`, `BringDependencies`, `BroughtWindows`,
    `FakeBringing` and `WindowBringing`;
  - Task 1's `PaneSize.bringHere: BringHere?` (`.agreed`, or nil for
    not agreed).
- Produces:
  - **`SessionReplies.notAgreed`** =
    `ErrorReply(code: .internal, message: "The window isn't on the Mac's screen. Pick it again to bring it here.")`.
  - **`SessionDependencies`**
    - a new init parameter `bringing: any WindowBringing`, after
      `places:`, with stored `public let bringing`;
    - `let broughtWindows = BroughtWindows()`;
    - in the extension beside `fitting`:
      `var bringingHere: BringDependencies { BringDependencies(places: places, bringing: bringing, reader: reader, windows: broughtWindows, sleeper: sleeper, log: log) }`.
  - **`SharePlan`** gains `var target: FocusTarget { FocusTarget(pid: window.appPID, windowID: window.id) }`.
    `window.place` is where the window came from.
  - **`SharePlanner.plan(_:)`**
    1. The checks run as today.
    2. `listedWindow`:
       - takes `CatalogFilter.candidate`;
       - places it with `CatalogPlaces.placed(_:reads: dependencies.places)`;
       - applies `CatalogFilter.window(id, in: [placed], …)`;
       - throws `noSuchWindow` when any of these finds nothing.
    3. A window with a place (`window.place != nil`) whose request's
       `bringHere` isn't `.agreed` is refused:
       `throw Refusal(reply: SessionReplies.notAgreed)`. Nothing has
       changed on the Mac yet: steps 1 and 2 only read. A window on
       screen needs no agreement.
    4. Only then `WindowBringer(using: dependencies.bringingHere).bring(window)`.
       So `bring` is never called for an off-screen window without the
       agreement.
    5. Then `placement(of snapshot: WindowSnapshot, in pane: PixelSize)`.
       It no longer reads; its `noSuchWindow` failure first calls
       `bringer.leave(target)`.
  - **`ShareController`**
    - A new `private let bringer: WindowBringer`, built in `init` from
      `dependencies.bringingHere`. `SharePlanner` builds its own the same
      way: the state is in `BroughtWindows`, shared through the
      dependencies.
    - `private func startCapture(_ plan: SharePlan, sink: FrameSink) async throws(Refusal) -> any CaptureStream`.
      When the capture can't start, it calls `leave(plan.target)`, then
      throws `SessionReplies.starting`.
    - The `isEnding` guard stops the stream, then calls `leave`.
  - **`ActiveShare`** gains `let appPID: Int32` and `let bringer: WindowBringer`.
    `stop` calls
    `await bringer.leave(FocusTarget(pid: appPID, windowID: windowID))`
    right after `fitter.restore()`, before `registry.remove`.
  - **`SessionRig.init`** gains `bringing: FakeBringing = FakeBringing()`,
    stored as `bringing`.
- Visibility changes: none.

- [ ] **Step 1: Write the failing tests**

`AppSessionTests+BringHere.swift`
(`@Suite("App session: bringing a window here", .timeLimit(.minutes(1)))`).
The fixtures:

- `docked = Fixtures.window(id: 7, pid: 200, bundleID: "com.apple.Notes", appName: "Notes", title: "Groceries", place: .otherSpace)`;
- `places = FakePlaces(minimised: [7: .minimised])`;
- `pane7 = PaneSize(windowID: 7, pixelWidth: 800, pixelHeight: 460, bringHere: .agreed)`:
  every show of an off-screen window here says the person agreed,
  except in `unagreedShowRefused`;
- `catalog FakeCatalog([docked])`;
- `notBroughtHere` as in Task 5.

```swift
@Test("showing a window in the Dock takes it out, then shares it")
// Rig([.show(pane7)], then: .staysOpen, …), reader [.window(Rig.start)]; async let served: Void = rig.session.run()
// wait .sharing(windowID: 7); bringing.calls == [.unminimise(7)]; capture.started.map(\.windowID) == [7]
// then rig.connection.hangUp(); await served. Staying open keeps the share, so no
// .minimise(7) can land before the checks.

// The spec's "Checks first". RefusedShow is a private enum in this file
// (remoteViewingOff, setupNotFinished, emptyPane) whose rig is
// Rig(..., remoteViewing: .disallowed), Rig(..., screenRecording: .denied),
// or the show of PaneSize(windowID: 7, pixelWidth: 0, pixelHeight: 460).
@Test("a show refused by a check changes nothing at the Mac",
      arguments: [RefusedShow.remoteViewingOff, .setupNotFinished, .emptyPane])
func refusedCheckChangesNothing(show: RefusedShow)
// after the error is sent: bringing.calls == []; places.minimisedReads == []

// Review Focus 1. The spec's "Asking", enforced by the app.
@Test("a show of a window off screen without the person's agreement is refused and changes nothing")
func unagreedShowRefused()
// [.show(PaneSize(windowID: 7, pixelWidth: 800, pixelHeight: 460))], no bringHere
// sent contains .error(ErrorReply(code: .internal, message:
//   "The window isn't on the Mac's screen. Pick it again to bring it here.").keyed(.window(7)))
// bringing.calls == []; capture.started.isEmpty; shareLabels() == []

@Test("a window that doesn't come on screen is sent back and the show refused")
// sleeper: FakePollSleeper(.immediate), reader [.window(nil)]
// sent contains .error(notBroughtHere.keyed(.window(7))); bringing.calls == [.unminimise(7), .minimise(7)]
// capture.started.isEmpty

@Test("a window brought here that can't be placed is sent back")
// reader [.window(WindowSnapshot(frame: docked.frame, displays: []))]
// error noSuchWindow keyed 7 ("No window with id 7 is on screen."); calls == [.unminimise(7), .minimise(7)]

@Test("a capture that can't start sends the window back")
// capture: FakeCapture(startFailure: .failed) → calls == [.unminimise(7), .minimise(7)]

@Test("ending the share puts its frame back, then sends it to the Dock")
func frameThenDock()
// window 42 in the Dock: catalog [Fixtures.window(id: 42, place: .otherSpace)], places minimised [42: .minimised]
// resizer FakeResizer(window: Fit.original); reader Fit.following(resizer)
// seen = Mutex<[Rect?]>([]); bringing FakeBringing(noting: { if $0 == .minimise(42) { seen.withLock { $0.append(resizer.frame) } } })
// show PaneSize(windowID: 42, pixelWidth: Rig.pane.pixelWidth, pixelHeight: Rig.pane.pixelHeight, bringHere: .agreed)
// await resizer.waitForSets(1); hangUp; await served
// bringing.calls == [.unminimise(42), .minimise(42)]; seen.withLock { $0 } == [Fit.original]

@Test("a window already on screen is shown as before, without agreement: nothing is brought or sent back")
// Rig([.show(Rig.pane)]) (no bringHere); after hang-up bringing.calls == []; places.minimisedReads == []
```

`SessionStateTests` gets one `private static func bringer() -> WindowBringer`
returning
`WindowBringer(using: BringDependencies(places: FakePlaces(), bringing: FakeBringing(), reader: FakeReader([.window(nil)]), windows: BroughtWindows(), sleeper: FakePollSleeper(.immediate), log: RecordingLog()))`.
Both sites that build `ActiveShare` (the stop test and the helper) pass
`appPID: 100, bringer: Self.bringer()`.

- [ ] **Step 2: Run `AppSessionTests`.** Expected: compile errors for
  `bringing:`, then failures where nothing was brought.

- [ ] **Step 3: Implement per Interfaces.**
  - Extract `startCapture` first, so `startSharing` stays ≤ 50 body
    lines.
  - `ShareController.swift` must stay ≤ 400 lines, and its type body
    ≤ 250.
  - In `AppDelegate.dependencies(registry:)`, pass one `AXWindowPlaces()`
    as both `places:` and `bringing:`.
  - Update the docs of `plan(_:)` and `ActiveShare.stop`: the window is
    brought here after the checks, only with the person's agreement,
    and sent back after the frame.

- [ ] **Step 4: Run `SashwireAppCoreTests` and `SashwireEndToEndTests`.**
  Expected: PASS.

- [ ] **Step 5: Run the gate and commit**
  `feat: bring a window here when it is shown`.

---

### Task 7: Note where a shared window came from

**Files:**
- Modify: `Sources/SashwireAppCore/ShareRegistry.swift` (`Share`, `add`),
  `MenuText.swift` (`shareLine`), `ShareController.swift` (`register`)
- Modify (tests): `MenuTextTests.swift`, `ShareRegistryTests.swift`,
  `SessionRig.swift` (`shareLabels()` copies `origin`),
  `AppSessionTests+BringHere.swift`

**Interfaces:**
- Consumes: `SharePlan.window.place` (Task 6).
- Produces:
  - `Share.origin: WindowPlace?`;
    `Share.init(id:appName:windowTitle:sshClient:origin: WindowPlace? = nil)`.
  - `ShareRegistry.add(appName:windowTitle:sshClient:origin: WindowPlace? = nil, onStop:)`.
  - `MenuText.shareLine(_:)` appends the place's menu note right after
    the quoted title. Notes are listed in Global Constraints.

- [ ] **Step 1: Write the failing tests**

```swift
// MenuTextTests
@Test("a share's line says where its window came from", arguments: [
    (WindowPlace.dock, #"Notes — "Groceries" from the Dock   ssh 10.0.0.12"#),
    (.hiddenApp, #"Notes — "Groceries" from a hidden app   ssh 10.0.0.12"#),
    (.otherSpace, #"Notes — "Groceries" from another Space   ssh 10.0.0.12"#)])
func originNote(place: WindowPlace, line: String)
// MenuText.shareLine(Share(id: 1, appName: "Notes", windowTitle: "Groceries",
//   sshClient: Self.laptop, origin: place)) == line
// The suite's verified laptop: a reported client would add " (unverified)".

// ShareRegistryTests
@Test("a share keeps where its window came from")
// add(…, origin: .dock, onStop: { _ in }) → current().first?.origin == .dock
```

In `AppSessionTests.BringHere`, the first test also expects, before
its hang-up,
`shareLabels() == [Share(id: 0, appName: "Notes", windowTitle: "Groceries", sshClient: .reported(nil), origin: .dock)]`.

- [ ] **Step 2: Run `MenuTextTests`, `ShareRegistryTests` and
  `AppSessionTests`.** Expected: compile errors for `origin`.

- [ ] **Step 3: Implement per Interfaces.**
  - `register` passes `origin: window.place`.
  - Update `shareLine`'s doc example.

- [ ] **Step 4: Run `SashwireAppCoreTests`.** Expected: PASS.

- [ ] **Step 5: Run the gate and commit**
  `feat: note where a shared window came from`.

---

### Task 8: End a share when its window leaves the screen

**Files:**
- Modify: `Sources/SashwireAppCore/FrameSink.swift` (`CaptureEnd`),
  `CaptureTracker.swift` (`run`), `SessionReplies.swift` (`leftScreen`,
  `ended`), `ShareController.swift` (`startWorkers`, new `isAway`)
- Modify (tests): `CaptureTrackerTests.swift` (the `track` helper gains
  `away: Bool = false`), `AppSessionTests+Ending.swift`

**Interfaces:**
- Consumes: Task 2's `CatalogFilter.candidate`.
- Produces:
  - `CaptureEnd.leftScreen`, documented as "The shared window went to
    the Dock, its app was hidden, or it went to another Space."
  - `SessionReplies.leftScreen = ErrorReply(code: .internal, message: "The window went to the Dock or another Space.")`.
    `ended(.leftScreen)` returns it.
  - `CaptureTracker.run(from:pane:panel:apply:sink:wakes:away:)` gains a
    last parameter `away: @escaping @Sendable () async -> Bool = { false }`.
    On `.act(.closed)` it asks `away()`:
    - if the task was cancelled meanwhile, it returns;
    - if `away()` is true, it calls `sink.end(.leftScreen)`;
    - otherwise it calls `sink.end(.windowClosed)`.
  - `ShareController.isAway(_ windowID: UInt32) async -> Bool` (private)
    reads `dependencies.catalog.windows()`.
    - It is true only when `CatalogFilter.candidate(windowID, in:, excludingBundleID:)`
      finds the window **and** its `place != nil`: the catalog has it
      off screen. A window the catalog still has on screen hasn't gone
      to the Dock, so it ends as closed, as today.
    - Part 1 still covers other Spaces: the raw catalog marks every
      off-screen window `.otherSpace`.
    - A catalog that fails counts as closed.

- [ ] **Step 1: Write the failing tests**

```swift
// CaptureTrackerTests
@Test("a window that went off screen ends the capture as left the screen")
// track([.window(nil)], away: true) → events == [.ended(.leftScreen)]
@Test("a window that is nowhere still ends as closed")
// track([.window(nil)], away: false) → [.ended(.windowClosed)]
```

- In `AppSessionTests.Ending`:
  - Add
    `static let leftScreen = ErrorReply(code: .internal, message: "The window went to the Dock or another Space.")`.
  - Add `(.leftScreen, leftScreen)` to `captureEndEndsShare`'s arguments.
  - Add
    `@Test("a shared window that goes to the Dock ends its share as gone away, not closed")`.
    - Use `catalog: FakeCatalog(sequence: [[Fixtures.w42], [Fixtures.window(id: 42, place: .otherSpace)]])`
      and `reader: [.window(Rig.start), .window(nil)]`, with a sleeper
      that returns at once.
    - Pass `sleeper: FakePollSleeper(.immediate)`: the planner's read
      takes `Rig.start` and the tracker's first read takes nil.
    - The sent messages contain
      `.error(Self.leftScreen.keyed(.window(42)))`.
    - The stream's `stopCount == 1`.
  - `AppSessionTests.Ending.trackerEndsClosedWindow` and
    `AppSessionTests.Changes.resizeEndsShare` (`.window(nil)` argument)
    stay unchanged and must pass: the rig's catalog keeps window 42 on
    screen, so they still end as closed.

- [ ] **Step 2: Run `CaptureTrackerTests` and `AppSessionTests`.**
  Expected: compile errors for `.leftScreen` and `away:`.

- [ ] **Step 3: Implement per Interfaces.**
  - `startWorkers` passes `away: { await isAway(share.windowID) }`.
  - Add `.leftScreen` to every switch the compiler names.

- [ ] **Step 4: Run `SashwireAppCoreTests`.** Expected: PASS.

- [ ] **Step 5: Run the gate and commit**
  `feat: end a share when its window goes away`.

---

### Task 9: Document the Dock and hidden apps

**Files:** `README.md`, `docs/SECURITY-MODEL.md`.

**Interfaces:**
- Consumes: the names and tests from Tasks 1–8.
- Produces: docs only.

**`README.md`**
- After the picker paragraph that ends "`+1 window, prefix w`.", add a
  paragraph covering:
  - windows in the Dock and of hidden apps are listed after their app's
    windows, tagged `in Dock` or `hidden` (`sashwire list` adds the tag
    as a fourth field);
  - Enter asks once in the title row, saying what will change on the
    Mac's screen; a second Enter brings the window there and shows it,
    and Esc goes back;
  - when it stops being shown, after going back to its old size, the
    window goes back to the Dock or its app is hidden again;
  - if the window is minimised, hidden or moved to another Space while
    shown, the pane says so and the picker comes back;
  - `sashwire show` refuses such a window by id, and takes an app's
    first window on screen by name;
  - this is checked on macOS 26 only, and is untested on macOS 15.
- In "Not yet", the bullet "Windows on another Space, or minimized to the
  Dock…" becomes:
  "**Windows on another Space or in full screen.** The picker lists
  windows on screen, in the Dock and of hidden apps."

**`docs/SECURITY-MODEL.md`**
- "What it protects", the person at the Mac bullet. Add: "Showing a
  window in the Dock or of a hidden app brings it onto their screen,
  after the pane asks; the menu says where it came from, and it goes
  back when its last share ends."
- §3, the row "Only a window Sashwire would list can be shared":
  - The text becomes: "normal layer, not Sashwire's own, at least 40
    points a side, and on screen, or in the Dock or of a hidden app with
    a title that isn't blank".
  - Code: `CatalogFilter.isCandidate`, `CatalogPlaces`, and
    `SharePlanner.listedWindow(_:)`.
  - Tests: add `CatalogFilterPlaceTests` and `CatalogPlacesTests`.
- §3, a new row after it. Text:
  - "A window in the Dock or of a hidden app is brought onto the screen
    only after every check of the show passed, and only when the show
    says the person agreed in the pane's ask (`bringHere`); a show
    without it is refused before anything changes. The agreement isn't
    tied to a place: the ask shows the row's place as last listed, and
    a list that arrives during the ask updates its text. A minimised
    window of a hidden app is tagged hidden, so its ask says every
    window of the app shows. It is waited for at most 2 s. One that
    doesn't come is sent back and the show refused."
  - "When its last share ends, after its frame is put back, it goes back
    to the Dock. Its app is hidden again once no share of any of its
    windows remains. Three tries; the window number is logged if all
    fail."
  - "A crash leaves it out."
  - Code: `WindowBringer.swift`, `BroughtWindows.swift`, and
    `SessionState.swift` (`ActiveShare.stop`).
  - Tests: `WindowBringerTests.*`, `BroughtWindowsTests.*`, and
    `AppSessionTests.BringHere.refusedCheckChangesNothing`,
    `.unagreedShowRefused`, `.frameThenDock`, and
    `WindowPickerAskTests.askFollowsPlace`.
- §4, the menu row: add "and where its window came from", plus the test
  `MenuTextTests.originNote`.
- Known limit 10, "Titles with remote viewing off": add "The list also
  carries titles of windows that aren't on screen, such as a minimised
  chat." Don't add a new limit after limit 19, which the splits pull
  request edits.

- [ ] **Step 1: Edit both files as above.** Use the actual test function
  names from Tasks 2–8.
- [ ] **Step 2: Run the gate.** `scripts/test.sh` runs the public-tree
  check on the docs. Expected: PASS.
- [ ] **Step 3: Commit** `docs: document the Dock and hidden apps`.

### Finish Part 1

- Part 1 is one pull request: Tasks 1–9.
- After merging, the owner can run the research's §7 checks 9, 10.1–10.3
  and 11 (Dock and hidden rows).

---

## Part 2: other Spaces and full screen

### Task 10: List windows on other Spaces

**Files:**
- Modify: `Sources/SashwireAppCore/CatalogFilter.swift` (delete
  `isListedPlace` and the place rule), `LaunchRunner.swift`
  (`listedEntry(of:)`)
- Modify (tests): `CatalogFilterPlaceTests.swift`,
  `AppSessionTests+Launch.swift`

**Interfaces:**
- Consumes: Task 2's filter.
- Produces:
  - `CatalogFilter.apps` and `window` list `.otherSpace` windows under
    the same per-window rules, so full-screen windows are listed too.
  - `LaunchRunner.listedEntry(of:)` returns the app's entry with only
    its windows where `place == nil`, or nil when it has none. A launch
    neither ends its wait on, nor replies with, a window off screen.

- [ ] **Step 1: Write the failing tests**
  - Replace Task 2's "windows on another Space aren't listed yet" with
    `@Test("windows on another Space are listed after their app's windows on screen")`:
    `[Fixtures.window(id: 2, title: "Away", place: .otherSpace), Fixtures.w42]`
    lists windows 42, then 2 with `place == .otherSpace`, and
    `CatalogFilter.window(2, …) != nil`.
  - In `AppSessionTests.Launch`, add
    `@Test("a launched app's windows on other Spaces neither end the wait nor go in its reply")`:
    - `away = Fixtures.window(id: 8, pid: 77, bundleID: "com.apple.Notes", appName: "Notes", title: "Elsewhere", place: .otherSpace)`;
    - `catalog: FakeCatalog(sequence: [[away], [away, Self.notesWindow]])`;
    - `sleeper.recorded == [LaunchRunner.openLimit, .milliseconds(250)]`;
    - the last sent message is `.launchReply(1, Self.notesEntry)`.

- [ ] **Step 2: Run `CatalogFilterPlaceTests`.** Expected: FAIL: the
  other-Space window isn't listed. The new launch test passes as yet,
  because Part 1's filter drops `.otherSpace`; Step 3 shows it failing.

- [ ] **Step 3: Delete `isListedPlace` and the place rule, then run
  `CatalogFilterPlaceTests` and `AppSessionTests`.** Expected:
  `CatalogFilterPlaceTests` passes; the launch test FAILS, because the
  first check replies with window 8.
  - Update `CatalogFilter`'s doc.
  - `WindowBringer` still refuses `.otherSpace` until Task 11: a show
    gets `noSuchWindow`, and the CLI asks first in any case.

- [ ] **Step 4: Filter `LaunchRunner.listedEntry(of:)` per Interfaces,
  then run `SashwireAppCoreTests`.** Expected: PASS.

- [ ] **Step 5: Run the gate and commit**
  `feat: list windows on other Spaces`.

---

### Task 11: Bring a window from another Space

**Files:**
- Modify: `Sources/SashwireAppCore/WindowBringer.swift`
  (`BringDependencies`, the `.otherSpace` case),
  `SessionDependencies.swift` (`bringingHere`), `SessionReplies.swift`
- Modify (tests): `WindowBringerTests.swift`, `SessionStateTests.swift`,
  `AppSessionTests+BringHere.swift`

**Interfaces:**
- Consumes:
  - `WindowFocusing.activate(_ target: FocusTarget) async -> AXStep`
    (`dependencies.input.focus`);
  - `FakeFocus(states: [], activate:)`, with `calls` that contain
    `.activate`.
- Produces:
  - `BringDependencies` gains `focus: any WindowFocusing`, and
    `bringingHere` passes `input.focus`.
  - **`SessionReplies.spaceNotSwitched`**:
    `ErrorReply(code: .internal, message: "Turn on Mission Control's \"switch to a Space with open windows\" setting. The Mac may have switched Space.")`.
  - **`bring` for `.otherSpace`**
    - It calls `focus.activate(target)`.
    - `.failed` is refused as `notBroughtHere`.
    - Otherwise it waits as for the Dock. A wait that ends without the
      window, or a sleep that throws (a cancelled wait), is refused as
      `spaceNotSwitched`: the Mac may have switched.
    - The change is always empty: nothing is recorded, so the Mac is
      never switched back.

- [ ] **Step 1: Write the failing tests** (they replace Task 5's
  "a window on another Space isn't brought here yet")

```swift
@Test("a window on another Space makes its app frontmost and waits for the Mac to switch")
// Fixtures.window(id: 42, place: .otherSpace); reader [.window(nil), .window(start)]
// focus.calls == [.activate]; change == []; bringing.calls == []

@Test("when the Mac doesn't switch within 2 s, the refusal names the setting and nothing is switched back")
// reader [.window(nil)] → throws spaceNotSwitched; focus.calls == [.activate]; bringing.calls == []
// sleeper.recorded == Array(repeating: .milliseconds(100), count: 20); leave(t42) changes nothing

@Test("an app that can't be made frontmost is refused as not brought here")
// FakeFocus(states: [], activate: .failed) → notBroughtHere; reader.requested == []

@Test("a cancelled wait for the Mac to switch is refused as not switched")
// sleeper FakePollSleeper(.stepped); reader [.window(nil)]; task as in cancelledWaitSendsBack
// await sleeper.waitForPark(); task.cancel(); await task.value == spaceNotSwitched; bringing.calls == []
```

In `AppSessionTests.BringHere`, add
`@Test("showing a window on another Space activates its app and notes it in the menu")`:

- the show is `pane7`, which carries `bringHere: .agreed`, with
  `then: .staysOpen` and a hang-up at the end, as the first test;
- `FakePlaces()` leaves the window `.otherSpace`;
- `focus.calls.contains(.activate)`;
- `shareLabels().first?.origin == .otherSpace`.

- [ ] **Step 2: Run `WindowBringerTests` and `AppSessionTests`.**
  Expected: FAIL (`noSuchWindow` for other Space).

- [ ] **Step 3: Implement per Interfaces.**
  - In `SessionStateTests.bringer()`, the `BringDependencies` gains
    `focus: FakeFocus(states: [])`: one line.

- [ ] **Step 4: Run `SashwireAppCoreTests`.** Expected: PASS.

- [ ] **Step 5: Run the gate and commit**
  `feat: bring a window from another Space`.

---

### Task 12: Document windows on other Spaces

**Files:** `README.md`, `docs/SECURITY-MODEL.md`.

**`README.md`**
- Extend Task 9's paragraph:
  - windows on other Spaces and in full screen are tagged `other Space`;
  - showing one makes its app frontmost, so the Mac switches to a Space
    with its windows. That needs "When switching to an application,
    switch to a Space with open windows for the application" on, in
    System Settings > Desktop & Dock > Mission Control;
  - if the Mac doesn't switch within 2 s, the pane says so;
  - the Mac stays on that Space afterwards;
  - a full-screen window stays in full screen.
- Remove the "Not yet" bullet from Task 9.

**`docs/SECURITY-MODEL.md`**
- The person at the Mac bullet: "or on another Space (the Mac switches
  Space, and stays there)".
- §3's listing row: "or on another Space".
- §3's bringing row: activation, the 2 s wait, the refusal, and that the
  Mac is never switched back. Tests: the Task 11 tests.

- [ ] **Step 1: Edit.**
- [ ] **Step 2: Run the gate.** Expected: PASS.
- [ ] **Step 3: Commit** `docs: document windows on other Spaces`.

### Finish Part 2

- Part 2 is the second pull request: Tasks 10–12.
- The owner's by-hand checks are §7 checks 9–12 on macOS 26. This plan
  doesn't run them: no agent touches real windows.
- Look at check 9's "closed but kept" rows before release. Owner
  question 5 depends on them.

---

## Self-review

**1. Spec coverage**

| Spec item | Where |
|---|---|
| §6 Listing: `ShareableContent.all()` | Task 2 |
| §6 Listing: places | Tasks 2 and 10 |
| §6 Listing: the title rule | Task 2 |
| §6 Listing: order and cap | Task 2 |
| §6 Listing: the wire field and budget | Tasks 1 and 2 |
| §6 Listing: CLI tags | Task 3 |
| §6 Showing: the bring-here step after `listedWindow`, before `placement` | Task 6 |
| §6 Showing: the 2 s poll through `PollSleeper` | Task 5 |
| §6 Showing: putting back | Tasks 5 and 6 |
| §6 Showing: the new end with no follow | Task 8 (code `.internal`) |
| §6 Showing: the full listing as the follow's start list | Task 10 (start lists come from the list) |
| §4 Ask | Task 4; the app's agreement gate in Task 6 (wire in Task 1) |
| §4 Menu note | Task 7 |
| §4 Fail safe, and the other-Space refusal | Tasks 5 and 11 |
| §4 More titles noted | Task 9 |
| Done when: Tests | The tests Tasks 1–11 name |
| Done when: API | Global Constraints, Task 2's adapter |
| Done when: Docs | Tasks 9 and 12 |
| Hand checks 9–12 | Referenced only, as the brief asks |

**2. Spec claims found false in the code**
- `protocolVersion` is already 2, not 1. It stays 2.
- `ShareController.plan(_:)` is now `SharePlanner.plan(_:)`.
- §4 puts the change in `FittedWindows`. That doesn't fit a share that
  stops before its first fit, so this plan uses `BroughtWindows`.

**3. Type consistency.** Checked across tasks:

- `WindowPlace` and `WindowEntry.place`; `CatalogWindow.place` and
  `isOnScreen`.
- `BringHere` (`.agreed`) and `PaneSize.bringHere: BringHere?` (Task 1);
  `PickerOutcome.bringHere(ResolvedWindow)` and `showWindow`'s
  `bringHere:` (Task 4); `SessionReplies.notAgreed` (Task 6).
- `CatalogFilter.isCandidate` and `candidate`; `CatalogPlaces.placed`.
- `PlaceReading` and `MinimisedState`; `WindowBringing` and `BringCall`.
- `BroughtChange`, `Brought`, `BroughtWindows.join`, `leave`,
  `sendable` and `forget`.
- `WindowBringer.bring` and `leave`; `BringDependencies`, which gains
  `focus` in Task 11; `SessionDependencies.places`, `bringing` and
  `bringingHere`.
- `SharePlan.target`; `ActiveShare.appPID` and `bringer`.
- `Share.origin`; `CaptureEnd.leftScreen` and `SessionReplies.leftScreen`,
  `notBroughtHere` and `spaceNotSwitched`.
- `SessionEvent.windowNotSentBack`; `PlaceText.tag`, `ask`, `askKeys`,
  `tagGapCells`, `layout(tag:titled:free:)` and `TagLayout`;
  `PickerLine.tag`; `WindowPicker.asking`; `CLIFailure.windowAway`.
- `ShowFlow.shown(_:bringHere:_:)` (Task 4); `SessionStateTests.bringer()`
  (Tasks 6 and 11).

**4. Review Focus.** Six lines, each with its tests in the tasks that
own them: Tasks 6 and 4, then 4, 5, 5, 2 and 3. The first replaces an
accepted gap with a gate in the app. The spec's own test list (§6 Done when) is
covered by each task's tests, so none of it is repeated there.

**5. Proportion.** Code blocks give tests and signatures only; bodies are
left to the implementer except where order matters (`handle`'s wrapper,
`stop`'s order).
