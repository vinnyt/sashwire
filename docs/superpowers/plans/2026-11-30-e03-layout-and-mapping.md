# Pane layout and coordinate mapping Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give CasementCore (1) a pane layout — split right/below, close, focus by direction, cell and pixel rectangles with a one-row title per pane — and (2) the coordinate mapping from a terminal mouse position to the shared window's frame pixels and on to global screen points.

**Architecture:** Two independent folders in `Sources/CasementCore`: `Layout/` (a value-type split tree) and `Geometry/` (pure mapping functions plus small `Point`/`Size`/`Rect` value types). Each task is its own ticket and pull request, built in its own worktree; they share no files.

**Tech Stack:** Swift 6.2 tools, Swift 6 language mode, no Foundation needed, Swift Testing.

**Spec:** `docs/superpowers/specs/2026-11-30-casement-design.md` (sections "Input" → Mouse, "Window sizing", "Terminal UX", "Left to the builder": layout structure, pane limits). Tickets: CAS E03-05 (Vikunja 1413), E03-07 (Vikunja 1415).

## Global Constraints

- Swift 6 language mode, strict concurrency, `.treatAllWarnings(as: .error)`; macOS 15 minimum. No third-party dependencies.
- Swift Testing only (`@Suite`, `@Test("plain-English behaviour")`, `#expect`, `#require`); never XCTest.
- swift-format strict: line length 100, 4-space indent, no force unwrap / force try / implicitly unwrapped optionals, every public declaration has a `///` doc comment.
- SwiftLint strict: cyclomatic complexity ≤ 10, function body ≤ 50 lines.
- Coverage ≥ 95% lines for `CasementCore`. Full runs: `scripts/test.sh`. Focused runs: `env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" LANG=en_US.UTF-8 swift test --filter <Suite>` — never run SwiftPM with the full shell environment. Never `--no-verify`.
- Named constants for every limit; enums instead of boolean parameters; early returns; braces always.
- CasementCore has no GUI, capture or input APIs.
- Conventional Commits, signed commits. One PR per ticket: Task 1 → `feat/e03-05-pane-layout`, Task 2 → `feat/e03-07-coordinate-mapping`.

## Review Focus

1. A terminal resized so small that panes fall below the minimum: expected every affected frame reports `isUsable == false` and no rectangle has a negative size (Task 1, `shrinkMarksUnusable`).
2. Any sequence of splits and closes at an odd terminal size: expected panes, title rows and dividers tile the terminal exactly — no gap, no overlap (Task 1, `tilesExactly`).
3. A click on the letterbox bars or the title row: expected to map to nothing, never to a clamped edge point (Task 2, `outsidePictureIsNil`).
4. A window on a display left of or above the main display (negative global origin): expected the screen point is negative too, not clamped (Task 2, `negativeOrigin`).
5. Zero or non-finite inputs (cell size 0 from an SSH PTY, backing scale 0, NaN): expected no crash and no non-finite output (Task 1 `zeroCellSize`, Task 2 `degenerateInputs`).

---

## Decisions (left to the builder by the spec, settled here)

