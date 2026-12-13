# Splits, increment 3: splits by keyboard — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task, with a fresh Opus implementer and a fresh Opus reviewer for each task and a whole-branch review at the end of each pull request. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** In dev builds, prefix keys split, focus and close panes, each
pane showing a live window or a picker, input reaching only the focused
pane's window. Release builds behave as 1.1. This meets issue 15's
Done-when.

**Architecture:** Two pull requests from one plan. **3a** (Tasks 1–9)
is plumbing: nothing at runtime makes a second pane yet, and tests make
splits themselves, as increments 1 and 2 did. The session keeps its
panes by id and acts on one pane at a time. Frames, window errors and
replies go to the pane they belong to. One ticker serves every pane.
Whole-terminal redraws draw every pane, and cleanup hides every window.
The app pins key routing per share. **3b** (Tasks 10–17) adds the keys,
behind a switch that only debug builds can set: focus, the mouse kept in
the focused pane, split and close, Esc and Ctrl-C, ● and dimmed titles,
the same-window question, hint and follow skipping other panes, and the
help and docs.

**Tech Stack:** Swift 6, Swift Testing, SwiftPM; Kitty graphics (`a=T`,
`a=d,d=I`, `a=d,d=A`); ECMA-48 SGR 2.

**Spec:** `docs/superpowers/specs/2026-12-11-splits-design.md`.
- Behaviour: Keys, What a pane shows, Sizes, Look, and Mouse's line on
  picker rows.
- Protocol 2 → The CLI.
- Window fitting with splits.
- Security.
- Increments, item 3.
- Left to the builder.
- Done when.

The main design
(`docs/superpowers/specs/2026-11-30-casement-design.md`) changes with
this increment: Terminal UX, Input, and "Protocol between CLI and app".
README's bindings change too.

## Global Constraints

- **AGENTS.md and `docs/TESTING.md`.**
  - TDD: see each test fail first. A compile error for a missing symbol
    counts.
  - Swift Testing only (`@Test`, `#expect`, `#require`).
  - No warnings, and none silenced.
  - No force unwraps, `try!` or implicitly unwrapped optionals.
  - Original code only.
  - `scripts/test.sh` must pass with ≥ 95% line coverage per module.
- **SwiftLint `strict: true`:** files ≤ 400 lines, type bodies ≤ 250,
  function bodies ≤ 50, complexity ≤ 10. Test files count.
  - Near the limit, measured with `wc -l`:
    - `Tests/SashwireCLITests/DrawnCells.swift` 395 (Task 1 splits it).
    - `Sources/SashwireCLI/PickerText.swift` 389. No task adds to it:
      Task 14 composes the picker's title row outside it.
    - `Sources/SashwireCore/Layout/PaneLayout.swift` 399. Not touched.
    - `ShowFlow.swift` 361 (Task 10 adds about 5 lines).
    - `PickerSwitchTests.swift` 376, `PickerTextTests.swift` 375,
      `OnePaneOutputTests.swift` 354, `WindowPickerTests.swift` 332,
      `WindowFollowTests.swift` 331, `PrefixKeysTests.swift` 309.
  - New tests go in new files, named in each task.
  - `ShowFlow+Switch.swift` (270) and `ShowFlow+Input.swift` (263) stay
    under 320.
- **Security** (spec, verbatim):
  - Input goes only to the focused pane's window.
  - A prefix never acts across panes.
  - Leaving a pane releases its held input.
  - Every string from another app goes through
    `TerminalText.fitted(_:toCells:)`, fitted to the pane.
  - Never log keystrokes or window contents.
- Every window is put back when its pane closes and when the run ends.
- **Wire:** protocol 2 as increment 2 left it, with no new message and
  no new field. A moved share is a `resize`; focus by keys sends
  `raise(windowID:)`.
- **Fakes only.** The plan's tests use fakes only. No test touches real
  windows or Accessibility, and none runs the app.
- **`main` stays releasable.**
  - With `SplitsSwitch.off`, which every release build has, a run is
    1.1's: prefix `|`, `-`, `o`, `x` and the arrows do nothing.
  - `OnePaneOutputTests`' expected bytes never change.
- **1.1's behaviour tests keep their names and assertions,** except the
  tests a task lists by name as changed, each with its reason.
- **"Run `<Suite>`"** means
  `env -i HOME="$HOME" PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin LANG=en_US.UTF-8 TMPDIR="$(getconf DARWIN_USER_TEMP_DIR)" swift test --filter <Suite>`.
  - A pass prints `Test run with … passed`.
  - Never print the environment.
  - Long output goes to a file under `.superpowers/`; read its tail.
- **Tracked files and commit messages** contain no `#` followed by a
  digit (write "issue 15"), no issue or pull URLs of this repository,
  and no local user names, host names or home paths.
  - `scripts/test_public_tree.py` checks this.
  - Before each commit, the staged diff is checked with the command
    in `.superpowers/agent-rules.md`; it must find nothing.
- **Commits:** Conventional Commits, subject ≤ 50 characters,
  imperative, body wrapped at 72, signed, never `--no-verify`. One
  commit per task. Every message ends, after a blank line, with exactly:
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` and
  `Claude-Session: https://claude.ai/code/session_01QdLAKTVyeoSjbkpUKLzShJ`.
- **Base:**
  - 3a continues on `feat/splits-keyboard`, which is stacked on PR 50
    (`feat/splits-shares`). "`<base>`" below is PR 50's head, or `main`
    once PRs 47, 49 and 50 have merged.
  - 3b starts from 3a's head, on a branch the caller names.
- Line numbers may be stale; find code by symbol name.

## Visibility changes (owner approves each)

One existing member changes access. Three new public members follow,
listed so each can be approved too. Nothing else changes access; an
implementer who needs more reports it as a concern and stops.

1. **Task 1** (test target only): `DrawnCells.swift`'s
   `private struct Screen` becomes the internal `struct DrawnScreen`, in
   `Tests/SashwireCLITests/DrawnScreen.swift`. Its members keep their
   access. Without this, the 395-line file can't be split before it
   grows.
2. **Task 10** (new public type): `public enum SplitsSwitch` in
   SashwireCLI. The `sashwire` executable sets it, and that is another
   module.
3. **Task 10** (new public member): `public let splits: SplitsSwitch` on
   `CLIEnvironment`, with an init parameter `splits: SplitsSwitch = .off`
   last. Every existing call compiles unchanged.
4. **Task 9** (new public member, test support): `FakeFocus` gains
   `public var checkedTargets: [FocusTarget]`. Its `private` `checked`
   stays private.

## Decisions (made in this plan; open to change)

- **Two pull requests, one file.**
  - 3a (Tasks 1–9) can merge with nothing visible: one pane, 1.1's
    bytes.
  - 3b (Tasks 10–17) adds every key behind the switch.
  - Reviewers get the routing and drawing first, then the keys. One
    file, as both share these constraints and the Review Focus.
- **The release-off switch: `SplitsSwitch`, set from
  `SASHWIRE_DEV_SPLITS=1`, read only under `#if DEBUG` in
  `Sources/sashwire/main.swift`.**
  - Every release path builds with `-c release`, so the line that reads
    the variable isn't compiled: `release.py`, CI's universal release
    build, and `build_app.py --configuration release`.
  - A debug build stays 1.1 unless the variable is `1`. Over SSH:
    `ssh -t <mac> 'SASHWIRE_DEV_SPLITS=1 sashwire'`.
  - The rest of the code sees only the value in `CLIEnvironment`, so
    tests set it explicitly.
  - It is one value in one file: no flag in usage text, nothing to
    parse in shared code.
  - Finish 3b checks the release binary doesn't contain the variable's
    name.
  - The last of increments 3–6 removes the switch.
- **Where the gate is.** `PrefixKeys(keyboard:splits:)`, defaulting to
  `.off`.
  - With `.off`, `|`, `-`, `o`, `x` and unmodified arrows are swallowed
    as in 1.1, so 1.1's prefix tests don't change.
  - With `.on`, they decide `.pane(PaneCommand)`. `m` stays reserved
    for the text menu.
  - The help lists the pane keys only with `.on`.
- **The acting pane.** `PaneSet.current` is the pane the flow acts on.
  - `state.shown`, `picker` and `launcher` forward to it, so 1.1's flow
    functions act on whichever pane they are given.
  - Every event, and every pass of input delivery, starts on
    `layout.focused`. Routing switches to the pane an event belongs to.
- **Panes and their ids.**
  - Pane ids are never reused in a run.
  - A new pane takes the lowest free `ImageBand`.
  - There is no pane limit yet; increment 5 adds the 5-pane question at
    `PaneSet.add`.
- **Where the prefix state lives** (left to the builder).
  - Each pane's forwarder keeps its own prefix.
  - Pickers share `state.keys`.
  - Every focus change releases the left pane's forwarder, which
    disarms it, and disarms `state.keys`. So an armed prefix can't
    survive into another pane.
- **Requests remember the pane that asked.**
  - One list request serves every pane. Its reply lists every picker,
    counts every hint and feeds every follow, and is kept as
    `state.latestList` for new pickers.
  - An apps reply fills every launch list that isn't starting an app.
  - A launch's reply or refusal goes to the pane that sent it.
  - A launch from one pane goes out while another pane's waits; the
    app's own refusal ("Sashwire.app is already starting an app.") then
    shows in that pane. This is the spec's "today's message".
  - A list refusal reaches every pane, each acting as 1.1 does. See
    owner question 3.
- **One ticker** (spec: "one ticker at the fastest interval any pane
  needs").
  - `TickSchedule` keeps each pane's interval and the time it has run
    up. The ticker runs at the fastest interval. A pane is due when its
    time reaches its interval; that much time is then taken off.
  - Setting a pane's interval resets its time and restarts the ticker,
    as each `startTicker` did in 1.1.
  - The intervals are unchanged: picker 2 s, hint 3 s, follow 250 ms.
- **Whole-terminal redraws** (left to the builder: whole terminal or
  only the panes that changed).
  - These redraw the whole terminal: a split, a close, a terminal
    resize, and the help closing.
  - With one pane, the redraw is 1.1's `drawContent`, byte for byte.
- **Delete by id (`ImageDeletes`).** This depends on the owner's pending
  check; see "Delete by id: the dependency".
  - `.byID`: a pane deletes only its own ids.
  - `.wholeTerminal`: where a pane beside another would delete its own
    ids, the CLI deletes every image (`a=d,d=A`) and draws every other
    pane's last frame again.
    - Text is left alone, as `a=d` deletes images only.
    - This is this plan's reading of the spec's "delete all, then every
      pane".
- **The same-window question.**
  - The notice is the window's app name, fitted, then the CLI's words:
    "TextEdit is shown in another pane. Show it here? [y/n]".
  - While it is open, only `y`, `n` and Esc act.
  - On `y`, the other pane opens its picker with no notice and nothing
    to go back to, so Esc there closes that pane.
  - The picker doesn't mark windows other panes show (left to the
    builder).
