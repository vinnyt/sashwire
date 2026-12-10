# Tile diffing Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** A change in the shown window sends only the tiles that changed
(CAS-15).

**Architecture:** The placement is cut into tiles of whole cells, each
mapped to an exact pixel rect of the frame; tiles that differ from the last
frame sent are drawn as their own Kitty images with fixed ids, in one
synchronized-output block. See the spec.

**Tech Stack:** Swift 6, Swift Testing, SwiftPM, Accelerate (vImage).

**Spec:** `docs/superpowers/specs/2026-12-06-tile-diffing-design.md`

## Global Constraints

- TDD with Swift Testing; tests run scrubbed (`scripts/test.sh`, or
  `env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" LANG="${LANG:-en_US.UTF-8}" swift test --filter <Suite>`).
- Warnings are errors; swift-format `--strict` and SwiftLint run in the build.
- Coverage gate: 95 % per gated module.
- No pointer code outside the design's listed exceptions; compare pixels
  with `Data` slice equality.
- Never log pixels or keys. Original code only (AGENTS.md).
- Builds on CAS-81 (`FrameOutput`): rebase onto main once it merges,
  before Task 5.

## Review Focus

1. A frame whose size or placement changed, or the first after a redraw,
   is sent whole, never diffed against a stale frame.
2. Tiles at the right and bottom edges, cut short, cover their pixels
   exactly; no pixel is drawn twice or missed, at scales above and below 1.
3. Frames whose `bytesPerRow` differ (padding) compare only pixels.
4. An unchanged frame writes nothing and isn't counted as drawn, yet the
   next changed frame is diffed against the last frame actually sent.
5. Leaving, resizing and the help remove every tile image, not just two.

---

### Task 1: Convert a tile's pixels

**Files:** `Sources/SashwireCore/Kitty/PixelConversion.swift`, its tests.

`PixelConversion.rgb` accepts bytes whose last row holds only its `width`
pixels: it requires `(height - 1) × bytesPerRow + width × 4` bytes, not
`height × bytesPerRow`.

Test: a 2 × 2 tile cut from column 1 of a 3 × 2 frame (slice from byte 4 to
the end, 20 bytes) converts to its 4 pixels; one byte fewer is `nil`.

### Task 2: Tile grid

**Files:** `Sources/SashwireCLI/TileGrid.swift`, tests.

**Produces:** `struct FrameTile: Equatable, Sendable { index: Int; cells:
Placement; x, y, width, height: Int }` (pixels of the frame; named so
as not to clash with `PaneLayout`'s private `Tile`);
`enum TileGrid { static let tileColumns = 8; static let tileRows = 4;
static func tiles(frameWidth:frameHeight:placement:) -> [FrameTile] }`.

Cell column c starts at pixel `c × W / C`; row r at `r × H / R`. Tiles
row-major; the last column/row of tiles cut short; an axis with fewer
pixels than tiles on it gets one tile.

Tests:
- 16 × 10 cells over a 160 × 100 frame: 2 × 3 tiles, edges at cell
  multiples, the bottom row 2 cells high;
- tiles partition the frame (every pixel once) for frames of 1600 × 1000,
  1597 × 999 and 300 × 200 over 160 × 48 cells;
- a frame 1 pixel wide gets one tile column;
- indexes are row-major from 0 and cells are absolute (placement offset).

### Task 3: Tile diff

**Files:** `Sources/SashwireCLI/TileDiff.swift`, tests.

**Produces:** `enum TileDiff { static func changed(_ tiles: [FrameTile], in
frame: Frame, since last: Frame?) -> [FrameTile] }`. `last` nil → every tile.
Rows equal over the whole width are skipped before tiles are compared.

Tests: unchanged → none; one pixel → its tile only, in the middle and in
the cut-short corner tile; different padding, same pixels → none; nil →
all.

### Task 4: Terminal commands

**Files:** `KittyGraphics.swift`, `TerminalControl.swift`, their tests.

**Produces:** `KittyGraphics.deleteAll` (`a=d,d=A,q=2`);
`TerminalControl.beginUpdate` / `endUpdate` (`CSI ? 2026 h` / `l`);
`TerminalControl.leaveSession` without an image id (deletes all images).

### Task 5: Draw tiles in the show

**Files:** `FrameDrawing.swift`, `ShowFlow+Loop.swift`, `ShowState.swift`
(`ShownWindow`), tests (`ShowFlowLoopTests.drawing` and its callers).

- `FrameDrawing.bytes(for:tiles:)` (name to the builder): for each tile,
  cursor to its top-left cell, transmit and place as image
  `firstTileImageID + index`, placement 1, over its cells; the whole in
  one begin/end update. `deleteImages` and `endSession` delete all images.
- `ShownWindow` keeps the last frame handed to `FrameOutput` and its
  placement, replacing `shownImage`; redraw forgets them.
- `draw`: tiles for the placement; changed since the last frame if size
  and placement match, else all; none → nothing written, not counted.

Tests: second identical frame writes nothing; one changed pixel sends one
tile at its cells; a resize sends every tile; the help closing sends every
tile; leaving deletes all images.