- No outer border. Each pane is a one-row title on top of its content. Side-by-side panes are separated by a one-column divider; stacked panes need none (the lower title row separates them).
- Splits are always even: the first child gets `floor(available / 2)`, the second the rest (`available` excludes the divider column for side-by-side splits). No per-split resizing in v1.
- Split and close act on the focused pane. A split focuses the new pane (it opens with the picker). Closing focuses the first pane, in reading order, of the closed pane's sibling subtree. Closing the last pane reports `.lastPane` and changes nothing; the CLI then quits.
- Minimum usable pane: `PaneLimits.minColumns = 10`, `PaneLimits.minRows = 3` (title + 2 content rows). A split that would make either pane smaller is refused (`.tooSmall`). A terminal resize never removes panes; undersized panes report `isUsable = false`.
- Focus by direction picks, among panes that touch the focused pane's edge on that side, the one with the most overlap along the other axis; ties go to the topmost/leftmost. At an edge, focus stays. `o` cycles in reading order (depth-first, first child first). With 0-size panes, the split tree decides which pane lies on which side; geometry only ranks the candidates.
- Mouse coordinates on the wire are in the shared window's **frame pixels** (top-left origin). The CLI maps terminal pixels → frame pixels; the app maps frame pixels → global points with the window's backing scale and origin. (The wire `MouseEvent.x/y` docs say so — see the wire plan's Task 5.)
- Terminal pixel coordinates passed in are 0-based from the terminal's top-left; the input parser (E03-04) normalises whatever the terminal reports.

---

### Task 1: Pane layout (E03-05)

**Files:**
- Create: `Sources/CasementCore/Layout/PaneLayout.swift` (tree, mutations, focus), `Sources/CasementCore/Layout/LayoutTypes.swift` (`PaneID`, `TerminalSize`, `CellRect`, `PaneFrame`, `SplitAxis`, `Direction`, results, `PaneLimits`)
- Test: `Tests/CasementCoreTests/Layout/PaneLayoutTests.swift`
- Commit this plan file too: `docs/superpowers/plans/2026-11-30-e03-layout-and-mapping.md`

**Interfaces:**
- Produces (all `public`, `Equatable, Sendable`, documented):
  - `struct PaneID: Hashable, Sendable { let rawValue: UInt32; init(_ rawValue: UInt32) }`
  - `struct TerminalSize { columns: Int; rows: Int; cellWidth: Int; cellHeight: Int }` (cell size in pixels)
  - `struct CellRect { column: Int; row: Int; columns: Int; rows: Int }`
  - `struct PaneFrame { id: PaneID; title: CellRect; content: CellRect; contentPixels: PixelBox; isUsable: Bool }` where `struct PixelBox { x: Int; y: Int; width: Int; height: Int }` is in terminal pixels (cells × cell size)
  - `enum SplitAxis { case right, below }`, `enum Direction { case left, right, up, down }`
  - `enum SplitResult { case split, tooSmall, duplicateID }`, `enum CloseResult { case closed(focus: PaneID), lastPane }`
  - `enum PaneLimits { static let minColumns = 10; static let minRows = 3 }`
  - `struct PaneLayout` with `init(pane: PaneID)`, `private(set) var focused: PaneID`, `var panes: [PaneID]` (reading order), `mutating func split(_ axis: SplitAxis, newPane: PaneID, in terminal: TerminalSize) -> SplitResult`, `mutating func closeFocused() -> CloseResult`, `mutating func moveFocus(_ direction: Direction, in terminal: TerminalSize)`, `mutating func focusNext()`, `mutating func focus(_ pane: PaneID) -> Bool` (false if unknown), `func pane(atColumn column: Int, row: Int, in terminal: TerminalSize) -> PaneID?` (title or content cell), `func frames(in terminal: TerminalSize) -> [PaneFrame]` (reading order), `func dividers(in terminal: TerminalSize) -> [CellRect]`

- [ ] **Step 1: Write the failing tests** (terminal `t = TerminalSize(columns: 80, rows: 24, cellWidth: 10, cellHeight: 20)` unless stated)

```swift
@Test("one pane fills the terminal under a title row")
func singlePane() {
    let frames = PaneLayout(pane: PaneID(1)).frames(in: t)
    #expect(frames == [PaneFrame(id: PaneID(1),
        title: CellRect(column: 0, row: 0, columns: 80, rows: 1),
        content: CellRect(column: 0, row: 1, columns: 80, rows: 23),
        contentPixels: PixelBox(x: 0, y: 20, width: 800, height: 460), isUsable: true)])
}
```
- `splitRight` — after `split(.right, newPane: PaneID(2), in: t)` == `.split`: pane 1 content columns 0..<39 (39 wide), divider `CellRect(column: 39, row: 0, columns: 1, rows: 24)`, pane 2 column 40, 40 wide; `focused == PaneID(2)`.
- `splitBelow` — pane 1 rows 0..<12 (title row 0, content rows 1–11), pane 2 title row 12, content rows 13–23; no dividers.
- `tilesExactly` — for sizes (80, 24), (81, 25), (23, 11) and a fixed sequence of splits on alternating axes (refused ones skipped), every cell is covered exactly once by a title, content or divider rect.
- `splitTooSmall` — on `TerminalSize(columns: 20, rows: 24, …)`, `split(.right…)` == `.tooSmall` (two panes would be 9 and 10 columns) and the layout is unchanged; `split(.below…)` on 5 rows == `.tooSmall`.
- `duplicateIDRefused` — splitting with an existing id == `.duplicateID`, layout unchanged.
- `closeLastPane` — single pane: `closeFocused() == .lastPane`, layout unchanged.
- `closeMiddlePane` — panes 1 | 2 | 3 (split right from 1 → 2, focus 1, split right → 3 so order is 1, 3, 2 — assert `panes` order explicitly), focus the middle one, close: sibling takes the space, frames tile exactly, focus is the reported pane.
- `focusByDirection` — 2×2 grid built from splits; right/left/up/down move between the expected neighbours; at each edge focus stays.
- `focusPrefersMostOverlap` — on 80×25: split right (A | B), then split B below (B 12 rows, C 13 rows); focus A, `moveFocus(.right)` lands on C (more overlap). Same on 80×24 (12/12 tie): lands on B (topmost).
- `focusNextCycles` — `focusNext()` visits panes in reading order and wraps.
- `focusByClick` — `pane(atColumn:row:in:)` returns the pane for a title cell and a content cell, `nil` for a divider cell and outside the terminal; `focus(PaneID(99)) == false`.
- `shrinkMarksUnusable` — split right on 80×24, then `frames(in: TerminalSize(columns: 15, rows: 24, …))`: both frames `isUsable == false`, every width/height ≥ 0.
- `zeroCellSize` — `cellWidth: 0, cellHeight: 0`: frames have `contentPixels` of zero size and cell rects unchanged; no crash.
- `emptyTerminal` — `columns: 0, rows: 0`: frames exist, all sizes 0, `isUsable == false`.

- [ ] **Step 2: Run to verify failure** — focused run → "cannot find 'PaneLayout' in scope".
- [ ] **Step 3: Implement** — `indirect enum Node { case pane(PaneID); case split(SplitAxis, Node, Node) }`; frames by recursive subdivision of a `CellRect` per the Decisions; clamp every size at 0.
- [ ] **Step 4: Run to verify pass**, then `scripts/test.sh` → green, coverage ≥ 95%.
- [ ] **Step 5: Commit** — `feat: lay out panes with splits and focus` (include this plan file in the branch).

### Task 2: Coordinate mapping (E03-07)

**Files:**
- Create: `Sources/CasementCore/Geometry/Geometry.swift` (`Point`, `Size`, `Rect`), `Sources/CasementCore/Geometry/CoordinateMapping.swift`
- Test: `Tests/CasementCoreTests/Geometry/CoordinateMappingTests.swift`

**Interfaces:**
- Produces (all `public`, `Equatable, Sendable`, documented):
  - `struct Point { x: Double; y: Double }`, `struct Size { width: Double; height: Double }`, `struct Rect { origin: Point; size: Size }`
  - `struct WindowPlacement { origin: Point; backingScale: Double }` — window's top-left in global display points (Quartz: origin at the main display's top-left, y down; other displays may be negative)
  - `enum CoordinateMapping` with:
    - `static func letterbox(_ picture: Size, in area: Rect) -> Rect` — aspect-fit, centred; zero/non-finite input → a zero-size rect at `area.origin`
    - `static func framePixel(at point: Point, picture: Rect, frameSize: Size) -> Point?` — terminal pixel → frame pixel; `nil` outside `[minX, maxX) × [minY, maxY)` or for degenerate input
    - `static func screenPoint(framePixel: Point, window: WindowPlacement) -> Point?` — `origin + framePixel / backingScale`; `nil` if scale ≤ 0 or non-finite

