# Splits, increment 1: panes inside — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task, with a fresh Opus implementer and a fresh Opus reviewer for each task and a whole-branch review at the end. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The CLI keeps its one pane as a pane: a one-pane `PaneLayout` in
`ShowState`, sizes and placements from the pane's `PaneFrame`, text and
images drawn inside the pane with image ids from a band of its own, and a
frame slot and a resize slot per window. Every byte a one-pane run writes
to the terminal stays the same as in 1.1.

**Architecture:** `ShowState` gains a layout and a `ShowPane` (what the
pane shows, and its image band). The existing `shown`, `picker` and
`launcher` forward to that pane, so the flow's logic doesn't change.
Drawing goes through a `PaneCanvas` (rows and clears limited to the pane's
cells) and a per-pane `ImageClearing`. A pane that fills the terminal
writes exactly what 1.1 writes: erase line, clear screen, delete all. A
pane beside another blanks only its own cells and deletes only its own
images by id. Only tests can reach that case until increment 3.
`ShowInbox` and `LinkSender` key their slots by window id.

**Tech Stack:** Swift 6, Swift Testing, SwiftPM; Kitty graphics protocol;
ECMA-48 control sequences.

**Spec:** `docs/superpowers/specs/2026-12-11-splits-design.md`: Increments,
item 1; Protocol 2, The CLI (State, Drawing inside a pane, Images, Slots);
Constraints; Anti-goals.

## Global Constraints

- AGENTS.md and `docs/TESTING.md`: TDD, with each test seen failing first
  (a compile error for a missing symbol counts); Swift Testing only
  (`@Test`, `#expect`, `#require`); no warnings and none silenced; no
  force unwraps, `try!` or implicitly unwrapped optionals; original code
  only; `scripts/test.sh` must pass with ≥ 95% line coverage per module.
- SwiftLint `strict: true`: files ≤ 400 lines, type bodies ≤ 250,
  function bodies ≤ 50, complexity ≤ 10, test files included. Files at or
  near the limit: `PickerText.swift` 389, `ShowFlow+Switch.swift` 372,
  `ShowFlow.swift` 362, `ShowInbox.swift` 353 and `PaneLayout.swift` 399
  (`PaneLayout.swift` isn't touched). Split a file before adding to it;
  each task says where code moves.
- Security: a string from another app reaches the terminal only through
  `TerminalText.fitted(_:toCells:)`, fitted to the pane's columns. Never
  log keystrokes or window contents.
- Nothing visible changes. The spec's Anti-goals list "any change to a
  one-pane run of 1.1" as a failure. A one-pane run's terminal output
  stays byte-for-byte 1.1's. Task 1's goldens pin this, and no later task
  edits them.
- Terminals: Ghostty is the reference; iTerm2 3.7.9+ and the other
  Kitty-graphics terminals keep working. Delete by id (`a=d,d=I`) isn't
  proven on every terminal. In this increment only a pane that doesn't
  fill the terminal sends it, and no run has such a pane until splits are
  on. A pane that fills the terminal deletes with `a=d,d=A`, as 1.1 does.
- `main` stays releasable: no key, message or protocol changes, and no
  dev switch is needed yet.
- 1.1's behaviour tests keep their names and assertions. The only edits
  allowed are the mechanical signature updates listed in each task: same
  values, with the one pane's frame or canvas in place of the terminal.
- "Run `<Suite>`" means
  `env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" LANG="${LANG:-en_US.UTF-8}" swift test --filter <Suite>`.
  A pass prints `Test run with … passed`. Never print the environment.
- Tracked files contain no `#` followed by a digit (write "issue 15"), no
  issue or pull URLs of this repository, and no local user names or home
  paths (`scripts/test_public_tree.py` checks this).
- Commits use Conventional Commits, a subject of at most 50 characters in
  the imperative, and are signed. Never use `--no-verify`. One commit per
  task.

## Decisions (made in this plan; open to change)

- **Pane ids and image bands.** The first pane's id is 1
  (`ShowPane.firstID`). Each image band holds 65 536 ids, and band n
  starts at `32 + n × 65 536`. Band 0 is therefore 1.1's tile ids (32 +
  tile index), and the probe's id, 31, stays outside every band. 65 535
  bands fit in `UInt32`. Increment 3 gives each new pane the lowest band
  no open pane uses. A frame with more tiles than its band holds (more
  than 2 million cells) isn't drawn.
- **Rows padded to the pane's width.** The spec says rows are padded to
  the pane's width. A pane that spans the terminal's width draws a row as
  1.1 does (cursor, erase line, text): the erased line belongs to the pane
  alone. A narrower pane first overwrites the row's cells with spaces, then
  writes the text. The caller fits the text, so the canvas never measures
  SGR sequences. Clearing a pane is clear screen when the pane fills the
  terminal, and otherwise blanks each of its rows.
- **Whole-terminal redraws.** A terminal resize, and the help opening or
  closing, still delete every image and clear the screen, as the spec
  says.
- **Panes with no cells.** A pane with no cells, such as on a terminal
  that reports 0 rows or columns, draws no rows. 1.1 wrote a cursor move
  and an erase line to a row that doesn't exist there. That is the only
  byte change in this increment, and nothing on screen differs. Clearing
  a pane that fills the terminal is still clear screen, as in 1.1.
- **Frame slots.** Frame slots are handed out in the order they were
  filled, and a replaced frame keeps its slot's place. Focused-first
  ordering and the 200 ms cap come in increment 5. Skipped sequence
  numbers are counted per window.
- **Resize slots.** A newer resize replaces its window's waiting resize
  only when no `show` or `hide` of that window waits after it; otherwise
  it joins the end of the queue. In 1.1 a resize could overtake its
  window's `hide` and `show` and leave the window at the old size (Review
  Focus 4).

## Review Focus

1. A title or app name of wide characters and escape sequences, in a pane
   of odd width, never spills into the pane beside it (Task 4).
2. On a terminal that reports 0 rows or columns, or for a pane the layout
   leaves with no cells, no row is drawn and no negative range traps
   (Task 2; Task 3 keeps 1.1's geometry tests for no cells, no cell size
   and a terminal too small).
3. Image ids at the end of a band never overflow `UInt32` and trap; a
   frame with more tiles than its band is skipped (Task 5).
4. A resize queued while its window's `hide` and `show` are still waiting
   never goes before them (Task 7).
5. When a window leaves and is shown again, its late frames are dropped
   and its skipped count starts again (Task 6).

## File map