- **A split with no room.** The title row says "No room to split".
  - In a picker, it is a notice until the next key.
  - Over a window, it lasts as the follow notice does: until the hint
    tick at least `WindowFollow.noticeTime` after it.
- **Look.**
  - ● is the suffix " ●", reserved before the text is cut.
  - Unfocused titles are wrapped in SGR 2 … SGR 0, with no ●.
  - The text is fitted to the columns less ●'s 2 cells in both cases,
    so a title doesn't shift when focus moves.
  - One pane draws no mark.
- **Help lines** (wording left to the builder), shown with `.on` after
  `w`:
  - `  |        split right`
  - `  -        split below`
  - `  arrows   move to the pane there`
  - `  o        next pane`
  - `  x        close the pane`
- **Picker clicks count rows from the pane's top, in 3** (increment 2's
  triage put this in 4). Dropping the mouse outside the focused pane
  needs the same mapping, and a lower pane would otherwise pick the
  wrong window. See owner question 7.
- **Left to the builder, touched here:**
  - `show`, `hide` and `raise` stay on the app's request loop. Nothing
    is measured yet; the hand check measures.
  - Each pane's tick intervals are 1.1's; the timing log stays per
    run.
  - Line characters are increment 5's.
  - Cleanup sends every hide on one task in pane reading order, with
    one `hideTimeout` for all.

## Owner questions (most important first; each with this plan's default)

1. **Delete by id.**
   - Set `ImageDeletes.chosen` from the hand check: `.byID` only if all
     four terminals pass, otherwise `.wholeTerminal` everywhere.
   - Leave telling terminals apart (for example by XTVERSION, which
     would change the probe's bytes) to increment 5.
   - The fallback redraws images only: it deletes every image and draws
     every other pane's last frame again, leaving text alone.
   - Recommended: yes to all three.
2. **The dev switch is `SASHWIRE_DEV_SPLITS=1`, read only in debug
   builds.** Recommended: yes. A release build can't compile the read,
   and Finish 3b checks the binary.
3. **A refused list reaches every pane.** Each pane acts as 1.1's one
   pane does, so one refusal can send every shown window to its picker.
   Recommended: yes; a list refusal means the app can't list for
   anyone.
4. **README rows:** the pane keys get their final text but stay marked
   *coming* while release builds have splits off. Recommended: yes.
5. **After `y`,** the other pane's picker opens without a notice, and
   Esc there closes that pane. Recommended: yes. Going back would only
   ask the question again.
6. **While the same-window question is open, only `y`, `n` and Esc
   act;** Ctrl-C and prefix `q` do nothing, as the spec's "other keys do
   nothing" reads. Recommended: yes, Esc is always the way out.
7. **Picker clicks count rows from the pane's top in increment 3**, not
   4. Recommended: yes, as dropping the mouse outside the pane needs the
   same mapping.
8. **Ambiguous-width spill:** leave counting ambiguous characters wide
   in split panes to increment 5. Recommended: yes; see Triage.
9. **`hide`, `raise` and `show` stay on the app's loop, and put-backs
   stay serial,** until the hand check measures them. Recommended: yes;
   if a key waits over about 300 ms or a window isn't put back at quit,
   plan the move in increment 5.

## Delete by id: the dependency

The owner's hand check has not run yet. It covers Ghostty, Kitty,
WezTerm and iTerm2 3.7.9+, and its results go to
`docs/research/2026-12-11-delete-by-id.md`.

- **Until Task 7,** panes beside another delete by id (increment 1's
  `ImageClearing.ids`). Nothing reaches it at runtime in 3a, as nothing
  splits.
- **Task 7 sets `ImageDeletes.chosen`** from the doc:
  - `.byID` if all four terminals honour `a=d,d=I`.
  - Otherwise `.wholeTerminal` for every terminal, until the CLI can
    tell terminals apart. See owner question 1.
  - If the doc doesn't exist when Task 7 starts, use `.wholeTerminal`
    and say so in the report. The owner flips one constant after the
    check.
- **A terminal that fails the check, under `.byID`:**
  - If it ignores `d=I`, a pane's old tiles stay under its picker or
    under its new placement.
  - If it treats `d=I` as `d=A`, the other panes' pictures vanish until
    their windows change.
- **Under `.wholeTerminal`,** every such delete becomes a delete of
  every image, then every other pane's last frame drawn again: correct
  on every terminal, at the cost of bytes and a brief flash.
- One pane always deletes every image, as 1.1 does, so the check never
  affects a one-pane run.

## Review Focus

1. **Keys after a pane key in the same read.**
   - Example: a burst `Ctrl-] o abc` while pane 1 shows window 42 and
     pane 2 shows window 7.
   - `abc` must reach window 7, never 42 (Task 10).
   - The same holds after `|` and `x` (Task 12).
2. **Answers for a pane that moved on change nothing, or reach the pane
   that shows the window now.**
   - A frame for a window no pane frames is dropped (Task 3).
   - A launch reply for a pane that closed is dropped (Task 12).
   - A frame or error for a window moved by `y` goes to its new pane
     (Task 15).
3. **Held input at a focus change or a close.**
   - Example: Kitty Shift held, or a mouse button held over pane 1's
     picture, when `Ctrl-] o` or `Ctrl-] x` runs.
   - The ups reach pane 1's window before any `raise` or `hide` (Tasks
     10, 12).
4. **Hostile strings in a narrow pane.** A 10-column pane whose window
   title or app name holds ESC, BEL, CSI, wide characters and joiners.
   The title row with ●, and the question, stay inside the pane and
   inert (Tasks 14, 15).
5. **A terminal resized below the split minimum while split.**
   - No zero or unusable `resize` is sent, nothing is drawn outside a
     pane, and nothing traps.
   - Growing the terminal again refits every shown window (Task 6).

## File map

| File | Responsibility | Task |
|---|---|---|
| `Tests/SashwireCLITests/DrawnScreen.swift` (new), `DrawnCells.swift` | The screen model, split out; then live image ids | 1, 3 |
| `Sources/SashwireCLI/PaneSet.swift` (new) | Panes by id, the acting pane, bands, ids never reused | 2 |
| `Sources/SashwireCLI/ShowState.swift`, `ShowPane.swift` | `panes`, `splits`, `latestList`, `schedule`, `deletes`; `placedTiles`, `question`, `titleMark` | 2–7, 10, 14, 15 |
| `Sources/SashwireCLI/ShowFlow+Loop.swift` | Frames by window; `redrawPanes`, `drawPane`; the delete policy in `draw` | 2, 3, 6, 7 |
| `Sources/SashwireCLI/ShowFlow+Images.swift` (new) | `clearPaneImages`: by id, or every image | 3, 7 |
| `Sources/SashwireCLI/ImageDeletes.swift` (new) | The run-wide delete policy | 7 |
| `Sources/SashwireCLI/ShowFlow+Replies.swift`, `PickerRequests.swift` | Replies and errors by pane | 3, 4 |
| `Sources/SashwireCLI/TickSchedule.swift` (new), `ShowFlow+Picker.swift`, `ShowFlow+Follow.swift` | One ticker for every pane | 5 |
| `Sources/SashwireCLI/ShowFlow+Help.swift` | Help open and close over every pane; Ctrl-C closes the pane | 6, 13 |
| `Sources/SashwireCLI/ShowFlow+Cleanup.swift` | Hide every window | 8 |
| `Tests/SashwireTestSupport/FakeFocus.swift` | `checkedTargets` | 9 |
| `Sources/SashwireCLI/SplitsSwitch.swift` (new), `Seams.swift`, `ShowFlow.swift`, `Sources/sashwire/main.swift` | The dev switch | 10 |
| `Sources/SashwireCLI/PrefixKeys.swift`, `InputForwarder*.swift`, `PickerKeys.swift` | `.pane(PaneCommand)` | 10, 12, 13 |
| `Sources/SashwireCLI/ShowFlow+Panes.swift` (new), `ShowFlow+Input.swift` | Focus, split, close; held input released | 10, 12, 13 |
| `Sources/SashwireCLI/PaneMouse.swift` (new) | Mouse reports inside a pane | 11 |
| `Sources/SashwireCLI/PaneText.swift` (new), `PaneTitle.swift` (new), `ShownWindow.swift` | Pane words; ● and dim; the brief note | 12, 14, 15 |
| `Sources/SashwireCLI/WindowPicker.swift`, `LaunchPicker.swift` | `.leave` | 13 |
| `Sources/SashwireCLI/ShowFlow+SameWindow.swift` (new), `ShowFlow+Switch.swift` | The question and the move | 15 |
| `Sources/SashwireCLI/WindowFollow.swift`, `ShowFlow+Replies.swift` | Skipping other panes' windows | 16 |
| `Sources/SashwireCLI/HelpText.swift`, `README.md`, main design | The keys documented | 10, 15, 17 |
| `Tests/SashwireCLITests/PaneRig.swift` (new) | Two-pane states for tests | 3 |

---

### Task 1: Split `DrawnCells.swift` before it grows (no behaviour change)

**Files:**
- Create: `Tests/SashwireCLITests/DrawnScreen.swift`
- Modify: `Tests/SashwireCLITests/DrawnCells.swift`

**Interfaces:**
- Consumes: nothing.
- Produces: `struct DrawnScreen` (was `private struct Screen`), with the
  same members and access. `DrawnCells` is unchanged.
- Visibility changes: item 1 (test target only).

- [ ] **Step 1: Move `Screen` to `DrawnScreen.swift` as `DrawnScreen`**

Move it with its doc comment and every member, and change nothing
else. `DrawnCells.init` uses `DrawnScreen`.

- [ ] **Step 2: Run the suites that use it**

Run `scripts/test.sh`. Expected: PASS, with the same test count as
before the move.

- [ ] **Step 3: Measure**

Run `wc -l Tests/SashwireCLITests/DrawnCells.swift Tests/SashwireCLITests/DrawnScreen.swift`.
Expected: each under 340.

- [ ] **Step 4: Commit**

```bash
git add Tests/SashwireCLITests/DrawnCells.swift Tests/SashwireCLITests/DrawnScreen.swift
git commit -m "refactor: move DrawnCells' screen to its own file"
```

---

### Task 2: The session keeps its panes by id

**Files:**
- Create: `Sources/SashwireCLI/PaneSet.swift`,
  `Tests/SashwireCLITests/PaneSetTests.swift`
- Modify: `Sources/SashwireCLI/ShowState.swift` (`focusedPane` becomes
  `panes`), `Sources/SashwireCLI/ShowPane.swift` (the forwarding
  extension), `Sources/SashwireCLI/ShowFlow+Loop.swift` (`handle`
  starts on the focused pane), `ShowFlow+Input.swift` (`deliver` does
  too), every `state.focusedPane` in `Sources`