- [ ] **Step 1: Write the failing tests**

```swift
@Test("letterbox fits a wide picture with bars above and below")
func letterboxWide() {
    let r = CoordinateMapping.letterbox(Size(width: 200, height: 100),
        in: Rect(origin: Point(x: 0, y: 0), size: Size(width: 100, height: 100)))
    #expect(r == Rect(origin: Point(x: 0, y: 25), size: Size(width: 100, height: 50)))
}
```
- `letterboxTall` — 100×200 into 100×100 at origin (10, 20) → origin (35, 20), size 50×100.
- `letterboxExact` — same aspect → the whole area.
- `framePixelScales` — picture rect origin (100, 40) size 400×300, frame 800×600: point (300, 190) → (400, 300).
- `outsidePictureIsNil` — points on the left bar, the right edge `x == maxX`, and above `minY` → `nil`; `x == minX` → 0.
- `screenOneX` — frame pixel (10, 20), placement origin (100, 200) scale 1 → (110, 220).
- `screenTwoX` — same with scale 2 → (105, 210).
- `negativeOrigin` — origin (-1440, -900), scale 2, frame pixel (100, 100) → (-1390, -850).
- `endToEnd` — 2× window 400×300 points (frame 800×600) letterboxed into a 1000×600 pane at terminal pixel origin (0, 20): a click at the picture's centre maps to the window's centre in global points.
- `degenerateInputs` — scale 0 and NaN → `nil`; frame size 0 → `nil`; picture size 0 → `nil`; `letterbox` of a 0×0 picture → zero-size rect, all values finite.

- [ ] **Step 2: Run to verify failure** — focused run → missing types.
- [ ] **Step 3: Implement** — straightforward arithmetic; guard every division.
- [ ] **Step 4: Run to verify pass**, then `scripts/test.sh` → green, coverage ≥ 95%.
- [ ] **Step 5: Commit** — `feat: map terminal clicks to window and screen`.
