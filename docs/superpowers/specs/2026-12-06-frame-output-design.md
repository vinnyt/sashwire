# Frames written without holding up input (CAS-81)

Part of CAS-80, the performance sweep. Owner's goal (2026-12-06): beat
krd. Owner's direction: "keep going" (no further questions).

## Why

`ShowFlow.loop` handles one event at a time, and `draw` waits for the whole
frame to be written to the terminal. Over SSH and Wi-Fi a whole-window frame
takes hundreds of milliseconds to write, and every key, click and scroll
that arrives meanwhile waits in the inbox until the write ends. Forwarding
input to the app never touches the terminal, so it has no reason to wait.

krd, the tool to beat, writes frames with a blocking loop on its capture
queue and never skips to the newest frame. Doing better here is a clear
edge.

## Goals

- Input that doesn't write to the terminal (keys, mouse and scroll
  forwarded to the shown window) is handled while a frame is being
  written.
- At most one frame is written at a time, and the next one drawn is the
  newest: frames that arrive during a write replace each other, as they
  already do in the inbox.
- Terminal output keeps its order. Anything else the session writes (title
  row, picker, help, clearing, leaving the session) waits for the frame in
  flight, so escapes never interleave.
- The timing log keeps reporting frames drawn, encode and write times.

## Non-goals

- Smaller frames (CAS-15 tile diffing, CAS-82 RGB) and frame rate (CAS-85).
- Splitting one frame's write so other output can go between its chunks.
- Cancelling a frame write already started.

## Anti-goals

- Corrupting the terminal: two writes interleaving mid-escape.
- Losing a write failure: a failed frame write still ends the session as
  the terminal lost, as it does today.
- Logging keys or pixels (unchanged: numbers only).

## Approaches

1. **Frames written by a task of their own; frames held in the inbox while
   one is in flight (chosen).** The loop encodes a frame and hands the bytes
   to a small output actor, which writes them in a task and returns at
   once. While that write runs, the inbox holds frames back (they keep
   replacing each other there), so the loop never takes a frame it can't
   draw yet; other events flow as usual. Every other write first waits for
   the frame in flight. Small change to the loop's shape; the inbox
   already has the newest-frame rule and its counts.
2. **A writer queue for all output.** Every write is queued to one writer
   task; the loop never waits for the terminal. More concurrency than
   needed: other writes are rare, small and mostly answer input that has
   to see them land in order anyway.
3. **Write frames in chunks, handling input between chunks.** Keeps one
   task, but needs every input path classified as "writes" or "doesn't",
   and still blocks input during each chunk.

## Design

- **`FrameOutput`** (new actor, SashwireCLI), one per `ShowFlow`: owns the
  frame in flight.
  - `start(_:width:height:encode:holding:)`: waits for `idle()`, tells the
    inbox to hold frames, begins writing the bytes in a task, and returns.
  - `idle()`: returns once no frame is in flight.
  - `takeWritten() -> [FrameRecord]`: frames whose writes finished since
    the last call, each with its write time.
  - When a write ends: it records the frame (on success), posts
    `.linkFailed(.terminalLost)` (on failure, as a failed read does), and
    lets the inbox hand out frames again.
- **`FrameRecord`**: width, height, bytes, encode and write time. Numbers
  only.
- **`ShowInbox`**: `holdFrames()` and `releaseFrames()`. While held,
  `next()` hands out other events and keeps the newest frame waiting;
  replaced frames still count as `replaced`.
- **`ShowFlow`**: `draw` encodes and calls `start`. It updates the shown
  window's image id, frame count and pointer mapping as it does now, when
  the frame is handed over. `write(_:)` waits for `idle()` first.
- **Cleanup**: waits for `idle()` once signals end the CLI again and the
  link is closed, so a frame stuck on a stalled terminal holds up neither
  quitting by signal nor the app's sharing; then logs the last summary,
  then leaves the session.
- **Timings**: each loop turn, and the cleanup before the last summary, add
  `takeWritten()`'s records with `ShowTimings.frameDrawn`, so frames are
  counted once written, as today.

## What's left to the builder

- Names of private helpers, and how `FrameOutput` reaches the inbox and
  the stopwatch.
- Whether `ShowState` or `ShowFlow` holds the `FrameOutput` (one per
  session run).

## Done when

- A test holds a frame's write open, types a key, and sees the key
  forwarded to the app before the write is released.
- A test shows output after a held frame (leaving the session on quit) is
  written only after the frame.
- A failed frame write ends the session as the terminal lost.
- Existing tests, including the timing log's, pass; coverage gate passes.