| File | Responsibility | Task |
|---|---|---|
| `Tests/SashwireCLITests/OnePaneOutputTests.swift` (new) | 1.1's bytes for a frame, a refit, and back to the picker | 1 |
| `Sources/SashwireCLI/PaneCanvas.swift` (new) | Rows and clears limited to one pane's cells | 2 |
| `Tests/SashwireCLITests/DrawnCells.swift` (new) | Test reader of the cells output touches; split fixtures | 2 |
| `Sources/SashwireCLI/ShowPane.swift` (new) | One pane's content and band; `ShowState`'s focused-pane geometry | 3–5 |
| `Sources/SashwireCLI/ShowState.swift` | Layout, focused pane, forwarding properties | 3, 5 |
| `Sources/SashwireCLI/ShowGeometry.swift` | Sizes and placements from a `PaneFrame` | 3 |
| `Sources/SashwireCLI/ShownWindow.swift` | Title row on a canvas; `SentFrame.tileCount` | 4, 5 |
| `Sources/SashwireCLI/PickerText.swift` | Page drawn on a canvas | 4 |
| `Sources/SashwireCLI/ImageBand.swift` (new) | `ImageBand`, `ImageClearing` | 5 |
| `Sources/SashwireCLI/FrameDrawing.swift` | Tiles drawn with a band; per-pane deletes | 5 |
| `Sources/SashwireCLI/FrameSlots.swift` (new) | Per-window frame slots, window filter, skipped counts | 6 |
| `Sources/SashwireCLI/ShowInbox.swift` | Uses `FrameSlots`; `showFrames(of: Set<UInt32>)` | 6 |
| `Sources/SashwireCLI/LinkSender.swift` | One waiting resize per window | 7 |
| `Sources/SashwireCLI/ShowFlow*.swift` | Call sites only | 3–6 |

---

### Task 1: Pin one pane's terminal output

**Files:**
- Create: `Tests/SashwireCLITests/OnePaneOutputTests.swift`

**Interfaces:**
- Consumes (code as it is at dfb49ee): `ShowRig(terminal:)`, `run()`,
  `answerProbe()`, `ShowRig.quitKeys(.legacy)`, `ShowRig.openingSends`,
  `ShowFlowLoopTests.frame(_:)`, `AppFixtures.safari`,
  `FakeTerminal.resize(to:)`, `waitForWrites(_:)`, `type(_:)`,
  `FakeLink.push(_:)` and `waitForSent(_:)`.
- Produces: three goldens. Every later task keeps them passing without
  editing them.

This is a characterization test. It is written and recorded against
today's code, so its goldens are 1.1's bytes.

- [ ] **Step 1: Write the tests with empty goldens**

The terminal is 12 rows × 40 columns of 10 × 20-pixel cells
(`TerminalWindowSize(rows: 12, columns: 40, pixelWidth: 400, pixelHeight: 240)`),
so golden lines stay under SwiftLint's 120 characters.

`static func readable(_ writes: [Data]) -> String` turns the writes into
text:
- each write is read as UTF-8;
- each Kitty graphics command's payload (from its `;` to `ESC \`) becomes
  `…`, because compressed bytes may differ between macOS versions (tiles
  here fit in one chunk each, so `m=0` stays);
- ESC becomes `␛`;
- a line break goes before each cursor move and after each graphics
  command, and a line `--` goes between writes;
- every line ends in `¶`, so no line ends in a space.

The goldens are raw multi-line literals (`#"""…"""#`). Between frames,
wait for the previous frame's write, so the inbox can't replace one
frame with the next. The changed frame comes from a private helper like
`ShowFlowTileTests.frame(changingPixelAt:_:)`, which is private to its
file.

```swift
@Suite("One pane's terminal output", .timeLimit(.minutes(1)))
struct OnePaneOutputTests {
    @Test("a frame, then one changed tile, write what 1.1 writes")
    func frames() async {
        // show Safari; Loop.frame(1); the same frame with pixel (9, 5) changed; prefix q
        let text = Self.readable(rig.terminal.written)
        #expect(text == Self.framesGolden, "\(text)")
    }

    @Test("a refit writes what 1.1 writes and tells the app the new size")
    func refit() async {
        // show Safari; Loop.frame(1); resize to 14 × 48 (480 × 280 px); the frame redrawn; prefix q
        #expect(text == Self.refitGolden, "\(text)")
        #expect(resizes == [PaneSize(windowID: 42, pixelWidth: 480, pixelHeight: 260)])
    }

    @Test("back to the picker and to the window again write what 1.1 writes")
    func backToPicker() async {
        // show Safari; Loop.frame(1); "\u{1D}w"; push .listReply([AppFixtures.safari]); "\r"; prefix q
        #expect(text == Self.pickerGolden, "\(text)")
        #expect(
            Array(rig.link.sent.dropFirst(ShowRig.openingSends).prefix(3)) == [
                .hide(windowID: 42), .listRequest,
                .show(PaneSize(windowID: 42, pixelWidth: 400, pixelHeight: 220)),
            ])
    }
}
```

- [ ] **Step 2: Run them to see them fail**

Run `OnePaneOutputTests`. Expected: FAIL, with three
`Expectation failed: (text → …) == (Self.…Golden → "")`, each printing
the readable text as its comment.

- [ ] **Step 3: Record the goldens**

