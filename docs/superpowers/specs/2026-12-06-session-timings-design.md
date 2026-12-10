# Session timings (CAS-80, measure first)

Date: 2026-12-06. Short design for a change the owner approved in conversation ("go").

## Why

The owner found Sashwire sluggish from the second computer over home Wi-Fi: both the picture and input. Reading the code (CAS-80's comment) gives ranked suspects but no numbers:

1. **Input waits behind drawing.** `ShowFlow.loop` handles one event at a time, and `draw` awaits the whole frame's write to the SSH connection, so typed bytes wait until it finishes.
2. **Every frame is the whole window**, zlib-compressed and base64-encoded, so the link's bandwidth limits the frame rate.
3. **Encoding takes CPU time:** the byte-loop BGRA-to-RGBA swizzle, zlib and Adler-32.
4. **The 10 frames/s capture cap.**

This change only measures. Fixes come after, chosen by the numbers.

## Decisions

**The owner's:**
- Measure first, from the second computer over home Wi-Fi, then on this Mac alone.
- Ship it as **0.3.1** through the normal update. That also completes CAS-76's last check: an update arrives and asks first.

**Claude's calls** (the owner can correct them):
- **One summary every 5 seconds, not a line per event.** Per-keystroke timestamps in the log would record typing rhythm, which can leak a typed password. A summary has the same diagnostic value. Nothing is logged in an interval with no frames and no input.
- **The Mac's unified log, notice level.** Subsystem `org.vinnyt.sashwire.cli` (the CLI's code-signing identifier), category `timings`. Notice level is kept on disk, so `log show` can read a session after the fact, and nobody has to start a stream first. It is always on, with no flag or setting.
- **Numbers only.** The log never gets keys, titles, app names or pixels.

## What a summary holds

Over the interval:
- **Frames:**
  - frames drawn;
  - frames the CLI skipped (`ShowInbox.droppedFrames`, as a delta);
  - frames the app skipped (gaps in `Frame.sequence` as frames reach `ShowInbox`; a sequence that doesn't go up, or another window's frame, starts counting again);
  - the last frame's size in pixels.
- **Size and time:**
  - bytes written for frames;
  - encode time (`FrameDrawing.bytes`), mean and max;
  - write time (`TerminalIO.write` of those bytes), mean and max.
- **Waiting in the inbox:**
  - input events taken, and how long each waited between `ShowInbox.post` and the loop taking it, mean and max;
  - frames' wait, mean and max.

One line, for example:

```
5.0 s: frames drawn 23, skipped here 4, skipped by app 12, last 1512×980 px, sent 18.4 MB; encode avg 41 ms, max 77 ms; write avg 160 ms, max 410 ms; frame wait avg 120 ms, max 380 ms; inputs 31, input wait avg 95 ms, max 380 ms
```

A partial interval is logged when the session ends, if anything happened in it.

### Added later: key to picture

Added 2026-12-06, after the owner refined the goal to "getting it to feel responsive". This is the latency a person feels when typing.

- **What it measures:** for each key press sent to the app, the time from when its bytes reached Sashwire to when the write ends of the first frame that reached Sashwire after the key went to the app.
- **How keys and frames are matched:**
  - By the frame's arrival time. A frame that was already waiting behind a write, or the last frame drawn again (a resize, the help closing), shows nothing typed since, so it answers nothing.
  - Each key counts on its own. A key typed while an earlier key's picture is written waits for the next picture.
- **Keys with no picture:** a key with no frame arriving within 1 s of it going to the app most likely changed nothing on screen. It is dropped, so a later, unrelated change isn't taken for its answer.
  - The window is on the frame's arrival, not the end of its write, so a slow write counts in full and the max can exceed 1 s.
  - At most 64 keys wait at once; the oldest go first.
- **Scope:** key presses only, not releases or mouse events.
- **In the line:** `; keys answered 3, key to picture avg 85 ms, max 140 ms`.
- **Privacy:** a count and an average over 5 seconds, like `inputs`, so it records no typing rhythm.
- **Limits:**
  - It ends when the bytes are handed to SSH, not when the far terminal shows them.
  - It doesn't see SSH's keystroke timing obfuscation on the second computer (CAS-86).
  - Frames don't say which input they show. A key that changes nothing can be answered by an unrelated change within 1 s, such as a blinking cursor or the next key's picture, which makes that sample too long. The max is the number most affected.
  - The time it takes the app to capture a changed window is inside the measurement. That is intended: the person waits for it too.

## How

- **Seams:** two new CLI protocols, as `Sleeper` is one (`SashwireCLI/Seams.swift`). `CLIEnvironment` and `ShowFlow` get both:
  - `Stopwatch`: monotonic time since an arbitrary start, as a `Duration`;
  - `TimingLog`: records one summary.
- **Adapters, in the `sashwire` executable:**
  - a `ContinuousClock` stopwatch;
  - an `os.Logger` log that writes each summary's line, with `privacy: .public` (numbers only).
- **`ShowInbox`** stamps each event when posted. A new `nextTimed()` returns the event and how long it waited; an event handed straight to a waiting `next()` waited zero. `next()` stays as it is for existing callers.
- **`ShowTimings`** (new, a pure value type) adds up frames and waits, decides when 5 seconds have passed, and formats the line. `ShowState` owns one.
- **The loop** records each event's wait, and `draw` times encoding and writing. After each event, a due summary goes to the `TimingLog`. The cleanup sends what is left.
- **The README** gets one short section: the `log show` command to read the timings.

## Not in scope

- Any fix: decoupling input from drawing, sending only changed parts, adaptive rate (CAS-15, CAS-21).
- Timings inside Sashwire.app: capture-to-send. The app's skipped frames show up as sequence gaps.