- Test: `Tests/SashwireCLITests/ShowPaneTests.swift` (mechanical)

**Interfaces:**
- Consumes: `PaneLayout`, `ImageBand(index:)`, `ShowPane`.
- Produces:
  - `struct PaneSet`:
    - `init()`: one pane, `ShowPane.firstID`, `.lowest` band.
    - `var current: ShowPane`
    - `var ids: [PaneID]`: every pane, current included, by raw value.
    - `var nextID: PaneID`: the next id never used in this run, first
      `PaneID(2)`.
    - `func pane(_ id: PaneID) -> ShowPane?`
    - `mutating func act(on id: PaneID) -> Bool`: false, changing
      nothing, for an unknown id.
    - `mutating func add(_ id: PaneID) -> Bool`: a pane with the lowest
      band no pane holds. False for an id already used in this run, or
      when no band is free. On success, `nextID` moves past `id`.
    - `mutating func remove(_ id: PaneID) -> Bool`: false for `current`
      or an unknown id.
    - `func showing(_ windowID: UInt32) -> PaneID?`: the pane whose
      `shown` is that window, waiting for a follow included.
    - `func framing(_ windowID: UInt32) -> PaneID?`: the same, but not
      while waiting.
    - `var framedWindows: Set<UInt32>`: every pane's shown window that
      doesn't wait for a follow.
  - `ShowState.panes: PaneSet`, replacing `focusedPane`. `shown`,
    `picker`, `launcher`, `paneFrame(in:)`, `canvas(in:)` and
    `paneSize(windowID:in:)` read `panes.current`.
- Visibility changes: none.

- [ ] **Step 1: Write the failing tests**

`PaneSetTests.swift`, `@Suite("Pane set")`:

```swift
@Test("a run starts with pane 1, current, in the lowest band")
// PaneSet().ids == [ShowPane.firstID]; .current.id == firstID; .current.images == .lowest; .nextID == PaneID(2)

@Test("a new pane takes the lowest free band and its id is never used again")
// add(PaneID(2)) → true, pane(2)?.images == ImageBand(index: 1)
// add(PaneID(2)) → false; remove(2) → true; add(PaneID(2)) → false
// add(PaneID(3)) → true, pane(3)?.images == ImageBand(index: 1); nextID == PaneID(4)

@Test("acting on a pane swaps it in; an unknown id changes nothing")
// add(2); act(on: 2) → true, current.id == 2, ids == [1, 2]
// act(on: PaneID(9)) → false, current.id == 2

@Test("the current pane can't be removed")
// remove(current.id) == false; ids unchanged

@Test("framing skips a window that closed and waits for the app's new one")
// pane 1 shows 42; pane 2 shows 7 with follow = .waiting(ticks: 0)
// showing(7) == 2; framing(7) == nil; framedWindows == [42]
```

In `ShowPaneTests.swift`, add:

```swift
@Test("every event starts on the focused pane")
// split right; panes.add(2); act(on: 2); post .input("x") in a picker
// session and loop until idle (HelpTests.loopUntilIdle) →
// panes.current.id == 1 and pane 1's picker query is "x"
```

- [ ] **Step 2: Run them to see them fail**

