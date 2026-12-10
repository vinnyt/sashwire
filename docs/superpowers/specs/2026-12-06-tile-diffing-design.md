# Tile diffing (CAS-15) — design

Part of CAS-80. Goal (owner, 2026-12-06): beat krd, measured on the
owner's Wi-Fi with the timing log as the scoreboard.

## Why

Every frame is sent whole. Typing one character in a 1600 × 960 pane
resends the whole window: tens to hundreds of KB, zlib-compressed and
base64-encoded, over SSH. krd, measured: one character 541 B, a line of
text 8.1 KB, a full text repaint 88 KB, a still screen nothing. Bytes
over the link are the biggest cost we know of, and they also delay input
(CAS-81 lets keys through, but the picture still lags behind them).

## Goals

- A change sends only the parts of the window that changed.
- A still window sends nothing (already true since CAS-83: the app sends
  no frame when nothing changes; identical frames that do arrive send
  nothing).
- No seams, tearing or flicker: a frame's changed parts appear together.

## Non-goals

- Parallel compression and per-tile zlib levels (CAS-84).
- Adaptive rate or scale (CAS-21).
- Encoding off the loop's task (later, with CAS-84).
- iTerm2 and other terminals beyond what already works; Ghostty is the
  target. Terminals that ignore synchronized output still draw correctly,
  just possibly in pieces.

## Anti-goals

- Using ScreenCaptureKit's dirty rects as the truth. They are a hint at
  most (the ticket); this design doesn't use them.
- Visible seams between tiles at any frame scale.

## Facts this rests on (checked 2026-12-06)

- Frames arrive fitted to the pane's pixels and never upscaled
  (`CaptureGeometry.outputSize`), so frame pixels are about terminal
  pixels; a small window is upscaled by the terminal.
- A frame is placed over whole cells (`ShowGeometry.placement`), and the
  terminal scales it to fill them. Kitty's and Ghostty's code stretch an
  image given both columns and rows to fill them; the current Kitty spec
  text says such an image is letterboxed instead. A terminal that
  followed the text would show hairline gaps between tiles whose pixel
  shape differs from their cells: check WezTerm and Konsole.
- Kitty graphics: re-transmitting an image id replaces the image and all
  its placements; Ghostty deletes the old one "when the transmission
  ends, not when it begins" (graphics_exec.zig), so a tile swaps without
  a gap. Terminals must not show a command until it is fully received.
  `a=d,d=A` deletes every visible placement and frees its data; Ghostty
  supports it.
- Ghostty lists synchronized output (mode 2026) in its mode table.

## Approaches

1. **Tiles on the cell grid (chosen).** Cut the placement into tiles of
   whole cells. Each tile's cell edges map to frame pixel edges by
   integer arithmetic, so tiles partition the frame exactly, at any
   scale. Each tile is its own Kitty image with a fixed id, placed over
   its cells; a changed tile is re-sent under its id. One frame's tiles
   go in one synchronized-output block.
2. **Changed bounding box as one image.** Send the smallest rectangle
   that covers every change, as one image. Simple, but two changes far
   apart (a clock and a cursor) resend almost the whole window, and the
   rectangle rarely lands on cell edges, so it needs scaling tricks.
3. **Tiles in frame pixels.** Fixed pixel tiles (say 128 × 128) drawn
   with sub-cell offsets. Tiles don't line up with cells, so each needs
   pixel offsets and scale factors, and rounding leaves seams when the
   terminal scales.

## Design

- **Tile grid** (`TileGrid`, SashwireCLI beside `Placement` and
  `FrameDrawing`, pure): over a placement of C ×
  R cells and a frame of W × H pixels, tiles of `tileColumns` ×
  `tileRows` cells (8 × 4 to start; a named constant, tuned by
  measurement), the last column and row of tiles cut short at the edge.
  Cell column c starts at frame pixel `c × W / C` (integer division), row
  r at `r × H / R`; a tile covers the pixels from its first cell's start
  to the next tile's start. Every pixel belongs to exactly one tile.
  Each tile has an index (row-major) and its cell rect. An axis with
  fewer frame pixels than tiles gets one tile, so no tile is empty.
- **Diff** (`TileDiff`, SashwireCLI, pure): the tiles of a new frame that
  differ from the last frame sent, comparing each tile's pixel rows
  (`Data` slice equality; each frame read with its own `bytesPerRow`).
  Rows equal across the whole width are skipped first. Every tile when
  there is no last frame, or its size or the placement changed.
- **Pixel conversion**: `PixelConversion.rgb` accepts a sub-rectangle's
  bytes, where the last row holds only its own pixels (today it requires
  `height × bytesPerRow` bytes, which a bottom-edge tile slice lacks).
- **Drawing** (`FrameDrawing`): for the changed tiles, in one
  synchronized-output block (`CSI ? 2026 h … CSI ? 2026 l`): move the
  cursor to the tile's top-left cell, then transmit and place it as
  image `firstTileImageID + index`, placement 1, over its cells, RGB8,
  zlib. No changed tile: nothing to write, and the frame isn't counted
  as drawn. Removing images (resize, help, picker, leaving) deletes all
  visible placements with `a=d,d=A`.
- **The show** (`ShowFlow`): the shown window keeps the last frame it
  handed to `FrameOutput` and its placement, in place of the alternating
  image ids (`shownImage`). A redraw (resize, help closing) forgets them,
  so the next frame is sent whole. The pointer mapping is unchanged.
- **Timings**: bytes written per frame as today, so the log shows the
  drop directly.

## Left to the builder

- Type and helper names; where the last frame lives in `ShownWindow`.
- Whether the row pre-check is per tile band or per frame.

## Done when

- Tests: an unchanged frame changes no tile; one changed pixel changes
  exactly its tile, including in the last, cut-short tile column and row;
  a size or placement change, or no last frame, changes every tile; a
  frame with padding at row ends compares only pixels; tiles cover every
  pixel exactly once at scales above and below 1.
- A changed tile is drawn at its cells with its fixed id, inside one
  synchronized-output block; an unchanged frame writes nothing.
- A resize or the help closing redraws the whole frame.
- Existing tests and the coverage gate pass.
- On the owner's Mac: typing in a text window shows bytes per frame in
  the timing log far below a whole frame, with no seams or flicker in
  Ghostty.