Paste each printed text into its golden, but read it through first and
check that:
- `framesGolden` has one `␛_Ga=d,d=A,q=2␛\` before the tile with `i=32`;
  ids rise by one per tile; the change is one tile with no delete; and
  the title row is `␛[1;1H␛[2K` followed by the title;
- `refitGolden` has `␛_Ga=d,d=A,q=2␛\␛[2J` and the title row before the
  frame, which is drawn whole;
- `pickerGolden` has the delete-all, two picker pages made of
  `␛[n;1H␛[2K` rows, then `␛[2J` and the title row.

- [ ] **Step 4: Run them to see them pass**

Run `OnePaneOutputTests` twice. Expected: PASS both times.

- [ ] **Step 5: Commit**

```bash
git add Tests/SashwireCLITests/OnePaneOutputTests.swift
git commit -m "test: pin one pane's terminal output"
```

### Task 2: A canvas bounded to one pane

**Files:**
- Create: `Sources/SashwireCLI/PaneCanvas.swift`
- Create: `Tests/SashwireCLITests/DrawnCells.swift` (the test reader and
  fixtures)
- Test: `Tests/SashwireCLITests/PaneCanvasTests.swift`

**Interfaces:**
- Consumes: `PaneFrame`, `CellRect` and `TerminalSize` (SashwireCore,
  `LayoutTypes.swift`); `TerminalControl.drawRow(_:_:)`,
  `moveCursor(row:column:)` and `clearScreen`; `CellWidth.of(_:)`.
- Produces:

```swift
/// The cells one pane draws text in; its rows and clears never reach past them.
struct PaneCanvas: Equatable, Sendable {
    let cells: CellRect                                  // title row and content
    init(cells: CellRect, in terminal: TerminalSize)
    init(_ frame: PaneFrame, in terminal: TerminalSize)  // cells: the title row over the content
    var columns: Int { get }                             // at least 0
    var rows: Int { get }                                // at least 0
    var fillsTerminal: Bool { get }                      // cells are the whole terminal
    func row(_ row: Int, _ text: String) -> String       // row from the pane's top; text fitted by the caller
    var clear: String { get }
}
```

Test target only:

```swift
struct DrawnCells {
    struct Cell: Hashable { let column: Int; let row: Int }
    let cells: Set<Cell>
    let deletedIDs: [UInt32]
    let deletesEveryImage: Bool
    init(_ output: String, in terminal: TerminalSize)
    init(_ output: Data, in terminal: TerminalSize)
    func lie(in rect: CellRect) -> Bool                  // every touched cell is in rect
}
enum PaneFixtures {                                      // 80 × 24 cells of 10 × 20 px, split right
    static let terminal: TerminalSize
    static let left: PaneFrame    // pane 1: title (0,0,39,1), content (0,1,39,23), pixels (0,20,390,460)
    static let right: PaneFrame   // pane 2: title (40,0,40,1), content (40,1,40,23), pixels (400,20,400,460)
}
extension PaneCanvas {
    static func whole(columns: Int, rows: Int) -> PaneCanvas  // fills a terminal that size
}
```

The canvas keeps its cells and the terminal's columns and rows, not the
cell size, so two canvases over the same cells compare equal.
`row(_:_:)` draws nothing for a row outside the pane or for a pane with
no columns. For a pane that spans the terminal's width it returns
`TerminalControl.drawRow(cells.row + row, text)`. Otherwise it returns a
cursor move to the row's first cell, `columns` spaces, the same cursor
move again, then `text`. `clear` is `TerminalControl.clearScreen` when the
pane fills the terminal; otherwise it is `row(r, "")` for every row of
the pane.

`DrawnCells` reads output the way a terminal would, starting with the
cursor at (0, 0):
- cursor moves (`CSI r;c H`);
- erase line (`CSI 2 K`), which touches the terminal's whole row;
- clear screen (`CSI 2 J`), which touches every cell;
- SGR sequences and private modes, which touch no cells;
- Kitty graphics: `a=T` covers `c` × `r` cells at the cursor, `a=d,d=I,i=n`
  adds n to `deletedIDs`, and `a=d,d=A` sets `deletesEveryImage`;
- printable characters, which take `CellWidth.of` cells each and move the
  cursor on.

Any other sequence is reported with `Issue.record`, so no test can pass
because the reader skipped something it doesn't know. Keep each
function's complexity at 10 or less.

- [ ] **Step 1: Write the reader, the fixtures and the failing tests**

```swift
@Suite("Pane canvas")
struct PaneCanvasTests {
    @Test("the fixtures are PaneLayout's right split of 80 × 24")
    func fixtures() {
        // PaneLayout(pane: PaneID(1)), split .right with PaneID(2), in PaneFixtures.terminal
        #expect(layout.frames(in: PaneFixtures.terminal) == [PaneFixtures.left, PaneFixtures.right])
    }

    @Test("the reader sees an erased line reach past a pane")
    func readerCatchesEraseLine() {
        let drawn = DrawnCells(TerminalControl.drawRow(0, "x"), in: PaneFixtures.terminal)
        #expect(!drawn.lie(in: right.cells))
    }

    @Test("a pane filling the terminal draws rows and clears as 1.1 does")
    func wholeIsOnePointOne() {
        let canvas = PaneCanvas.whole(columns: 80, rows: 24)
        #expect(canvas.fillsTerminal)
        #expect(canvas.row(0, "Safari") == TerminalControl.drawRow(0, "Safari"))
        #expect(canvas.row(23, "x") == TerminalControl.drawRow(23, "x"))
        #expect(canvas.clear == TerminalControl.clearScreen)
    }

    @Test("a row beside another pane blanks the pane's cells of it, then draws the text")
    func rowBeside() {
        let row = right.row(2, "abc")
        let cursor = TerminalControl.moveCursor(row: 2, column: 40)
        #expect(row == cursor + String(repeating: " ", count: 40) + cursor + "abc")
        #expect(DrawnCells(row, in: PaneFixtures.terminal).lie(in: right.cells))
    }

    @Test("clearing a pane beside another blanks exactly its cells")
    func clearBeside() {
        #expect(DrawnCells(right.clear, in: PaneFixtures.terminal).cells == every cell of right.cells)
        #expect(!right.clear.contains(TerminalControl.clearScreen))
    }

    @Test("a full-width pane below another erases whole rows, which are its own")
    func fullWidthBelow() {
        let below = PaneCanvas(
            cells: CellRect(column: 0, row: 12, columns: 80, rows: 12), in: PaneFixtures.terminal)
        #expect(!below.fillsTerminal)
        #expect(below.row(0, "x") == TerminalControl.drawRow(12, "x"))
        #expect(DrawnCells(below.clear, in: PaneFixtures.terminal).lie(in: below.cells))
    }

    @Test("a row outside the pane draws nothing", arguments: [-1, 24])
    func rowOutside(row: Int) {
        #expect(right.row(row, "x") == "")
    }

    // Review Focus 2.
    @Test("a pane with no cells draws nothing")
    func noCells() {
        let empty = PaneCanvas(
            cells: CellRect(column: 80, row: 0, columns: 0, rows: 24), in: PaneFixtures.terminal)
        #expect(empty.row(0, "x") == "")
        #expect(empty.clear == "")
    }
}
```

Here `right` is `PaneCanvas(PaneFixtures.right, in: PaneFixtures.terminal)`.

- [ ] **Step 2: Run them to see them fail**

Run `PaneCanvasTests`. Expected: FAIL to compile with
`cannot find 'PaneCanvas' in scope`.

- [ ] **Step 3: Implement `PaneCanvas` in `Sources/SashwireCLI/PaneCanvas.swift`**

Implement it as the Interfaces block says, with doc comments that sketch
the two ways a row is drawn.

- [ ] **Step 4: Run them to see them pass**

Run `PaneCanvasTests`. Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/SashwireCLI/PaneCanvas.swift Tests/SashwireCLITests/DrawnCells.swift \
    Tests/SashwireCLITests/PaneCanvasTests.swift
git commit -m "refactor: add a canvas bounded to one pane"
```

### Task 3: The show's pane in a layout, with geometry from its frame

**Files:**
- Create: `Sources/SashwireCLI/ShowPane.swift`
- Test: `Tests/SashwireCLITests/ShowPaneTests.swift`
- Modify: `Sources/SashwireCLI/ShowState.swift:72-87` (`shown`, `picker`
  and `launcher` move into `ShowPane`)
- Modify: `Sources/SashwireCLI/ShowGeometry.swift:43-126`
- Modify: `Sources/SashwireCLI/ShowFlow.swift:246-266` (`startSession`)
- Modify: `Sources/SashwireCLI/ShowFlow+Loop.swift:102-129` (`draw`) and
  `:191-208` (`redraw`)
- Modify: `Sources/SashwireCLI/ShowFlow+Switch.swift:67-95` (`showWindow`)
  and `:136-149` (`showFollowed`)
- Test: `Tests/SashwireCLITests/ShowGeometryTests.swift` (signatures)
- Test, mechanical edits: `ShowFlowLoopTests+Resize.swift:81`,
  `WindowFollowTests+Wait.swift:123`, `ShowFlowTileTests.swift:91`

**Interfaces:**
- Consumes: `PaneLayout(pane:)` and `frames(in:)` (SashwireCore);
  `PaneFixtures` (Task 2).
- Produces:

```swift
/// One pane of the session: the window it shows, or its picker. Task 5 adds `images`.
struct ShowPane {
    static let firstID = PaneID(1)
    let id: PaneID
    var shown: ShownWindow?        // moved from ShowState with its doc comment
    var picker = WindowPicker()    // likewise
    var launcher: LaunchPicker?    // likewise
}

// ShowState (state in ShowState.swift; methods in an extension in ShowPane.swift)
var layout: PaneLayout                          // PaneLayout(pane: ShowPane.firstID)
var focusedPane: ShowPane                       // ShowPane(id: ShowPane.firstID); the only pane until increment 3
var shown: ShownWindow? { get set }             // focusedPane's; so are picker and launcher
var picker: WindowPicker { get set }
var launcher: LaunchPicker? { get set }
func paneFrame(in terminal: TerminalSize) -> PaneFrame?                 // focusedPane's frame in the layout
func paneSize(windowID: UInt32, in terminal: TerminalSize) -> PaneSize?

// ShowGeometry: these replace the versions that take `terminal:`
public static func paneSize(windowID: UInt32, in pane: PaneFrame) -> PaneSize?
public static func placement(frameWidth: Int, frameHeight: Int, in pane: PaneFrame) -> Placement?
```

`placement` takes the cell size from the pane itself:
`contentPixels.width / content.columns`, and the same for the height.
That division is exact for a usable pane with pixels, and only such a
pane gets a placement. Remove `ShowGeometry.paneID` and the layout that
`usablePane(in:)` builds; the usable check (`isUsable`, positive pixels)
stays and applies to the frame passed in. Update the doc comments of
`ShowGeometry` and `ShowState`.

- [ ] **Step 1: Write the failing tests**

```swift
@Suite("Show pane")
struct ShowPaneTests {
    @Test("a session starts with one pane, which has focus")
    func onePane() {
        #expect(state.layout.panes == [ShowPane.firstID])
        #expect(state.layout.focused == ShowPane.firstID)
        #expect(state.focusedPane.id == ShowPane.firstID)
    }

    @Test("what the session shows is its focused pane's")
    func forwards() {
        // state.shown = window 42; state.picker.returnWindow = ShowRig.window; state.launcher = LaunchPicker()
        #expect(state.focusedPane.shown?.window == ShowRig.window)
        #expect(state.focusedPane.picker.returnWindow == ShowRig.window)
        #expect(state.focusedPane.launcher != nil)
    }

    @Test("the one pane's frame fills the terminal")
    func frameFills() {
        #expect(
            state.paneFrame(in: PaneFixtures.terminal)
                == PaneFrame(
                    id: ShowPane.firstID, title: CellRect(column: 0, row: 0, columns: 80, rows: 1),
                    content: CellRect(column: 0, row: 1, columns: 80, rows: 23),
                    contentPixels: PixelBox(x: 0, y: 20, width: 800, height: 460), isUsable: true))
    }

    @Test("the pane size is the focused pane's content")
    func paneSize() {
        #expect(state.paneSize(windowID: 42, in: PaneFixtures.terminal) == ShowRig.pane)
        // The test splits state.layout right with PaneID(2) and focuses PaneID(1) again;
        // no run reaches this state until increment 3.
        #expect(
            state.paneSize(windowID: 42, in: PaneFixtures.terminal)
                == PaneSize(windowID: 42, pixelWidth: 390, pixelHeight: 460))
    }
}
```

`state` comes from `ShowRig.steps().1`.

In `ShowGeometryTests`, every existing test keeps its name and expected
value. Only `terminal: t` changes, to `in:` with t's one-pane frame, from
a helper `onePane(in:) throws -> PaneFrame` that requires
`PaneLayout(pane: ShowPane.firstID).frames(in: t).first`. Add:

```swift
@Test("a pane beside another sizes the window to its own content")
func paneBeside() {
    #expect(
        ShowGeometry.paneSize(windowID: 42, in: PaneFixtures.right)
            == PaneSize(windowID: 42, pixelWidth: 400, pixelHeight: 460))
}

@Test("a frame is letterboxed in its own pane's content")
func placementBeside() {
    #expect(
        ShowGeometry.placement(frameWidth: 16, frameHeight: 10, in: PaneFixtures.right)
            == Placement(column: 40, row: 6, columns: 40, rows: 13))
}
```

- [ ] **Step 2: Run them to see them fail**

Run `ShowPaneTests`, then `ShowGeometryTests`. Expected: FAIL to compile
with `cannot find 'ShowPane' in scope` and
`extraneous argument label 'in:'`.

- [ ] **Step 3: Implement it and move the call sites**

Make these changes:
- `startSession` uses `state.paneSize(windowID:in: size)`.
- `showWindow`, `showFollowed` and `redraw` use
  `state.paneSize(windowID:in:)` with `state.terminal` (`size` in
  `redraw`).
- `draw` requires `state.paneFrame(in: state.terminal)`, then calls
  `ShowGeometry.placement(frameWidth:frameHeight:in:)`.
- The three mechanical test edits put the one pane's frame where
  `terminal:` was.

- [ ] **Step 4: Run them to see them pass, with 1.1's tests and the goldens**

Run `ShowPaneTests`, `ShowGeometryTests`, then `SashwireCLITests` and
`SashwireEndToEndTests`. Expected: PASS everywhere, `OnePaneOutputTests`
included.

- [ ] **Step 5: Commit**

```bash
git add Sources/SashwireCLI/ShowPane.swift Sources/SashwireCLI/ShowState.swift \
    Sources/SashwireCLI/ShowGeometry.swift Sources/SashwireCLI/ShowFlow*.swift Tests/SashwireCLITests
git commit -m "refactor: hold the show's pane in a layout"
```

### Task 4: Titles and pickers drawn inside the pane

**Files:**
- Modify: `Sources/SashwireCLI/ShownWindow.swift:78-94` (`titleRow`)
- Modify: `Sources/SashwireCLI/PickerText.swift:84-89` (`screen`).
  Replace it in place, so the file stays at 394 lines or fewer.
- Modify: `Sources/SashwireCLI/ShowPane.swift` (adds `canvas(in:)`)
- Modify (call sites): `ShowFlow.swift:259`, `ShowFlow+Loop.swift:195-197`,
  `ShowFlow+Switch.swift:88-91` and `:345`, `ShowFlow+Follow.swift:60` and
  `:133`, `ShowFlow+Picker.swift:68-81`, `:225` and `:236`. If
  `ShowFlow+Switch.swift` would go past 395 lines, move
  `countNewWindows(in:_:)` into `ShowFlow+Follow.swift`.
- Test: `Tests/SashwireCLITests/ShownWindowTests.swift` (new),
  `Tests/SashwireCLITests/PickerTextTests+Pane.swift` (new),
  `ShowPaneTests.swift`
- Test, mechanical edits: `PickerRig.swift:106`,
  `LaunchListFlowTests.swift:237`, `PickerTextTests.swift:298`, and
  `Tests/SashwireEndToEndTests/PickerEndToEndTests.swift:210` (which builds
  its canvas with `PaneCanvas(cells:in:)`, as `.whole` lives in another
  test target)

**Interfaces:**
- Consumes: `PaneCanvas`, `DrawnCells` and `PaneFixtures` (Task 2);
  `ShowState.paneFrame(in:)` (Task 3).
- Produces:

```swift
func titleRow(on canvas: PaneCanvas) -> String                           // ShownWindow; replaces titleRow(columns:)
static func screen(_ page: PickerPage, on canvas: PaneCanvas) -> String  // PickerText; replaces screen(_:columns:rows:)
func canvas(in terminal: TerminalSize) -> PaneCanvas                     // ShowState: the focused pane's, or one with no cells
```

`titleRow(on:)` is `canvas.row(0, text)`. The text is fitted to
`canvas.columns`: through `WindowTitle.row` as today, or through
`TerminalText.fitted` for the follow notice. `screen(_:on:)` draws
`rowTexts(page, columns: canvas.columns, rows: canvas.rows)` through
`canvas.row`. Keep `TerminalControl.titleRow`, because 1.1's tests use it
as the expected bytes.

In the flow, writes use `state.canvas(in: state.terminal)`, or
`in: size` in `startSession`:
- `showWindow` writes `canvas.clear + shown.titleRow(on: canvas)`.
- `redraw` keeps `FrameDrawing.deleteImages + TerminalControl.clearScreen`
  (it redraws the whole terminal), then writes `titleRow(on:)`.
- Picker pages and `handle(_:terminalRows:)` use `canvas.rows`.

- [ ] **Step 1: Write the failing tests**

```swift
// ShownWindowTests: window 42 as ShowRig.window
@Test("in the one pane the title row is 1.1's")
func titleOnePane() {
    let expected = TerminalControl.drawRow(0, WindowTitle.row(ShowRig.title, extra: 0, columns: 80))
    #expect(shown.titleRow(on: .whole(columns: 80, rows: 24)) == expected)
}

@Test("in the one pane the follow notice is 1.1's")
func noticeOnePane() {
    // shown.follow = .followed(notice: "Safari — B, after A closed", ticks: 0)
    #expect(row == TerminalControl.titleRow("Safari — B, after A closed", columns: 80))
}

// Review Focus 1: the window is AppFixtures.safari(title:) with 30 × "東" + "\u{1B}[2J" + "x".
@Test("a hostile title beside another pane stays in its title row")
func hostileTitleBeside() {
    let row = shown.titleRow(on: PaneCanvas(PaneFixtures.left, in: PaneFixtures.terminal))  // 39 columns
    #expect(DrawnCells(row, in: PaneFixtures.terminal).lie(in: PaneFixtures.left.title))
    #expect(!row.contains("\u{1B}[2J"))
}

@Test("the closed notice beside another pane stays in its title row")
func closedBeside() {
    // shown.follow = .waiting(ticks: 0)
    #expect(DrawnCells(row, in: PaneFixtures.terminal).lie(in: PaneFixtures.left.title))
}

// PickerTextTests+Pane (extension PickerTextTests)
@Test("in the one pane a page draws every row as 1.1 does")
func pageOnePane() {
    let rows = PickerText.rowTexts(page, columns: 80, rows: 24)
    let expected = rows.enumerated().map { TerminalControl.drawRow($0.offset, $0.element) }.joined()
    #expect(PickerText.screen(page, on: .whole(columns: 80, rows: 24)) == expected)
}

@Test("a page beside another pane fills that pane and nothing else")
func pageBeside() {
    let drawn = DrawnCells(PickerText.screen(page, on: right), in: PaneFixtures.terminal)
    #expect(drawn.lie(in: right.cells))
    #expect(drawn.cells.contains(DrawnCells.Cell(column: 79, row: 23)))
}

// Review Focus 1: an app named 20 × "界" + "\u{1B}[31m", in the left pane.
@Test("hostile app names in a narrow pane stay in it")
func hostileNamesBeside() {
    #expect(DrawnCells(screen, in: PaneFixtures.terminal).lie(in: left.cells))
    #expect(!screen.contains("\u{1B}[31m"))
}

// ShowPaneTests
@Test("the one pane's canvas fills the terminal")
func canvasFills() {
    #expect(state.canvas(in: PaneFixtures.terminal) == PaneCanvas.whole(columns: 80, rows: 24))
}
```

- [ ] **Step 2: Run them to see them fail**

Run `ShownWindowTests`, `PickerTextTests` and `ShowPaneTests`. Expected:
FAIL to compile, with an incorrect argument label for `titleRow` and
`screen`, and no member `canvas(in:)`.

- [ ] **Step 3: Implement it and move the call sites and mechanical edits**

- [ ] **Step 4: Run them to see them pass, with 1.1's tests and the goldens**

Run the three suites, then `SashwireCLITests` and `SashwireEndToEndTests`.
Expected: PASS everywhere, `OnePaneOutputTests` included.

- [ ] **Step 5: Commit**

```bash
git add Sources/SashwireCLI Tests
git commit -m "refactor: draw titles and pickers in the pane"
```

### Task 5: Image bands and per-pane deletes

**Files:**
- Create: `Sources/SashwireCLI/ImageBand.swift`
- Test: `Tests/SashwireCLITests/ImageBandTests.swift` and
  `Tests/SashwireCLITests/PaneBoundsFlowTests.swift`
- Modify: `Sources/SashwireCLI/FrameDrawing.swift:5-47` and `:94-110`
  (`firstTileImageID` goes)
- Modify: `Sources/SashwireCLI/ShownWindow.swift:97-116` (`SentFrame`)
- Modify: `Sources/SashwireCLI/ShowPane.swift` (`images`, `clearing(on:)`)
- Modify: `Sources/SashwireCLI/ShowState.swift` (the pane gets `.lowest`)
- Modify: `Sources/SashwireCLI/ShowFlow+Loop.swift:102-150` (`draw`,
  `drawing`)
- Modify: `Sources/SashwireCLI/ShowFlow+Switch.swift:364-371`
  (`leaveWindow`)
- Test: `FrameDrawingTests.swift`. Mechanical edits: calls take
  `band: .lowest, clearing: .all`, and the helper takes a band. The
  `fixedIDs` test keeps only its placement-id expectation; the ids move to
  `ImageBandTests`. Add the new tests below.
- Test: `ShowPaneTests.swift`
- Test, mechanical edits: `ShowFlowLoopTests.swift:29` and `:35`,
  `ShowFlowTileTests.swift:75`,
  `Tests/SashwireEndToEndTests/EndToEndTests.swift:46`, and
  `PickerEndToEndTests.swift:201`

**Interfaces:**
- Consumes: `PaneCanvas`, `DrawnCells` and `PaneFixtures` (Task 2);
  `ShowPane` and `paneFrame(in:)` (Task 3); `canvas(in:)` (Task 4);
  `KittyGraphics.delete(imageID:)` and `deleteAll` (SashwireCore,
  unchanged).
- Produces:

```swift
struct ImageBand: Hashable, Sendable {
    static let size: UInt32 = 65_536
    static let lowest: ImageBand                  // index 0: ids 32 ..< 65 568, as 1.1's tiles
    let index: UInt32
    init?(index: UInt32)                          // nil past 65 534: the band would pass UInt32.max
    var firstID: UInt32 { get }                   // KittyGraphics.probeImageID + 1 + index × size
    func imageID(tile: Int) -> UInt32?            // nil for a tile outside 0 ..< size
    func ids(tiles count: Int) -> Range<UInt32>   // the first `count` ids, count clamped to 0 ... size
}
enum ImageClearing: Equatable, Sendable {
    case all                                      // a=d,d=A: the pane fills the terminal
    case ids(Range<UInt32>)                       // a=d,d=I for each id; nothing for an empty range
    var command: String { get }
}
// FrameDrawing
static func whole(_ frame: Frame, at placement: Placement, band: ImageBand, clearing: ImageClearing) -> Data?
static func tiles(_ tiles: [FrameTile], of frame: Frame, band: ImageBand) -> Data?
// SentFrame
var tileCount: Int { get }                        // TileGrid.tiles(…).count for its frame and placement
// ShowPane
let images: ImageBand
func clearing(on canvas: PaneCanvas) -> ImageClearing
    // .all when canvas.fillsTerminal; else .ids(images.ids(tiles: shown?.sent?.tileCount ?? 0))
```

`whole` and `tiles` return nil, before any tile is encoded, when a tile
has no id in the band.

`draw` passes `state.focusedPane.images` and
`state.focusedPane.clearing(on: state.canvas(in: state.terminal))`,
computed before `shown.sent` changes. `leaveWindow` computes the clearing
before `state.shown = nil` and writes its `command` in place of
`FrameDrawing.deleteImages`. `FrameDrawing.deleteImages` stays for
whole-terminal redraws (resize and help). Update `FrameDrawing`'s doc
comment, which says ids are fixed.

- [ ] **Step 1: Write the failing tests**

```swift
// ImageBandTests
@Test("the lowest band starts just above the probe's id, as 1.1's tiles do")
func lowest() {
    #expect(ImageBand.lowest.firstID == KittyGraphics.probeImageID + 1)
    #expect(ImageBand.lowest.imageID(tile: 5) == 37)
}

@Test("bands follow each other without overlap")
func noOverlap() {
    #expect(ImageBand(index: 1)?.firstID == 65_568)
    #expect(ImageBand.lowest.imageID(tile: 65_535) == 65_567)
}

@Test("a tile outside the band has no id", arguments: [-1, 65_536])
func outside(tile: Int) {
    #expect(ImageBand.lowest.imageID(tile: tile) == nil)
}

// Review Focus 3.
@Test("the last band ends within UInt32, and there is none past it")
func lastBand() {
    #expect(ImageBand(index: 65_534)?.imageID(tile: 65_535) == 4_294_901_791)
    #expect(ImageBand(index: 65_535) == nil)
}

@Test("a band's ids for a number of tiles stay in the band")
func ids() {
    #expect(ImageBand.lowest.ids(tiles: 3) == 32..<35)
    #expect(ImageBand.lowest.ids(tiles: 0).isEmpty)
    #expect(ImageBand.lowest.ids(tiles: -2).isEmpty)
    #expect(ImageBand.lowest.ids(tiles: 70_000) == 32..<65_568)
}

@Test("clearing every image is 1.1's delete all")
func clearAll() {
    #expect(ImageClearing.all.command == KittyGraphics.deleteAll)
}

@Test("clearing ids deletes each by id, and nothing for none")
func clearIDs() {
    #expect(ImageClearing.ids(32..<35).command == [32, 33, 34].map(KittyGraphics.delete(imageID:)).joined())
    #expect(ImageClearing.ids(32..<32).command == "")
}

// FrameDrawingTests; band is ImageBand(index: 1), required
@Test("a whole frame in another band deletes only the ids it is given, then draws with its band's ids")
func wholeInBand() {
    // expected: beginUpdate + ImageClearing.ids(band.ids(tiles: 6)).command + each tile with id
    // 65_568 + index + endUpdate
    #expect(FrameDrawing.whole(frame, at: Self.placement, band: band, clearing: .ids(band.ids(tiles: 6))) == expected)
}

@Test("changed tiles in another band replace that band's images")
func tilesInBand() {
    #expect(FrameDrawing.tiles([Self.tiles[3]], of: frame, band: band) == beginUpdate + tile 3 as id 65_571 + endUpdate)
}

// Review Focus 3: 257 × 256 pixels over 2 056 × 1 024 cells is 65 792 one-pixel tiles.
@Test("a frame with more tiles than its band isn't drawn")
func pastBand() {
    let placement = Placement(column: 0, row: 0, columns: 2_056, rows: 1_024)
    #expect(FrameDrawing.whole(big, at: placement, band: .lowest, clearing: .all) == nil)
}

@Test("a whole frame beside another pane draws and deletes only inside it")
func wholeBeside() {
    // Self.frame() at Placement(column: 40, row: 6, columns: 40, rows: 13): 20 tiles
    let drawn = DrawnCells(bytes, in: PaneFixtures.terminal)
    #expect(drawn.lie(in: PaneFixtures.right.content))
    #expect(!drawn.deletesEveryImage)
    #expect(drawn.deletedIDs == Array(band.ids(tiles: 20)))
}

// ShowPaneTests
@Test("a session's pane draws with the lowest band")
func lowestBand() {
    #expect(state.focusedPane.images == .lowest)
}

@Test("a pane filling the terminal clears every image, as 1.1 does")
func clearsAll() {
    #expect(pane.clearing(on: .whole(columns: 80, rows: 24)) == .all)
}

@Test("a pane beside another clears the ids of the frame it drew last")
func clearsOwnIDs() {
    // ShowPane(id: PaneID(2), images: band 1), its window's sent frame Loop.frame(1) at
    // Placement(column: 40, row: 6, columns: 40, rows: 13)
    #expect(pane.clearing(on: right) == .ids(65_568..<65_588))
}

@Test("a pane beside another that drew nothing deletes nothing")
func clearsNothing() {
    #expect(pane.clearing(on: right).command == "")
}
```

```swift
// PaneBoundsFlowTests. The test splits the layout right and focuses pane 1,
// a state no run reaches until increment 3.
@Suite("Pane bounds in the flow", .timeLimit(.minutes(1)))
struct PaneBoundsFlowTests {
    @Test("in a pane beside another, frames, back to the picker and the window again stay in it")
    func staysInPane() async throws {
        // PickerRig.steps(in: terminal); split state.layout; await HelpTests.showing(state,
        // origin: .picker, frame: nil). Post Loop.frame(1), then Loop.frame(2) (every tile
        // changed, so drawn as tiles), each followed by HelpTests.loopUntilIdle(flow, &state)
        // and flow.output.idle(). try await flow.pickAnother(&state). Post
        // .server(.listReply(PickerFlowTests.apps)) and the input "\r", then loop until idle.
        // ShowFlowTileTests' helpers are private: write the few lines here.
        let drawn = DrawnCells(terminal.written.reduce(Data(), +), in: PickerRig.fullTerminal)
        #expect(drawn.lie(in: CellRect(column: 0, row: 0, columns: 39, rows: 24)))
        #expect(!drawn.deletesEveryImage)
        // frame 1 is 15 tiles at Placement(column: 0, row: 6, columns: 39, rows: 12),
        // deleted once, on leaving
        #expect(drawn.deletedIDs == Array(32..<47))
        #expect(state.shown?.window == ShowRig.window)
    }
}
```

- [ ] **Step 2: Run them to see them fail**

Run `ImageBandTests`, `FrameDrawingTests`, `ShowPaneTests` and
`PaneBoundsFlowTests`. Expected: FAIL to compile with
`cannot find 'ImageBand' in scope` and `extra arguments 'band', 'clearing'`.

- [ ] **Step 3: Implement it as the Interfaces block says, and move the call sites and mechanical edits**

- [ ] **Step 4: Run them to see them pass, with 1.1's tests and the goldens**

Run the four suites, then `SashwireCLITests` and `SashwireEndToEndTests`.
Expected: PASS everywhere, `OnePaneOutputTests` included.

- [ ] **Step 5: Commit**

```bash
git add Sources/SashwireCLI Tests
git commit -m "refactor: give each pane its own image ids"
```

### Task 6: A frame slot per window

**Files:**
- Create: `Sources/SashwireCLI/FrameSlots.swift`. The inbox's
  `FrameFilter`, `StampedFrame`, `FrameNumber`, pending frame and
  `countSkipped` (`ShowInbox.swift:129-169`, `:180-184` and `:340-352`)
  move here, so `ShowInbox.swift` shrinks before it changes.
- Modify: `Sources/SashwireCLI/ShowInbox.swift:89-121` (doc), `:218-249`
  (`post`), `:292-300` (`showFrames`) and `:326-338` (`takeReady`);
  `InboxCounts` docs at `:71-80`.
- Modify (call sites): `ShowFlow.swift:261`, `ShowFlow+Picker.swift:48`,
  `ShowFlow+Switch.swift:84` and `:368`, `ShowFlow+Follow.swift:58`.
  Use `[windowID]` where a window is shown and `[]` where none is.
- Test: `Tests/SashwireCLITests/ShowInboxWindowTests.swift` (new suite,
  with its own frame helper)
- Test, mechanical edits: `ShowInboxTests.swift` (`showFrames(of: 42)`
  becomes `[42]`, `nil` becomes `[]`), `HelpTests.swift:211`,
  `PickerSwitchTests.swift:166`, `PickerSwitchTests+FirstFrame.swift:227`

**Interfaces:**
- Consumes: nothing from earlier tasks.
- Produces:

```swift
// ShowInbox: replaces showFrames(of: UInt32?)
func showFrames(of windowIDs: Set<UInt32>)
public var counts: InboxCounts { get }            // now read from the slots

/// The frames the inbox keeps: which windows' frames it keeps, and the newest
/// frame of each, waiting in the order their slots were filled.
struct FrameSlots {
    private(set) var counts: InboxCounts
    var isEmpty: Bool { get }
    mutating func keep(only windowIDs: Set<UInt32>)          // drops other windows' frames and forgets their numbers
    mutating func admit(_ frame: Frame) -> Bool              // kept? if so, counts the numbers its window skipped
    mutating func store(_ frame: Frame, postedAt: Duration)  // into its window's slot; a replaced frame counts
    mutating func takeFirst() -> (frame: Frame, postedAt: Duration)?
    mutating func removeAll()
}
```

Until the first `keep(only:)`, every window's frames are kept, as now. A
frame handed straight to a waiting `next()` is still admitted, and so
counted, as now.

- [ ] **Step 1: Write the failing tests**

Here `f(n, w)` is the frame event with sequence number n of window w.

```swift
@Suite("Show inbox: windows", .timeLimit(.minutes(1)))
struct ShowInboxWindowTests {
    @Test("frames of two shown windows are both kept")
    func bothKept() async {
        // showFrames(of: [41, 42]); post f(1, 41), f(2, 42)
        #expect(await inbox.next() == f(1, 41))
        #expect(await inbox.next() == f(2, 42))
        #expect(await inbox.counts.replaced == 0)
    }

    @Test("a window's newer frame replaces only its own, keeping its slot's place")
    func replacesOwn() async {
        // post f(1, 42), f(2, 41), f(3, 42)
        #expect(await inbox.next() == f(3, 42))
        #expect(await inbox.next() == f(2, 41))
        #expect(await inbox.counts.replaced == 1)
    }

    @Test("other events still come before every waiting frame")
    func eventsFirst() async {
        // post f(1, 41), quit, f(2, 42); next() three times
        #expect(taken == [quit, f(1, 41), f(2, 42)])
    }

    @Test("leaving one of two windows drops only its waiting frame")
    func leaveOne() async {
        // post f(1, 41), f(2, 42); showFrames(of: [42])
        #expect(await inbox.next() == f(2, 42))
        // post f(5, 42): had 41's frame still been waiting, it would come first
        #expect(await inbox.next() == f(5, 42))
    }

    @Test("each window counts the numbers it skipped")
    func perWindowGaps() async {
        // showFrames(of: [42, 43]); post and take 42:1, 43:1, 42:3, 43:4
        #expect(await inbox.counts.skippedByApp == 3)
    }

    // Review Focus 5.
    @Test("a window shown again counts from its new frames, its late ones dropped")
    func shownAgain() async {
        // showFrames(of: [42]); take 42:1, 42:3; showFrames(of: []); post 42:4;
        // showFrames(of: [42]); post 42:6
        #expect(await inbox.next() == f(6, 42))
        #expect(await inbox.counts.skippedByApp == 1)
        #expect(await inbox.counts.replaced == 0)
    }

    @Test("while frames are held, each window's newest waits, and all come out on release")
    func held() async {
        // holdFrames(); post f(1, 41), f(2, 42), f(3, 41); releaseFrames()
        #expect(await inbox.next() == f(3, 41))
        #expect(await inbox.next() == f(2, 42))
    }
}
```

- [ ] **Step 2: Run them to see them fail**

Run `ShowInboxWindowTests`. Expected: FAIL to compile with
`cannot convert value of type 'Set<UInt32>' to expected argument type 'UInt32?'`.

- [ ] **Step 3: Extract `FrameSlots`, then change it and the call sites**

`ShowInbox.swift` must end up at 340 lines or fewer. Update the docs of
`ShowInbox` and `InboxCounts.skippedByApp` to say: one slot per window,
gaps counted per window, and a window no longer shown forgotten.

- [ ] **Step 4: Run them to see them pass, with 1.1's tests and the goldens**

Run `ShowInboxWindowTests`, `ShowInboxTests`, `ShowInboxHoldTests`, then
`SashwireCLITests`. Expected: PASS everywhere.

- [ ] **Step 5: Commit**

```bash
git add Sources/SashwireCLI Tests
git commit -m "refactor: keep a frame slot per window"
```

### Task 7: One waiting resize per window

**Files:**
- Modify: `Sources/SashwireCLI/LinkSender.swift:11-26` (doc), `:100-120`
  (`queue`) and `:169-176` (`isResize`)
- Test: `Tests/SashwireCLITests/LinkSenderTests.swift` (its `resize`
  helper gains `window: UInt32 = 42`)

**Interfaces:**
- Consumes: nothing from earlier tasks.
- Produces: no new API. `queue(_:)` keeps one waiting resize per window
  id. A new resize replaces its window's waiting one when no `show` or
  `hide` of that window waits after it; otherwise it joins the end. A
  resize still goes in when the queue is full.

- [ ] **Step 1: Write the failing tests**

Each test starts as `waitingResizeReplaced` does: `sender(.heldAfter(0))`,
queue `message(0)`, and wait until that send is attempted. It then
queues its messages, requires the waiting count (so today's code fails
at once instead of waiting for sends that never come), calls
`fake.releaseSends()`, and waits for `waitForSent { $0.count == n }`.

```swift
@Test("resizes of two windows both wait, and go in the order queued")
func twoWindows() async throws {
    // queue resize(100, window: 41), resize(200, window: 42)
    try #require(await sender.waitingCount == 2)
    #expect(fake.sent == [Self.message(0), Self.resize(100, window: 41), Self.resize(200, window: 42)])
}

@Test("a newer resize replaces only its own window's waiting one")
func replacesOwn() async throws {
    // queue resize(100, window: 41), resize(200, window: 42), resize(300, window: 41)
    try #require(await sender.waitingCount == 2)
    #expect(fake.sent == [Self.message(0), Self.resize(300, window: 41), Self.resize(200, window: 42)])
}

// Review Focus 4.
@Test("a resize never goes ahead of its window's hide or show queued before it")
func behindShowAndHide() async throws {
    // queue resize(100), .hide(windowID: 42), .show(PaneSize(windowID: 42, pixelWidth: 150,
    // pixelHeight: 460)), resize(200)
    try #require(await sender.waitingCount == 4)
    #expect(
        fake.sent == [
            Self.message(0), Self.resize(100), .hide(windowID: 42),
            .show(PaneSize(windowID: 42, pixelWidth: 150, pixelHeight: 460)), Self.resize(200),
        ])
}
```

- [ ] **Step 2: Run them to see them fail**

Run `LinkSenderTests`. Expected: three failures at the `#require`, with
`waitingCount → 1` for the first two and `→ 3` for the third: today one
waiting resize replaces any other.

- [ ] **Step 3: Implement it in `queue(_:)`, and update the type's doc and diagram**

- [ ] **Step 4: Run them to see them pass**

Run `LinkSenderTests`, then `SashwireCLITests`. Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/SashwireCLI/LinkSender.swift Tests/SashwireCLITests/LinkSenderTests.swift
git commit -m "refactor: keep one waiting resize per window"
```

## Finish

- [ ] Run `scripts/test.sh`. Expected: both test runs pass; under
  `Line coverage (minimum 95%):` every module reads `ok`; and the script
  tests end with `OK`.
- [ ] Run `swift format lint --strict --recursive Package.swift Sources Tests`.
  Expected: no output.
- [ ] Run `wc -l Sources/SashwireCLI/*.swift | sort -n | tail -5`.
  Expected: no file over 400.
- [ ] Run `git log --oneline main.. -- Tests/SashwireCLITests/OnePaneOutputTests.swift`.
  Expected: one line, Task 1's `test: pin one pane's terminal output`;
  no later task touched the goldens.
- [ ] Run `python3 -I -m unittest discover -s scripts -p 'test_public_tree.py'`.
  Expected: `OK`.

## By hand (owner): does delete by id delete only the named image?

This is not a code task. The spec asks for it in this increment so that
increment 3 knows where `a=d,d=I` can be trusted. Run it in Ghostty,
Kitty, WezTerm and iTerm2 3.7.9 or later, each in a plain shell window
(not inside tmux), by pasting this into the prompt:

```sh
printf '\033[2J\033[H1. A red square (image 32) and a green one (image 33)?\n'
printf '\033[3;1H\033_Ga=T,f=24,s=2,v=2,i=32,p=1,c=10,r=5,C=1,q=2;/wAA/wAA/wAA/wAA\033\\'
printf '\033[3;14H\033_Ga=T,f=24,s=2,v=2,i=33,p=1,c=10,r=5,C=1,q=2;AP8AAP8AAP8AAP8A\033\\'
printf '\033[9;1HReturn deletes image 32 by id. '; read -r answer
printf '\033[?2026h\033_Ga=d,d=I,i=32,q=2\033\\\033[?2026l'
printf '\033[10;1H2. Red gone, green and this text still there? Return cleans up. '
read -r answer
printf '\033_Ga=d,d=A,q=2\033\\\033[2J\033[H'
```

Both images share placement id 1, as Sashwire's tiles do, and the delete
is sent inside synchronized output, as Sashwire sends it.

- **Step 1:** you should see two solid squares side by side, each 10
  cells wide and 5 rows high: red on the left, green on the right. If
  there are none, the terminal isn't showing Kitty graphics. In WezTerm,
  set `config.enable_kitty_graphics = true` and run it again.
- **Step 2:** after Return, only the red square should be gone; the green
  square and all the text stay. The terminal fails the check if the green
  square goes too (it deleted more than it was asked to) or if the red
  square stays (it ignored the command).

Tell the executor each terminal's name, version and what step 2 showed.
The executor records the results as a table in
`docs/research/2026-12-11-delete-by-id.md` and commits it with
`docs: record delete by id checks`. If any terminal fails, increment 3's
plan decides how the CLI knows to redraw the whole terminal there (spec,
Constraints).

## Left for increment 3

The whole-branch review of increment 1 found these. None changes a
one-pane run; each matters once splits are on.

- Route frames by window id, not to `state.shown` (the focused pane) as
  `.frame` does, and the server messages routed by `state.shown == nil` too.
- showWindow, startSession, leaveWindow, startPicker and waitForNewWindow
  pass `showFrames(of:)` one window; pass every pane's shown window.
- Whole-terminal steps (openHelp, redraw, drawContent, closing help)
  delete every image but reset or redraw only the focused pane.
- `clearing(on:)` reads on-screen ids from `sent`, the diff base; track them
  apart before any per-pane refit clears it. First make the test reader
  record placed ids: today it doesn't.
- Panes are one `focusedPane` with focus in `layout.focused` and its `id`:
  key panes by `PaneID`, keep one focus, take the lowest free `ImageBand`.
- The delete-by-id hand check decides where `a=d,d=I` can be trusted.
- Width disagreements (Hangul jamo U+1160–U+11FF, ambiguous width drawn wide)
  spill into the neighbour beside a pane; no test pins what dropping
  leading joiners keeps.
- Picker clicks read terminal rows as pane rows (`lineIndex(atScreenRow:)`).
- Space-padded rows and one `a=d,d=I` per tile cost bytes; count them in
  the 20 Mbit/s budget.
- Split `DrawnCells.swift` (395 lines), `PickerText.swift` (389) and
  `ShowFlow+Switch.swift` (371) before adding to them.
- A pane beside another that leaves before drawing writes an empty
  string; skip the write.