Run `PaneSetTests`. Expected: compile errors (`PaneSet` doesn't exist).

- [ ] **Step 3: Implement `PaneSet` and wire it in**

- Keep the current pane outside a `[PaneID: ShowPane]` dictionary of
  the others, so reading it never needs an optional.
- `handle(_:_:)` in `ShowFlow+Loop.swift`, and each pass of `deliver`'s
  loop, call `_ = state.panes.act(on: state.layout.focused)` first.
- In `ShowPaneTests`, these change mechanically, with the same
  assertions: `state.focusedPane` reads become `state.panes.current`;
  `state.focusedPane = ShowPane(id: PaneID(2), …)` becomes
  `panes.add(PaneID(2))` then `panes.act(on: PaneID(2))`. In
  `canvasMissing`, that is pane 9. The tests are `onePane`, `forwards`,
  `paneSize`, `canvasFocused`, `canvasMissing`, `lowestBand` and
  `clearsAll`.

- [ ] **Step 4: Run them to see them pass**

Run `PaneSetTests`, then `ShowPaneTests`, then `scripts/test.sh`.
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources Tests
git commit -m "refactor: keep the session's panes by id"
```

---

### Task 3: Frames and window errors go to the pane showing the window

Also: every pane's window keeps its frames, each pane tracks the images
it placed apart from `sent`, and an empty clear writes nothing.

**Files:**
- Create: `Sources/SashwireCLI/ShowFlow+Images.swift`,
  `Tests/SashwireCLITests/PaneRig.swift`,
  `Tests/SashwireCLITests/PaneRoutingTests.swift`
- Modify:
  - `ShowFlow+Loop.swift` (`.frame` routed; `draw` sets `placedTiles`)
  - `ShowFlow+Replies.swift` (`routeError`'s `.window` case)
  - `ShowFlow+Switch.swift` (`showWindow`, `leaveWindow`)
  - `ShowFlow+Follow.swift` (`waitForNewWindow`)
  - `ShowPane.swift` (`placedTiles`; `clearing(on:)` reads it)
  - `Tests/SashwireCLITests/DrawnCells.swift`, `DrawnScreen.swift`
    (live ids)
- Test: `ShowPaneTests.clearsOwnIDs` (changed: it sets
  `pane.placedTiles = 20` in place of `shown.sent`, because the ids on
  screen are now tracked apart; same expected range)

**Interfaces:**
- Consumes: `PaneSet` (Task 2).
- Produces:
  - `ShowPane.placedTiles: Int` (starts at 0): how many of its band's
    tiles are on screen. A whole draw sets it; a clear zeroes it.
  - `ShowFlow.admitFrames(_ state: ShowState, plus windowID: UInt32? = nil) async`:
    `inbox.showFrames(of: panes.framedWindows ∪ {windowID})`. Every
    `showFrames` call in `Sources` becomes this.
  - `ShowFlow.clearPaneImages(_ state: inout ShowState) async throws(ShowEnd)`:
    writes the current pane's `clearing(on:)` command, unless it is
    empty, and zeroes `placedTiles`. `leaveWindow` uses it.
  - Test support:
    - `DrawnCells.liveIDs: Set<UInt32>`: ids placed and not deleted
      since. A `d=I` removes one id; a `d=A` removes all.
    - `enum PaneRig`, `@testable` helpers:
      - `static let notes: ResolvedWindow`: window 7, "Groceries", in
        `AppFixtures.notes`.
      - `static func split(_ start: ShowState) -> ShowState`: `start`'s
        layout split right in `PickerRig.fullTerminal`, pane 2 added,
        focus back on pane 1.
      - `static func showing(_ window: ResolvedWindow, in pane: PaneID, _ state: ShowState, frame: Frame?) async -> ShowState`:
        the pane shows `window`, as `HelpTests.showing` does for 42,
        with `frame` drawn at that pane's placement and `placedTiles`
        set.
- Visibility changes: none.

- [ ] **Step 1: Write the failing tests**

`PaneRoutingTests.swift`, `@Suite("Pane routing", .timeLimit(.minutes(1)))`.
Two panes from `PaneRig`: pane 1 (left, focused) shows 42, and pane 2
(right) shows 7, each with frame 1 drawn.

```swift
@Test("a frame goes to the pane showing its window, wherever focus is")
// post .frame(frame 2 of window 7) → DrawnCells(new output).lie(in: right pane's cells);
// pane 2's lastFrame is it; pane 1's lastFrame unchanged

@Test("a frame for a window no pane frames is dropped")
// post .frame(window 99) → nothing written

@Test("every pane's window keeps its frames")
// post frames of 42 and 7 → both drawn, each in its pane

// Review Focus 2 (first case).
@Test("a frame for a window that closed and waits for its follow is dropped")
// pane 2's window waits (waitForNewWindow while acting on pane 2) →
// post .frame(window 7) → nothing written

@Test("one window's error changes only its pane, and keeps the other's images")
// .error(.internal "x", key: .window(7)) → pane 2 opens its picker
// with notice "x"; pane 1 still shows 42;
// drawn.lie(in: right pane's cells);
// pane 1's band ids ⊆ drawn.liveIDs (taken over the whole output);
// drawn.deletedIDs == pane 2's band ids for frame 1's tiles;
// !drawn.deletesEveryImage

@Test("Stop all sharing takes every pane to its picker with the message")
// keyed .internal "Sharing was stopped at the Mac." for 42 and for 7 →
// both panes in their pickers, each with that notice

@Test("remote viewing turned off still ends the run")
// .error(.notAllowed, key: .window(7)) → throws .failed(.server(reply))

@Test("a pane beside another that drew nothing writes nothing when it leaves")
// pane 2 shows 7 with no frame; act on 2; pickAnother → no empty Data in terminal.written

@Test("a pane's clear reads the tiles it placed, not its last frame")
// pane 2 placed 20 tiles; its shown.sent = nil → clearing == .ids(65_568..<65_588)
```

In `DrawnCellsTests.swift`, add:

```swift
@Test("live ids: placed and not yet deleted")
// output placing i=32, i=33 then a=d,d=I,i=32 → liveIDs == [33]; then a=d,d=A → []
```

- [ ] **Step 2: Run them to see them fail**

Run `PaneRoutingTests`. Expected: compile errors (`PaneRig`,
`placedTiles`, `liveIDs`), then failures.

- [ ] **Step 3: Implement**

- **`.frame(frame)`:** `guard let id = state.panes.framing(frame.windowID), state.panes.act(on: id)`
  else drop. Then 1.1's steps, acting on that pane.
- **`.window(w)` errors:** acting on `panes.showing(w)`, otherwise
  dropped as 1.1 drops an error about a window not shown.
- **`draw`:** after a whole draw, sets
  `placedTiles = SentFrame.tileCount`; tile updates leave it as is.
- **`clearing(on:)`:** uses `placedTiles`; a canvas that fills the
  terminal still gives `.all`.

- [ ] **Step 4: Run them to see them pass**

Run `PaneRoutingTests`, `ShowPaneTests`, `PaneBoundsFlowTests`, then
`scripts/test.sh`. Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources Tests
git commit -m "feat: route frames and window errors by window"
```

---

### Task 4: Replies go to the panes that asked

**Files:**
- Create: `Tests/SashwireCLITests/PaneRepliesTests.swift`
- Modify:
  - `Sources/SashwireCLI/PickerRequests.swift`
  - `ShowFlow+Replies.swift` (`handleServerMessage`, `routeError`,
    `requestRefused`)
  - `ShowFlow+Launch.swift` (`ask`)
  - `ShowState.swift` (`latestList`)

**Interfaces:**
- Consumes: `PaneSet`, `PaneRig` (Tasks 2, 3).
- Produces:
  - `PickerRequests`:
    - `mutating func sent(_ id: RequestID, as kind: Kind, by pane: PaneID = ShowPane.firstID)`
    - `struct Answer: Equatable { let kind: Kind; let pane: PaneID }`
    - `mutating func answer(_ id: RequestID) -> Answer?`. `answered(_:)`
      stays, as `answer(id)?.kind`.
    - `func admits(_ kind: Kind, by pane: PaneID) -> Bool`: a list or
      apps request is admitted when none waits, from any pane; a launch,
      when that pane has none of that target waiting.
  - `ShowState.latestList: [AppEntry]?`: the latest list reply's apps.
  - `ask(_:_:)` sends as `panes.current.id`.
- Visibility changes: none.

- [ ] **Step 1: Write the failing tests**

`PaneRepliesTests.swift`, `@Suite("Pane replies")`:

```swift
@Test("one list reply lists every picker and counts every shown pane's hint")
// pane 1 shows 42 (Safari, 2 windows at start), pane 2 picker; listReply(id) with Safari
// at 3 windows → pane 2's picker lists them, drawn in its cells only; pane 1's title row
// gains "+1 window, prefix w"; state.latestList == apps

@Test("an apps reply fills every launch list not starting an app")

@Test("a launch's reply shows its window in the pane that sent it")
// panes 1 and 2 both in launch lists starting Safari: pane 2 sent id 1, pane 1 sent id 2
// launchReply(1, safari) → pane 2 shows Safari's first window; pane 1 still starting

@Test("a launch from one pane goes out while another pane's waits")
// sent contains .launch(1, target) and .launch(2, target)

@Test("a launch refused while another pane's waits shows the app's message in its pane")
// error .internal "Sashwire.app is already starting an app." keyed .request(2) →
// pane 1's launch list header shows it; pane 2 unchanged

@Test("a list refusal reaches every pane")
// pane 1 shows 42 (first frame drawn), pane 2 picker; .permissionMissing refusal of the list
// → pane 2's rows show the refusal; pane 1 goes to its picker with the notice (1.1's listRefused)
```

Add unit tests in `PickerRequestsTests.swift`:
`answer(_:)` returns kind and pane once, then nil; and `admits` by pane
for launches.

- [ ] **Step 2: Run them to see them fail**

Run `PaneRepliesTests`. Expected: compile errors, then failures.

- [ ] **Step 3: Implement the routing**

- **List reply:** set `latestList`, then for each pane in
  `layout.panes` order, act on it and run `windowsListed`.
- **Apps reply or refusal:** each pane whose `launcher` isn't starting.
- **Launch reply or refusal:** act on the answer's pane, if it still
  exists, else drop.
- **List refusal:** each pane, through 1.1's `requestRefused`.
- **Launch-list ticker:** the check in `launchRefused` that starts its
  ticker reads the acting pane's need once Task 5 lands. Until then,
  leave it as is.

- [ ] **Step 4: Run them to see them pass**

Run `PaneRepliesTests`, `PickerRequestsTests`, then `scripts/test.sh`.
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources Tests
git commit -m "feat: route replies to the panes that asked"
```

---

### Task 5: One ticker for every pane

**Files:**
- Create: `Sources/SashwireCLI/TickSchedule.swift`,
  `Tests/SashwireCLITests/TickScheduleTests.swift`,
  `Tests/SashwireCLITests/PaneTicksTests.swift`
- Modify:
  - `ShowFlow+Picker.swift` (`startTicker`, `stopTicker`)
  - `ShowFlow+Follow.swift` (`tick`)
  - `ShowFlow+Launch.swift` (`launchRefused`'s ticker check)
  - `ShowState.swift` (`schedule`)

**Interfaces:**
- Consumes: `PaneSet` (Task 2).
- Produces:
  - `struct TickSchedule`:
    - `var interval: Duration?`: the fastest need; nil for none.
    - `mutating func need(_ interval: Duration, for pane: PaneID)`:
      sets the need and resets that pane's time to zero.
    - `mutating func drop(_ pane: PaneID)`
    - `func need(of pane: PaneID) -> Duration?`
    - `mutating func tick() -> [PaneID]`: adds `interval` to every
      need's time. It returns the panes whose time reached their
      interval, by raw id, each with that interval taken off.
  - `ShowState.schedule: TickSchedule`.
  - `startTicker(every:_:)`: sets the current pane's need, then
    restarts the one ticker at `schedule.interval`.
  - `stopTicker(_:)`: drops the current pane's need, then restarts the
    ticker, or stops it when none is left.
  - Both move `tickToken` on, as in 1.1, so `state.tickToken` and
    `.tick(token)` keep their meaning for 1.1's tests.
- Visibility changes: none.

- [ ] **Step 1: Write the failing tests**

`TickScheduleTests.swift`, `@Suite("Tick schedule")`:

```swift
@Test("one need: the ticker runs at it and the pane is due every tick")
// need(2 s, 1) → interval == 2 s; tick() == [1] three times

@Test("panes at 2 s and 3 s: the ticker runs at 2 s, the 3 s pane due at 4, 6, 10 and 12 s")
// six ticks → [1,2], [1,2], [1], [1,2], [1,2], [1]

@Test("a follow at 250 ms with a hint at 3 s: the hint is due every 12th tick")

@Test("setting a need resets that pane's time; dropping the last stops the ticker")
// drop → interval == nil, tick() == []
```

`PaneTicksTests.swift`, `@Suite("Pane ticks", .timeLimit(.minutes(1)))`:

```swift
@Test("a picker and a shown window tick at their own paces from one ticker")
// pane 1 shows 42 (hint 3 s), pane 2 picker (2 s): schedule.interval == 2 s; a tick
// (state.tickToken) asks the list once; while it waits, the next due tick asks nothing

@Test("a pane's tick still runs when the pane before it restarted the ticker")
// pane 1's follow wait ends on this tick (pickAfterClose → startTicker); pane 2's
// hint is due too → pane 2's tick runs (its notice ages)

@Test("a closed window's follow counts its own ticks")
// pane 1 waits (250 ms), pane 2 picker: 8 ticks end pane 1's wait; the picker asked on the 8th only
```

- [ ] **Step 2: Run them to see them fail**

Run `TickScheduleTests`. Expected: compile error (`TickSchedule`).

- [ ] **Step 3: Implement**

- `tick(_ token:_:)` checks the token once, then for each due pane:
  act on it and run 1.1's per-pane body (follow tick, notice age, then
  `handleTick`'s ask). A due pane runs even if an earlier one moved the
  token, so split the per-pane work out of `tick` and don't re-check
  the token there.
- `launchRefused` starts its ticker when `schedule.need(of:)` of the
  current pane is nil, in place of `state.ticker == nil`.

- [ ] **Step 4: Run them to see them pass**

Run `TickScheduleTests`, `PaneTicksTests`, then `scripts/test.sh`.
Expected: PASS, with 1.1's ticker tests unchanged.

- [ ] **Step 5: Commit**

```bash
git add Sources Tests
git commit -m "feat: tick every pane from one ticker"
```

---

### Task 6: Whole-terminal redraws draw every pane

**Files:**
- Create: `Tests/SashwireCLITests/PaneRedrawTests.swift`
- Modify:
  - `ShowFlow+Loop.swift` (`redrawPanes`, `drawPane`; `resize`)
  - `ShowFlow+Help.swift` (`openHelp`; closing calls `redrawPanes`)

**Interfaces:**
- Consumes: `PaneSet`, `placedTiles`, `PaneRig` (Tasks 2, 3).
- Produces:
  - `ShowFlow.redrawPanes(_ state: inout ShowState) async throws(ShowEnd)`:
    - With one pane, it is `drawContent`.
    - Otherwise it writes `FrameDrawing.deleteImages + TerminalControl.clearScreen`
      once. Then for each pane in `layout.panes` order, it acts on it,
      zeroes `placedTiles`, sets `sent` and `pointer` to nil, and calls
      `drawPane`. It ends acting on the focused pane.
  - `ShowFlow.drawPane(_ state: inout ShowState) async throws(ShowEnd)`:
    draws the current pane in place, its cells taken as blank.
    - A picker or launch list: its page.
    - A window: its title row, a `resize` when its `PaneSize` changed
      and is non-nil, then its last frame whole.
- Visibility changes: none.

- [ ] **Step 1: Write the failing tests**

`PaneRedrawTests.swift`, `@Suite("Pane redraws", .timeLimit(.minutes(1)))`,
with two panes showing 42 and 7:

```swift
@Test("a terminal resize redraws every pane and refits every shown window")
// FakeTerminal resized to 100 × 24 → one deleteImages + clearScreen; each pane's title row
// and frame drawn in its new cells; sent contains .resize for 42 and for 7, with the new halves

@Test("opening the help deletes every image once and forgets every pane's frame")
// openHelp → one FrameDrawing.deleteImages; both panes' sent == nil and placedTiles == 0

@Test("closing the help redraws every pane")

@Test("with one pane, a resize writes what 1.1 writes")
// compare with ShowFlowLoopTests' resize expectation (same bytes)

// Review Focus 5.
@Test("resized below the split minimum, no pane sends a resize, and growing refits")
// 15 × 6 → no .resize sent; nothing drawn outside the panes; back to 80 × 24 →
// .resize for 42 and 7

@Test("leaving a window in one pane never clears the screen")
// act on pane 2; pickAnother → output contains no TerminalControl.clearScreen
```

- [ ] **Step 2: Run them to see them fail**

Run `PaneRedrawTests`. Expected: failures (only the focused pane
redrawn).

- [ ] **Step 3: Implement**

- `resize`: with the help open it calls `drawHelp`, else `redrawPanes`.
- `readHelp`'s close calls `redrawPanes` in place of `drawContent`.
- `openHelp` writes `deleteImages` once if any pane has `placedTiles`
  or `sent`, then resets them in every pane.
- `drawContent` stays for the one-pane case and `drawPicker`'s callers.

- [ ] **Step 4: Run them to see them pass**

Run `PaneRedrawTests`, `HelpTests`, `OnePaneOutputTests`, then
`scripts/test.sh`. Expected: PASS;
`git diff <base> -- Tests/SashwireCLITests/OnePaneOutputTests.swift`
is empty.

- [ ] **Step 5: Commit**

```bash
git add Sources Tests
git commit -m "feat: redraw every pane on whole redraws"
```

---

### Task 7: Where delete by id fails, redraw every pane's images

Read `docs/research/2026-12-11-delete-by-id.md` first, as "Delete by
id: the dependency" says.

**Files:**
- Create: `Sources/SashwireCLI/ImageDeletes.swift`,
  `Tests/SashwireCLITests/ImageDeletesTests.swift`
- Modify:
  - `ShowFlow+Images.swift` (`clearPaneImages`)
  - `ShowFlow+Loop.swift` (`draw`'s whole draw beside another pane)
  - `ShowState.swift` (`deletes`)

**Interfaces:**
- Consumes: `clearPaneImages`, `placedTiles`, `drawPane` (Tasks 3, 6).
- Produces:
  - `enum ImageDeletes: Equatable, Sendable { case byID, wholeTerminal; static let chosen: ImageDeletes }`
  - `ShowState.deletes = ImageDeletes.chosen`.
  - `ShowFlow.clearAllImages(_ state: inout ShowState) async throws(ShowEnd)`:
    writes `FrameDrawing.deleteImages`, zeroes every pane's
    `placedTiles`, then draws every other pane's last frame whole
    again. It ends acting on the pane it started on.
- Visibility changes: none.

- [ ] **Step 1: Write the failing tests**

`ImageDeletesTests.swift`, `@Suite("Image deletes", .timeLimit(.minutes(1)))`,
with two panes showing 42 and 7, both with frames:

```swift
@Test("by id: leaving pane 2's window deletes only its ids")
// deletes = .byID; act on 2; pickAnother → !deletesEveryImage; pane 1's ids ⊆ liveIDs

@Test("whole terminal: leaving pane 2's window deletes every image and draws pane 1's frame again")
// deletes = .wholeTerminal → deletesEveryImage; no a=d,d=I written; pane 1's ids ⊆ liveIDs at
// the end; no clearScreen; pane 1's title row not rewritten

@Test("whole terminal: a refit's new placement in pane 2 redraws pane 1's images too")
// pane 2 receives a frame of another size → deleteImages, pane 1's frame whole, pane 2's frame whole

@Test("with one pane, both policies write what 1.1 writes")
```

- [ ] **Step 2: Run them to see them fail**

Run `ImageDeletesTests`. Expected: compile error (`ImageDeletes`).

- [ ] **Step 3: Implement**

- In `clearPaneImages`, and before a whole draw in `draw`, when
  `deletes == .wholeTerminal`, the canvas doesn't fill the terminal,
  and `placedTiles > 0`: call `clearAllImages`, then go on with nothing
  of this pane's left to delete.
- Set `chosen` per the doc, with a doc comment that names it and its
  result.

- [ ] **Step 4: Run them to see them pass**

Run `ImageDeletesTests`, `PaneRoutingTests`, then `scripts/test.sh`.
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources Tests
git commit -m "feat: redraw every pane where delete by id fails"
```

---

### Task 8: Cleanup hides every pane's window

**Files:**
- Create: `Tests/SashwireCLITests/PaneCleanupTests.swift`
- Modify: `Sources/SashwireCLI/ShowFlow+Cleanup.swift` (`cleanUp`,
  `hide`)

**Interfaces:**
- Consumes: `PaneSet` (Task 2).
- Produces: `hide(_ windowIDs: [UInt32]) async`. Every `.hide` goes out
  in order on one task, and one `hideTimeout` timer bounds them all.
  `cleanUp` passes every pane's shown window (waiting ones included, as
  1.1 hides those too), in `layout.panes` order.
