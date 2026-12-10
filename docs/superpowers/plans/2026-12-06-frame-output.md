# Frame output Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Input never waits behind a frame write (CAS-81).

**Architecture:** A `FrameOutput` actor writes each frame in a task of its
own while `ShowInbox` holds frames back; every other write waits for the
frame in flight. See the spec.

**Tech Stack:** Swift 6, Swift Testing, SwiftPM.

**Spec:** `docs/superpowers/specs/2026-12-06-frame-output-design.md`

## Global Constraints

- TDD with Swift Testing; run tests scrubbed (`scripts/test.sh`, or
  `env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" LANG="${LANG:-en_US.UTF-8}" swift test --filter <Suite>`).
- Warnings are errors; swift-format `--strict` and SwiftLint run in the build.
- Coverage gate: 95 % per gated module (SashwireCLI is gated).
- Never log keys or pixels; the timing log stays numbers only.
- Original code only (AGENTS.md).

## Review Focus

1. A frame write that fails while the loop waits for another event: the
   session must still end as `.failed(.terminalLost)`.
2. Quit while a frame write is held: cleanup waits for it, then leaves the
   session; output never interleaves.
3. Resize or help while a frame write is held: the redraw waits for the
   frame, and the next frame drawn is the newest.
4. Frames replaced while held are counted once (`counts.replaced`), not
   twice.
5. The timing log still counts each written frame exactly once, including
   one still in flight when the session ends.

---

### Task 1: Inbox holds frames

**Files:** `Sources/SashwireCLI/ShowInbox.swift`,
`Tests/SashwireCLITests/ShowInboxTests.swift`

**Produces:** `ShowInbox.holdFrames()`, `ShowInbox.releaseFrames()`.

Tests:
- while frames are held, other events come out and the newest frame waits
  (replaced counted once); after release it comes out;
- a frame posted while held doesn't wake a waiting `next()`, a key does;
- release hands the waiting frame to a waiting `next()`;
- release with nothing waiting changes nothing.

### Task 2: FrameOutput

**Files:** `Sources/SashwireCLI/FrameOutput.swift`,
`Tests/SashwireCLITests/FrameOutputTests.swift`

**Consumes:** Task 1. **Produces:**
- `struct FrameRecord { width, height, bytes: Int; encode: Duration; write: Duration }`
- `actor FrameOutput(terminal:inbox:stopwatch:)` with
  `start(_ bytes: Data, record: FrameRecord)`, `idle() async`,
  `takeWritten() -> [FrameRecord]`.
- `ShowEvent.outputFailed`.

Tests (FakeTerminal `heldAfter`, FakeStopwatch):
- `start` returns while the write is held; frames are held meanwhile;
  release → record with write time, frames released;
- `idle()` waits for the write in flight; returns at once when idle;
- a failed write posts `.outputFailed`, records nothing, releases frames.

### Task 3: ShowFlow uses FrameOutput

**Files:** `ShowFlow.swift`, `ShowFlow+Loop.swift`, `ShowFlow+Cleanup.swift`,
`ShowState.swift`, tests in `ShowFlowLoopTests*`/`ShowTimingLogTests`.

- `draw` awaits `output.idle()`, encodes, `start`s; updates image id,
  count and pointer as now.
- `write(_:)` awaits `output.idle()` first; `leaveSession` too.
- loop: `.outputFailed` ends the session as `.failed(.terminalLost)`;
  each turn and the final summary add `takeWritten()` to the timings.

Tests:
- a key typed while a frame write is held is forwarded before release
  (the headline);
- the help opened while a frame write is held is written after it;
- a failed frame write ends the session as the terminal lost;
- quitting while a frame write is held leaves the session after it, and
  the timing log counts that frame.