- Visibility changes: none.

- [ ] **Step 1: Write the failing tests**

`PaneCleanupTests.swift`, `@Suite("Pane cleanup", .timeLimit(.minutes(1)))`:

```swift
@Test("the run's end hides every shown window, then closes the link")
// panes show 42 and 7; prefix q → attempted contains .hide(42), .hide(7) in that order,
// before the link closes; terminal restored

@Test("hides stuck on a full socket hold the cleanup one hideTimeout in all")
// FakeLink(sending: .heldAfter(n)); FakeSleeper releases the one hide timer → the
// cleanup returns; the sleeper was asked for hideTimeout once
```

- [ ] **Step 2: Run them to see them fail**

Run `PaneCleanupTests`. Expected: FAIL (only 42 hidden).

- [ ] **Step 3: Implement**

Keep the comment on why the hides run on their own task.

- [ ] **Step 4: Run them to see them pass**

Run `PaneCleanupTests`, `PickerSwitchTests`, then `scripts/test.sh`.
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources Tests
git commit -m "feat: hide every pane's window at cleanup"
```

---

### Task 9: The app's key input goes to its share (test only)

**Files:**
- Modify: `Tests/SashwireTestSupport/FakeFocus.swift`,
  `Tests/SashwireAppCoreTests/AppSessionTests+Shares.swift`

**Interfaces:**
- Consumes: increment 2's shares by window id.
- Produces: `FakeFocus.checkedTargets: [FocusTarget]`: every target
  `state(of:)` was asked about, in order.
- Visibility changes: item 4.

- [ ] **Step 1: Write the test**

```swift
// Review: the pane's keys reach only its own share's app.
@Test("a key naming one share is checked against its window only")
func keyGoesToItsShare() async {
    // .show(42), .show(43) (Notes, pid 200), then a key down and up for window 43
    // #expect(focus.checkedTargets == [FocusTarget(pid: 200, windowID: 43)])
    // #expect(rig.poster.posted holds the key's down and up)
}
```

- [ ] **Step 2: Run it to see it fail**

Run `AppSessionTests`. Expected: compile error (`checkedTargets`).

- [ ] **Step 3: Add `checkedTargets`**

Add a second private `Mutex<[FocusTarget]>`, appended in `state(of:)`.

- [ ] **Step 4: Run it to see it pass**

Run `AppSessionTests`. Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Tests
git commit -m "test: pin key input to its share"
```

## Finish 3a

- [ ] Run `scripts/test.sh`. Expected: both runs pass, every module
  `ok`, script tests `OK`.
- [ ] Run `swift format lint --strict --recursive Package.swift Sources Tests`.
  Expected: no output.
- [ ] Run `wc -l Sources/*/*.swift Sources/*/*/*.swift Tests/*/*.swift | sort -n | tail -6`.
  Expected: no file over 400.
- [ ] Run `git diff <base> -- Tests/SashwireCLITests/OnePaneOutputTests.swift`.
  Expected: empty.
- [ ] Run `git diff <base> --stat -- Sources/SashwireCore Sources/SashwireAppCore`.
  Expected: nothing (no wire or app change).
- [ ] Run `python3 -I -m unittest discover -s scripts -p 'test_public_tree.py'`.
  Expected: `OK`.

**PR 3a ends here.** 3b starts from 3a's head.

---

### Task 10: The dev switch, and focus moved by keys

**Files:**
- Create:
  - `Sources/SashwireCLI/SplitsSwitch.swift`
  - `Sources/SashwireCLI/ShowFlow+Panes.swift`
  - `Tests/SashwireCLITests/PrefixKeysTests+Panes.swift`
  - `Tests/SashwireCLITests/PaneFocusTests.swift`
- Modify:
  - `Sources/SashwireCLI/Seams.swift` (`CLIEnvironment.splits`)
  - `Sources/SashwireCLI/ShowFlow.swift` (pass `splits` to the state;
    the two constructor sites)
  - `ShowFlow+Switch.swift` (`showWindow`'s forwarder)
  - `ShowState.swift` (`splits`)
  - `PrefixKeys.swift`, `InputForwarder.swift`,
    `InputForwarder+Keys.swift`, `PickerKeys.swift`
  - `ShowFlow+Input.swift` (`sendToWindow`, `deliver`, `releaseHeld`)
  - `ShowFlow+Picker.swift` (`pickStep`)
  - `Sources/sashwire/main.swift`
  - main design: Input; "Protocol between CLI and app"

**Interfaces:**
- Consumes: `PaneSet`, `PaneRig`, `redrawPanes` (Tasks 2, 3, 6).
- Produces:
  - `public enum SplitsSwitch: Equatable, Sendable { case off, on }`,
    with `public init(devValue: String?)`: `.on` only for `"1"`.
  - `CLIEnvironment.splits` (visibility items 2, 3); `ShowState.splits`.
  - `enum PaneCommand: Equatable, Sendable { case focus(Direction); case focusNext }`
    (Task 12 adds cases), in `PrefixKeys.swift`.
  - `PrefixDecision.pane(PaneCommand)`.
  - `PrefixKeys(keyboard:splits: SplitsSwitch = .off)`:
    - With `.on`, after the prefix, unmodified arrows decide
      `.pane(.focus(direction))`.
    - `o` decides `.pane(.focusNext)`, as does legacy `O`, and `o` with
      Caps Lock or Num Lock.
    - `|`, `-`, `x` and `m` stay `.swallow`.
  - `ForwardAction.pane(PaneCommand)`; `InputForwarder(windowID:keyboard:splits: = .off)`.
    The forwarder stops at a pane action, as it stops at `.help`, and
    returns the inputs after it.
  - `PickerCommand.pane(PaneCommand)`; `PickerKeys(modes:splits: = .off)`;
    `PickerKeys.disarm()`.
  - `ShowFlow.paneCommand(_ command: PaneCommand, _ state: inout ShowState) async throws(ShowEnd)`,
    in `ShowFlow+Panes.swift`.
  - `ShowFlow.releaseHeld(_ state: inout ShowState) async throws(ShowEnd)`,
    in `ShowFlow+Input.swift`. It hands `.focus(.lost)` to the current
    pane's forwarder through `sendToWindow`, which sends the ups and
    disarms its prefix. It also disarms `state.keys`.
  - `ShowFlow.raiseFocused(_ state: inout ShowState) async`: acts on
    `layout.focused`. If its window has its first frame and doesn't
    wait, it sends `.raise(windowID:)`.
  - `ShowFlow.changeFocus(from old: PaneID, _ state: inout ShowState) async throws(ShowEnd)`:
    act on `old` and `releaseHeld`, then `raiseFocused`.
- Visibility changes: items 2 and 3.

- [ ] **Step 1: Write the failing tests**

`PrefixKeysTests+Panes.swift`: `extension PrefixKeysTests` with a
nested `@Suite("Prefix keys with splits on") struct Panes`, so
`--filter PrefixKeysTests` runs it:

```swift
@Test("an unmodified arrow after the prefix moves focus that way",
      arguments: [(.up, Direction.up), (.down, .down), (.left, .left), (.right, .right)])
@Test("o after the prefix moves to the next pane, in either case and with the locks")
@Test("| - x and m stay reserved")   // Task 12 gives | - x their commands
@Test("with splits off, arrows and o do what they do in 1.1")  // .swallow
@Test("SplitsSwitch reads only 1 as on", arguments: [nil, "", "0", "true", "on", " 1"])
@Test("a run's environment has splits off unless it says otherwise")  // CLIEnvironment(...).splits == .off
```

`PaneFocusTests.swift`, `@Suite("Pane focus", .timeLimit(.minutes(1)))`.
Kitty modes and splits on; pane 1 (left, focused) shows 42 and pane 2
shows 7, each with a frame:

```swift
// Review Focus 1.
@Test("keys typed after prefix o in the same read reach the new pane's window")
// read prefix, o, then "a" in one Data → sent: …, .raise(windowID: 7), key "a" down/up for 7;
// nothing for 42 after the prefix; layout.focused == 2

// Review Focus 3.
@Test("leaving a pane sends its held keys' ups before the raise")
// Shift down (Kitty, held) in pane 1, then prefix o → sent order: shift up for 42, then
// .raise(windowID: 7)

@Test("a prefix armed in one pane never acts in another")
// arm the prefix in pane 1's forwarder; changeFocus(from: 1) (as a click will in increment 4);
// read "q" → sent to 7 as a key; focus back to 1 and "q" → sent to 42, run goes on

@Test("an arrow moves focus to the neighbour on that side; one with none changes nothing")
// prefix → in pane 1: focused 2; prefix → again: still 2, nothing sent

@Test("focus moving to a picker pane sends no raise; to a window waiting for its follow neither")

@Test("with splits off, prefix o does nothing")
```

- [ ] **Step 2: Run them to see them fail**

Run `PrefixKeysTests`, then `PaneFocusTests`. Expected: compile
errors (`SplitsSwitch`, `.pane`), then failures.

- [ ] **Step 3: Implement**

- **`main.swift`:**

  ```swift
  #if DEBUG
      // Dev builds only: release builds can't turn splits on.
      let splits = SplitsSwitch(devValue: ProcessInfo.processInfo.environment["SASHWIRE_DEV_SPLITS"])
  #else
      let splits = SplitsSwitch.off
  #endif
  ```

  Pass it as `splits:`.
- **Thread `splits`:** `ShowFlow.run` sets `state.splits`, and every
  `PickerKeys(modes:)` and `InputForwarder(windowID:keyboard:)` in
  `Sources` passes it.
- **`paneCommand`:**
  - `.focus(d)` runs `layout.moveFocus(d, in: state.terminal)`;
    `.focusNext` runs `layout.focusNext()`.
  - If the focus changed, `changeFocus`.
- **`deliver`:** its next pass acts on the new focused pane and reads
  what is left.
- **Main design, Input:** focus by keys raises the new pane's window,
  and leaving a pane releases its held keys and buttons.
- **Main design, Protocol:** `raise` is sent when focus moves by keys.
- **`PrefixKeys`' commented 1.0 key promise:** now says which keys act
  with splits on.

- [ ] **Step 4: Run them to see them pass**

Run `PrefixKeysTests`, `PaneFocusTests`, `InputForwarderTests`,
`PickerKeysTests`, then `scripts/test.sh`. Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources Tests docs
git commit -m "feat: move pane focus by keys in dev builds"
```

---

### Task 11: The mouse stays in the focused pane

**Files:**
- Create: `Sources/SashwireCLI/PaneMouse.swift`,
  `Tests/SashwireCLITests/PaneMouseTests.swift`
- Modify: `ShowFlow+Picker.swift` (`pick`)

**Interfaces:**
- Consumes: `PaneCanvas.cells`, `CellSize`, `MouseEncoding`.
- Produces: `enum PaneMouse`:
  - `static func cell(of report: MouseReport, encoding: MouseEncoding, cell: CellSize) -> (column: Int, row: Int)?`:
    0-based. Cell reports are 1-based, with 0 taken as 1; pixel reports
    give nil for a zero cell size.
  - `static func lies(_ report: MouseReport, in cells: CellRect, encoding: MouseEncoding, cell: CellSize) -> Bool`
- Visibility changes: none.

- [ ] **Step 1: Write the failing tests**

`PaneMouseTests.swift`, `@Suite("Pane mouse", .timeLimit(.minutes(1)))`,
in cell and pixel modes. The layout is split below; pane 2 (rows 12–23)
is focused, in a picker listing `PickerFlowTests.apps`:

```swift
@Test("a click in a lower picker pane picks the line under it, rows counted from the pane's top")
// press at screen row 15 → same window as click(row: 3) on a whole-terminal picker

@Test("a click or wheel outside the focused pane does nothing")
// press at row 5 (pane 1) → selection unchanged, nothing sent; wheel at row 5 → unchanged

@Test("a press over another pane's picture reaches no window")
// pane 1 shows 42 and is focused, pane 2 shows 7; press inside pane 2's placement → no .input sent

@Test("with one pane, clicks are 1.1's")   // existing PickerKeys/flow tests cover; one check here
```

- [ ] **Step 2: Run them to see them fail**

Run `PaneMouseTests`. Expected: compile error (`PaneMouse`).

- [ ] **Step 3: Implement**

In `pick`, drop mouse reports for which `PaneMouse.lies` is false for
`state.canvas(in:).cells`, then turn `.click(row: r)` into
`.click(row: r - cells.row)`. A shown window's forwarder already drops
presses outside its picture; leave it as is.

- [ ] **Step 4: Run them to see them pass**

Run `PaneMouseTests`, `PickerKeysTests`, then `scripts/test.sh`.
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources Tests
git commit -m "feat: keep the mouse in the focused pane"
```

---

### Task 12: Split and close by keys

**Files:**
- Create: `Sources/SashwireCLI/PaneText.swift`,
  `Tests/SashwireCLITests/PaneSplitTests.swift`
- Modify:
  - `PrefixKeys.swift` (`|`, `-`, `x` with splits on)
  - `ShowFlow+Panes.swift` (`split`, `closePane`)
  - `ShownWindow.swift` (`note`; `titleText` draws it)
  - `ShowFlow+Follow.swift` (the note ages on hint ticks)
  - `PrefixKeysTests+Panes.swift` (Task 10's "| - x and m stay
    reserved" test becomes "m stays reserved")

**Interfaces:**
- Consumes: `paneCommand`, `changeFocus`, `raiseFocused`, `releaseHeld`
  (Task 10);
  `redrawPanes` (Task 6); `PaneSet.nextID`/`add`/`remove` (Task 2);
  `state.latestList` (Task 4); `schedule.drop` (Task 5).
- Produces:
  - `PaneCommand` gains `case split(SplitAxis)` and `case close`.
    - `|`, Shift-`\` with text `|`, and legacy `|` decide
      `.pane(.split(.right))`.
    - `-` decides `.pane(.split(.below))`.
    - `x`, and legacy `X`, decide `.pane(.close)`.
  - `enum PaneText { static let noRoom = "No room to split" }`
  - `struct TitleNote: Equatable { let text: String; var ticks = 0 }`;
    `ShownWindow.note: TitleNote?`.
    - The title row shows it in place of the title, fitted, after the
      closed notice and before the follow notice.
    - It ends at the hint tick where `WindowFollow.noticeEnds(atTick:)`
      holds.
  - `ShowFlow.closePane(_ state: inout ShowState) async throws(ShowEnd)`:
    in the last pane it throws `.quit`. Otherwise:
    1. `releaseHeld`.
    2. If the pane shows a window, send `.hide(windowID:)`.
    3. Drop its tick need.
    4. `layout.closeFocused()`.
    5. Act on the heir, remove the closed pane, `admitFrames`.
    6. `redrawPanes`, then `raiseFocused`.
  - Test support: `PickerRig.init` gains `splits: SplitsSwitch = .off`,
    passed to the `CLIEnvironment` it builds.
- Visibility changes: none.

- [ ] **Step 1: Write the failing tests**

`PaneSplitTests.swift`, `@Suite("Pane split and close", .timeLimit(.minutes(1)))`,
with splits on. One pane shows 42 with frame 1 drawn:

```swift
@Test("prefix | splits right: the new pane takes focus and opens with the picker")
// layout.panes == [1, 2], focused 2; one deleteImages + clearScreen; pane 1's title and frame
// in the left cells; pane 2's picker page in the right cells; sent: .resize(PaneSize(42,
// 390 × 460)), then .listRequest (none waited)

@Test("prefix - splits below")

@Test("the new picker shows the latest list at once")
// latestList set → pane 2's page lists it before any reply

@Test("a split leaving a half under 10 × 3 changes nothing and the title row says so")
// terminal 19 × 24 → layout unchanged; pane 1's title row is "No room to split" (fitted);
// no .resize; after the next due hint ticks the title comes back

@Test("in a picker, no room to split is a notice until the next key")

@Test("prefix x closes the focused pane: its window is hidden and put back, the sibling refits")
// two panes, pane 2 (7) focused → sent: .hide(7), .resize(ShowRig.pane), .raise(42);
// layout.panes == [1]; pane 1 redrawn as 1.1 draws one pane

@Test("prefix x closes a pane whatever it shows", arguments: [picker, launch list starting,
      window before its first frame, window waiting for its follow])
// hide sent only where a window is shown (the waiting one included)

@Test("prefix x in the last pane quits and puts the window back")
// end == .quit; cleanup's .hide(42)

// Review Focus 3.
@Test("a button held over the closing pane's picture is released before its hide")

// Review Focus 1.
@Test("keys after prefix x in the same read reach the heir's window")

// Review Focus 2.
@Test("a launch answered after its pane closed shows nothing")
// pane 2 launch list sent .launch(id); prefix x; launchReply(id) → nothing written, no .show

@Test("a run with splits on splits on prefix |; with splits off it doesn't")
// PickerRig(…, splits: .on).run(): type prefix | then prefix q → output
// holds a second picker header at column 40; with .off it doesn't
```

- [ ] **Step 2: Run them to see them fail**

Run `PaneSplitTests`. Expected: FAIL (`|` swallowed).

- [ ] **Step 3: Implement `split(_ axis:_:)` and `closePane`**

`split`:
1. `releaseHeld` on the old pane.
2. `let id = state.panes.nextID`.
3. `layout.split(axis, newPane: id, in: state.terminal)`:
   - `.tooSmall`: set the note (window) or the notice (picker), and
     draw that pane's title row or page.
   - `.duplicateID`: nothing.
4. `.split` but `panes.add(id)` false: `layout.closeFocused()` takes the
   new pane off again.
5. Act on `id`. If `latestList` exists, `picker.listed` it.
6. `redrawPanes`.
7. Ask for the list and start the picker's ticker, as
   `enterWindowList` does after drawing.

- [ ] **Step 4: Run them to see them pass**

Run `PaneSplitTests`, `PrefixKeysTests`, then `scripts/test.sh`.
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources Tests
git commit -m "feat: split and close panes by keys"
```

---

### Task 13: Esc and Ctrl-C close the pane where 1.1 ends the run

**Files:**
- Create: `Tests/SashwireCLITests/PaneInterruptTests.swift`
- Modify:
  - `PickerKeys.swift` (Ctrl-C → `.interrupt`)
  - `WindowPicker.swift`, `LaunchPicker.swift` (`.leave`)
  - `ShowFlow+Picker.swift` (`windowCommand`, `pickStep`)
  - `ShowFlow+Launch.swift` (`launchStep`)
  - `ShowFlow+Input.swift` (`forward`, `whileWaiting`)
  - `ShowFlow+Help.swift` (`readHelp`)
- Tests changed, with reasons:
  - `PickerKeysTests`: the Ctrl-C rows (`"\u{03}"`, `"\u{1B}[99;5u"`,
    `"\u{1D}\u{03}"`) expect `.interrupt` in place of `.quit`. Ctrl-C
    now closes a pane, while prefix `q` still quits the run.
  - `WindowPickerTests.escape`: `.back` with nothing to go back to
    expects `.leave` in place of `.quit`, for the same reason.

**Interfaces:**
- Consumes: `closePane` (Task 12).
- Produces:
  - `PickerCommand.interrupt`.
  - `PickerOutcome.leave`: Esc with nothing to go back to, and Ctrl-C.
  - `LaunchOutcome.leave`: Ctrl-C.
  - `.quit` stays prefix `q`'s.
  - Where 1.1 throws `.quit` for Esc or Ctrl-C, the flow calls
    `closePane`, which still throws `.quit` in the last pane. That is:
    the picker, the launch list, before the first frame of a window
    chosen in the picker, while waiting for the app's new window, and
    in the help where `interruptQuits`. The help closes first.
- Visibility changes: none.

- [ ] **Step 1: Write the failing tests**

`PaneInterruptTests.swift`, `@Suite("Pane interrupts", .timeLimit(.minutes(1)))`.
Two panes with pane 2 focused; each test checks `layout.panes == [1]`
and the run going on:

```swift
@Test("Esc in a picker with nothing to go back to closes the pane")
@Test("Ctrl-C in a picker or a launch list closes the pane")
@Test("Ctrl-C before a picked window's first frame hides it and closes the pane")  // .hide(7)
@Test("Ctrl-C while waiting for the app's new window closes the pane")
@Test("Ctrl-C with the help open where it would quit closes the help and the pane")
@Test("in a shown window Esc and Ctrl-C go to the window")      // sent as keys to 7
@Test("prefix q quits every pane")                               // end == .quit; hides 42 and 7
@Test("prefix w in one pane takes only its window to its picker")
@Test("in the last pane Esc and Ctrl-C quit, as in 1.1")         // one pane: end == .quit
```

- [ ] **Step 2: Run them to see them fail**

Run `PaneInterruptTests`. Expected: FAIL (the run ends).

- [ ] **Step 3: Implement the outcomes and their call sites**

- [ ] **Step 4: Run them to see them pass**

Run `PaneInterruptTests`, `PickerKeysTests`, `WindowPickerTests`,
`LaunchPickerTests`, `HelpTests`, then `scripts/test.sh`.
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources Tests
git commit -m "feat: close the pane where Esc or Ctrl-C quit"
```

---

### Task 14: ● in the focused pane's title row, the others dimmed

**Files:**
- Create: `Sources/SashwireCLI/PaneTitle.swift`,
  `Tests/SashwireCLITests/PaneTitleTests.swift`
- Modify:
  - `PaneText.swift` (`mark`)
  - `ShownWindow.swift` (`titleRow(on:mark:)`)
  - `ShowPane.swift` (`ShowState.titleMark`)
  - every `titleRow(on:)` and `PickerText.screen` call in `Sources`
  - `ShowFlow+Panes.swift` (`changeFocus` redraws both panes' title
    rows)

**Interfaces:**
- Consumes: `PaneSet`, `changeFocus` (Tasks 2, 10).
- Produces:
  - `enum TitleMark: Equatable, Sendable { case none, focused, unfocused }`.
  - `ShowState.titleMark`: `.none` with one pane; `.focused` when the
    current pane is `layout.focused`; else `.unfocused`.
  - `PaneText.mark = " ●"`.
  - `enum PaneTitle`:
    - `static func row(_ text: (Int) -> String, mark: TitleMark, columns: Int) -> String`:
      - `.none`: `text(columns)`.
      - `.focused`: `text(columns - 2) + mark`.
      - `.unfocused`: `PickerText.SGR.dim + text(columns - 2) + PickerText.SGR.reset`.
    - `static func pickerScreen(_ page: PickerPage, on canvas: PaneCanvas, mark: TitleMark) -> String`:
      - With `.none`, `PickerText.screen(page, on: canvas)`.
      - Otherwise row 0 is `PaneTitle.row` of
        `PickerText.rowTexts(page, columns: $0, rows: 1).first ?? ""`,
        and rows 1… are `rowTexts` at the canvas's columns.
  - `ShownWindow.titleRow(on canvas: PaneCanvas, mark: TitleMark = .none)`.
- Visibility changes: none.

- [ ] **Step 1: Write the failing tests**

`PaneTitleTests.swift`, `@Suite("Pane titles")`:

```swift
@Test("one pane: the title row is 1.1's")  // .none == WindowTitle.row(...)

// Review Focus 4.
@Test("the text is cut first, so ● always shows",
      arguments: [10, 12, 39])
// title "\u{1B}[31m" + 40 × "漢" + "\u{07}" + "\u{301}" → ends with " ●"; CellWidth ≤ columns;
// contains no ESC but ours (none for .focused); hint and closed suffix also cut before ●

@Test("an unfocused title is dimmed, without ●")
@Test("a picker pane's first row takes the mark the same way")

@Test("in two panes the focused title shows ● and the other is dimmed")   // flow, PaneRig
@Test("moving focus redraws both title rows and nothing else")
// prefix o → writes: pane 1's row 0 dimmed, pane 2's row 0 with ●; no image commands
```

- [ ] **Step 2: Run them to see them fail**

Run `PaneTitleTests`. Expected: compile error (`TitleMark`).

- [ ] **Step 3: Implement**

On a focus change, `changeFocus` redraws, acting on each pane in turn:
the window's title row, or a picker's whole page.

- [ ] **Step 4: Run them to see them pass**

Run `PaneTitleTests`, `OnePaneOutputTests`, then `scripts/test.sh`.
Expected: PASS; `OnePaneOutputTests` unchanged.

- [ ] **Step 5: Commit**

```bash
git add Sources Tests
git commit -m "feat: mark the focused pane's title row"
```

---

### Task 15: The same window in another pane: ask, then move it

**Files:**
- Create: `Sources/SashwireCLI/ShowFlow+SameWindow.swift`,
  `Tests/SashwireCLITests/SameWindowTests.swift`
- Modify:
  - `ShowFlow+Switch.swift` (`showWindow` asks first)
  - `ShowFlow+Picker.swift` (`pick` reads the question's keys first)
  - `ShowPane.swift` (`question`)
  - `PaneText.swift` (`otherPane`)
  - main design: "Protocol between CLI and app" (a moved share is a
    `resize`)

**Interfaces:**
- Consumes: `PaneSet.showing`, `admitFrames`, `clearPaneImages`,
  `drawPane`, `openPicker`, `startTicker` (Tasks 2–6).
- Produces:
  - `struct SameWindowQuestion: Equatable { let window: ResolvedWindow; let other: PaneID }`;
    `ShowPane.question: SameWindowQuestion?`.
  - `PaneText.otherPane = " is shown in another pane. Show it here? [y/n]"`.
    The notice is `PickerNotice(text: window.app.name, suffix: PaneText.otherPane)`:
    the app name is cut first.
  - `showWindow`, for a window another pane shows (`panes.showing`
    other than the current pane): the window picker is up, or opens in
    place of the launch list, with the question. Nothing is sent.
  - `ShowFlow.answerQuestion(_ inputs: [TerminalInput], _ state: inout ShowState) async throws(ShowEnd) -> [TerminalInput]`:
    - `y` or `Y`: `moveHere`.
    - `n`, `N` or Esc: the question and its notice go.
    - Any other input does nothing: Ctrl-C, the prefix and its keys,
      and the mouse.
    - It returns the inputs after the answer.
  - `ShowFlow.moveHere(_ question: SameWindowQuestion, _ state: inout ShowState) async throws(ShowEnd)`:
    1. Act on `other`: take its `ShownWindow`, `clearPaneImages`, drop
       its tick need, then open its picker with
       `openPicker(notice: nil, returnTo: nil)`.
    2. Act on this pane: show the taken window with `sent` and
       `pointer` nil, keeping the old `pane` size. `drawPane` then
       sends exactly one `.resize` and draws the last frame here.
    3. `admitFrames`; start the hint ticker.
    4. If no pane shows the window any more, show it as 1.1 does.
- Visibility changes: none.

- [ ] **Step 1: Write the failing tests**

`SameWindowTests.swift`, `@Suite("Same window", .timeLimit(.minutes(1)))`.
Pane 1 shows 7 (Notes) with a frame; pane 2 is focused, in a picker
listing Notes' window 7:

```swift
@Test("choosing a window another pane shows asks, and sends nothing")
// Enter on window 7 → pane 2's row 0 is "Notes is shown in another pane. Show it here? [y/n]";
// nothing sent

@Test("y moves the window here: the app sees only a resize")
// sent == [.resize(PaneSize(windowID: 7, pixelWidth: 400, pixelHeight: 460))] (+ a list
// request for pane 1's picker if none waits); no .show, no .hide; pane 1's picker drawn in
// the left cells; pane 2's title row and frame in the right cells; pane 1's ids deleted

// Review Focus 2 (third case).
@Test("after y, frames and errors for the window go to its new pane")

@Test("n or Esc leaves the picker as it was", arguments: ["n", "N", "\u{1B}"])

@Test("other keys do nothing while the question is open", arguments: ["a", "\r", "\u{03}", "\u{1D}q"])
// state unchanged, nothing sent, run goes on

// Review Focus 4.
@Test("a hostile app name is fitted to the pane and the question's words stay")
// app name with ESC, BEL and 30 wide characters in a 10-column pane → row ends with "[y/n]"
// cut as the notice cuts (text first), within the pane's cells

@Test("y after the other pane let the window go shows it here as usual")  // .show(PaneSize(7, …))
@Test("one pane never asks")
```

- [ ] **Step 2: Run them to see them fail**

Run `SameWindowTests`. Expected: compile error (`SameWindowQuestion`).

- [ ] **Step 3: Implement, then update the main design's Protocol
  section**

The Protocol section gains: moving a shown window to another pane sends
one `resize`; the app keeps its share and its fit.

- [ ] **Step 4: Run them to see them pass**

Run `SameWindowTests`, `PickerSwitchTests`, then `scripts/test.sh`.
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources Tests docs
git commit -m "feat: ask before showing a window twice"
```

---

### Task 16: Hint and follow skip windows other panes show

**Files:**
- Create: `Tests/SashwireCLITests/PaneSkipTests.swift`
- Modify:
  - `WindowFollow.swift` (`newWindow(after:in:skipping:)`)
  - `ShownWindow.swift` (`newWindows(in:skipping:)`)
  - `ShowFlow+Follow.swift` (`followNewWindow`)
  - `ShowFlow+Replies.swift` (`countNewWindows`)
  - `PaneSet.swift` (`windows(besides:)`)

**Interfaces:**
- Consumes: `PaneSet` (Task 2).
- Produces:
  - `WindowFollow.newWindow(after:in:skipping: Set<UInt32> = [])`: the
    first new window not in `skipping`.
  - `ShownWindow.newWindows(in apps: [AppEntry], skipping shownElsewhere: Set<UInt32>) -> Int`:
    `max(0, n − startWindows − m)`.
    - `n` is the app's windows in `apps`.
    - `m` counts the app's windows in `apps` that are in
      `shownElsewhere` and weren't in `window.app.windows`.
    - With an empty set, this is 1.1's count.
  - `PaneSet.windows(besides pane: PaneID) -> Set<UInt32>`: every other
    pane's shown window.
- Visibility changes: none.

- [ ] **Step 1: Write the failing tests**

`PaneSkipTests.swift`, `@Suite("Panes skip each other's windows")`:

```swift
@Test("the follow skips a new window another pane shows")
// Safari: 42 closed in pane 1; new windows 50 (shown in pane 2) and 51 → follows to 51

@Test("the hint doesn't count a new window another pane shows",
      arguments: [/* (start ids, now ids, elsewhere, expected) */
        ([42, 43], [42, 43, 50], [], 1), ([42, 43], [42, 43, 50], [50], 0),
        ([42, 43], [42, 43, 50], [43], 1), ([42, 43], [42, 50], [], 0)])

@Test("with nothing shown elsewhere, the hint and the follow are 1.1's")
```

- [ ] **Step 2: Run them to see them fail**

Run `PaneSkipTests`. Expected: compile errors.

- [ ] **Step 3: Implement**

- [ ] **Step 4: Run them to see them pass**

Run `PaneSkipTests`, `WindowHintTests`, `WindowFollowTests`, then
`scripts/test.sh`. Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources Tests
git commit -m "feat: skip other panes' windows in hint, follow"
```

---

### Task 17: The help lists the pane keys; README and the main design describe them

**Files:**
- Create: `Tests/SashwireCLITests/HelpTests+Panes.swift`
- Modify:
  - `Sources/SashwireCLI/HelpText.swift`
  - `ShowFlow+Help.swift` (`drawHelp` passes `state.splits`)
  - `README.md` (bindings, lines 306–349)
  - main design: Terminal UX

**Interfaces:**
- Consumes: `SplitsSwitch` (Task 10).
- Produces:
  - `HelpText.lines(_ splits: SplitsSwitch) -> [String]`. `lines` stays,
    equal to `lines(.off)`. With `.on`, the five lines in "Decisions" go
    after `  w        windows`.
  - `HelpText.screen(columns:rows:splits: SplitsSwitch = .off)`.
- Visibility changes: none.

- [ ] **Step 1: Write the failing tests**

`HelpTests+Panes.swift`: `extension HelpTests` with a nested
`@Suite("Help with panes") struct Panes`:

```swift
@Test("with splits on, the help lists the split, focus and close keys")
// each of | - o x after the prefix (splits on) decides .pane(…) and has its line;
// "  arrows   " is listed; m isn't

@Test("with splits off, the help is 1.1's")   // lines(.off) == HelpText.lines

@Test("over two panes the help covers the terminal; any key closes it and every pane is redrawn")
// openHelp → deleteImages once, HelpText.screen(80, 24, .on); "x" → redrawPanes' bytes
```

- [ ] **Step 2: Run them to see them fail**

Run `HelpTests`. Expected: compile error (`lines(_:)`).

- [ ] **Step 3: Implement, then write the docs**

- **README bindings:**
  - Each pane key gets its final text: `|` split right; `-` split
    below; arrows, focus that way; `o`, next pane; `x`, close the pane,
    quitting in the last.
  - Esc and Ctrl-C close a pane where they would quit, and quit in the
    last one.
  - The rows keep their *coming* marks while release builds have
    splits off (owner question 4). `m` stays *coming*.
- **Main design, Terminal UX:**
  - The prefix list gains the pane keys and the Esc and Ctrl-C rule.
  - The title row: ● in the focused pane, others dimmed, none with one
    pane.
  - The help.
  - The sentence "Until splits, the picker, the text menu and the help
    exist…" becomes: in release builds `|`, `-`, `o`, `x` and the
    arrows do nothing until splits are turned on; `m` waits for the
    text menu.
- Leave the box diagram for increment 5's lines.

- [ ] **Step 4: Run them to see them pass**

Run `HelpTests`, then `scripts/test.sh`. Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources Tests README.md docs
git commit -m "feat: list the pane keys in the help"
```

## Finish 3b

- [ ] Run `scripts/test.sh`. Expected: both runs pass, every module
  `ok`, script tests `OK`.
- [ ] Run `swift format lint --strict --recursive Package.swift Sources Tests`.
  Expected: no output.
- [ ] Run `wc -l Sources/*/*.swift Sources/*/*/*.swift Tests/*/*.swift | sort -n | tail -6`.
  Expected: no file over 400.
- [ ] Run `git diff <base> -- Tests/SashwireCLITests/OnePaneOutputTests.swift`.
  Expected: empty.
- [ ] Run `git diff <base> --stat -- Sources/SashwireCore`.
  Expected: nothing (no wire change).
- [ ] Build the CLI both ways and look for the switch's name:
  `env -i HOME="$HOME" PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin LANG=en_US.UTF-8 TMPDIR="$(getconf DARWIN_USER_TEMP_DIR)" swift build -c release --product sashwire > .superpowers/release-build.log 2>&1`,
  then `grep -c SASHWIRE_DEV_SPLITS .build/release/sashwire`.
  Expected: `0`. The same for a debug build and `.build/debug/sashwire`
  gives a count above 0.
- [ ] Run `python3 -I -m unittest discover -s scripts -p 'test_public_tree.py'`.
  Expected: `OK`.
- [ ] **The owner's hand check** (agents never run the app).
  1. On the Mac, install a debug build of the app and its CLI:
     `scripts/build_app.py --install`, which builds debug by default.
  2. From another machine, in Ghostty:
     `ssh -t <mac> 'SASHWIRE_DEV_SPLITS=1 sashwire'`.
  3. Pick a window that changes on its own, such as a clock or a
     running build. Prefix `|`; pick another live window in the right
     pane. **Both panes update, each in its half.**
  4. Type in the left pane: text reaches only the left window. Prefix
     →, then type: text reaches only the right window. **Input reaches
     only the focused one.** Hold Shift, press prefix ←, then let go:
     no stuck Shift on the Mac.
  5. Prefix `-` in the right pane, then Esc in the new picker: it
     closes. Pick the left pane's window in a new pane and answer `y`:
     it moves, and the other pane shows its picker.
  6. Resize the terminal: every window refits. Prefix `x`: the window
     goes back to its place on the Mac.
  7. Measure what increment 2 left open:
     - Close a slow app's pane, then type at once in the other: note
       any key delay over about 300 ms.
     - Prefix `q` with two windows shown: both go back to their places.
  8. If the delete-by-id check has run, repeat steps 3 and 5 in Kitty,
     WezTerm and iTerm2: no stale tiles, no picture lost in the other
     pane.
  9. Release check: with a release build, `SASHWIRE_DEV_SPLITS=1
     sashwire` and prefix `|` do nothing, as in 1.1.

## Triage

### Increment 1's "Left for increment 3"

| Item | Where |
|---|---|
| Route frames by window id, and the server messages too | Task 3 (frames, window errors), Task 4 (replies) |
| `showFrames` with every pane's window | Task 3 (`admitFrames`) |
| Whole-terminal steps (openHelp, redraw, drawContent, help closing) reset only the focused pane | Task 6 |
| `clearing(on:)` reads ids from `sent`; track them apart; DrawnCells records placed ids first | Task 3 (`placedTiles`, `liveIDs`), after Task 1's split |
| Panes keyed by `PaneID`, one focus, the lowest free `ImageBand` | Task 2 |
| The delete-by-id check | Task 7 and "Delete by id: the dependency" |
| Width disagreements spill into the neighbour | Ruled out for 3 (below) |
| Picker clicks read terminal rows as pane rows | Task 11, pulled in from 4 (owner question 7) |
| The byte cost of padded rows and per-tile deletes | Increment 5, as increment 2 triaged: it needs measuring and changes no behaviour |
| Split DrawnCells.swift, PickerText.swift and ShowFlow+Switch.swift before adding | DrawnCells: Task 1. PickerText: nothing is added (Task 14 composes the title row outside it), so it isn't split. ShowFlow+Switch: 270 lines after increment 2; this plan adds about 30 |
| A pane beside another that leaves before drawing writes an empty string | Task 3 |

**Width disagreements, ruled out for 3.**
- `CellWidth` overcounts every doubtful case, so jamo and other narrow
  disagreements leave a gap, not a spill. `PaneCanvasTests.leadingJoiners`
  pins joiners.
- What's left is ambiguous-width characters on a terminal set to draw
  them wide, which is a non-default setting in all four terminals.
  There, a title row can push inert glyphs into the divider column or a
  right-hand neighbour, until that pane next draws.
- No escape and no input crosses.
- Counting ambiguous characters wide in panes beside another is a
  `CellWidth` change with its own goldens. It belongs with increment
  5's lines, which draw in those cells (owner question 8).

### Increment 2's carried items (`.superpowers/inc3-plan-inputs.md`)

| Item | Where |
|---|---|
| `raise` overwrites `lastFocus` mid-drag | Ruled out by order: `changeFocus` sends the left pane's ups before the `raise` (Task 10's test pins it), so no drag is held when the app raises. No app change |
| The duplicate-install path | Stays unreachable: `show` stays on the app's loop, and `y` moves a share with one `resize`, never a second `show` (Task 15's test) |
| `hide` and `raise` hold the app's request loop | Measured in the hand check (step 7); no code change in 3 (owner question 9) |
| Key routing not pinned per share | Task 9 |
| Put-backs are serial against the 2 s stop limit | Hand check step 7 (quit with two windows); owner question 9 |
| The delete-by-id hand check | Task 7 and "Delete by id: the dependency" |
| The merge order (PR 47 → 49 → 50) | 3a is stacked on PR 50 and rebases once those merge; 3b stacks on 3a |

### What stays for later

- **Increment 4:** a press in an unfocused pane focuses it, and the
  wheel and moves over it are ignored.
  `ShowFlow.changeFocus(from:_:)` is the step a click takes.
- **Increment 5:**
  - Lines, using the divider cells (blank here).
  - "Too small" in a title row.
  - The unfocused frame cap, at the inbox's slot hand-out.
  - The 5-pane question, at `PaneSet.add`.
  - Terminal detection for delete by id.
  - The byte cost.
- **Increment 6:** the app leaves other panes' windows out of each
  capture.
- **Increments 3–6:** the last removes `SplitsSwitch`.
