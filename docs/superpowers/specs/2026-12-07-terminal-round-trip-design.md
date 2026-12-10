# Terminal round trip (CAS-86, measure first) — design

Date: 2026-12-07. Short design; part of CAS-80, the owner's goal of
Sashwire feeling responsive. Builds on the key-to-picture stat.

## Why

OpenSSH 9.5 and later default to `ObscureKeystrokeTiming yes`: the client
holds what is typed and sends it on a 20 ms clock, plus decoys. Every key
forwarded to the app pays that delay before Sashwire even reads it, so
no timing in the log can see it. The ticket proposes measuring it, showing
a hint when keys are held, and documenting the per-host setting. Sashwire
never changes SSH settings itself.

## Approaches

1. **Time the terminal's answer to a status question (DSR 5, `CSI 5 n`,
   answered `CSI 0 n`), asked after keys are typed** (chosen). The answer
   travels back the way keys do, so it is held the same way. A distinct
   question keeps it apart from DA1, whose answer ends the cleanup's drain.
2. **Time DA1 answers** (not chosen): a probe answer in flight at exit
   would end the cleanup's drain early and leave the cleanup's own answer
   on the user's shell.
3. **Detect and show the hint now** (deferred): the right signal isn't
   known until there are numbers from the owner's second computer with the
   setting on and off. This change logs the numbers; the hint follows.

## Design

- **Asking:** a key press sent to the app arms the probe; at the end of
  that loop turn, the show asks if the key is under `keyFreshness` (0.5 s)
  old, at most once a second, with one question out at a time; a question
  unanswered for 2 s lets another be asked (`RoundTripProbe`). No question
  is asked while nothing is typed, so an idle session sends nothing.
- **Writing:** the question goes to `FrameOutput`, which writes it after
  any frame under way, in a task of its own, so the loop never waits for
  it: over a congested link the write can block until SSH drains the
  frame before it, and keys must still reach the app meanwhile. Frames
  stay held in the inbox until the question is written (the inbox's hold
  is counted, so a question queued behind a frame keeps them held across
  both writes). The time is noted as the question's write begins.
- **Answering:** the parser reads `CSI 0 n` as `.statusReport`. The show
  takes status reports out of the input before anything else sees them.
  Terminals answer in order, so each answer is timed from the oldest
  question still out (at most 8 kept), as of when its read reached the
  inbox; a given-up question's late answer is still credited to it. A
  question out over 5 s is taken as lost and forgotten.
- **In the line:** `; terminal round trips 3, min 1 ms, avg 12 ms, max 21 ms`.
- **Reading it:** the hold adds 0 to 20 ms per answer, about 10 ms on
  average, the same size as Wi-Fi jitter and frame bytes still in flight
  while typing; the minimum and average of one run can't separate them.
  The test is a comparison: the same typing with the setting on and off,
  read from the averages. The hint, when it comes, needs a signal of its
  own; one candidate is key reads arriving at the Mac on a 20 ms grid.
- **README:** a short section on the setting, its size, how to turn it
  off per host (above any `Host *` that sets it), and the privacy
  trade-off.

## Limits

- An answer can wait behind frame bytes that SSH or the terminal hasn't
  taken yet; a question queued behind a long frame write is also asked
  late, possibly after the client stopped holding keys. Both make single
  samples noisy; the on and off comparison averages them out.
- A lost answer shifts the pairing of later answers until its question
  is 5 s old and forgotten; an answer slower than 5 s is taken for a later
  question's. Terminals answer DSR 5, so the first needs a broken
  terminal; the second, a link that is barely working.
- After a write stuck for over 16 s while typing, the questions queued
  meanwhile (one per 2 s) exceed the 8 kept and the burst's answers pair
  one question off; their writes began together, so the error is tiny.
- A read holding only an answer counts as terminal input in the line's
  inputs and input wait: at most one a second while typing.
- Privacy: counts, minimum, average and maximum per 5 seconds, at most one
  question a second. No key is logged.

## Done when (this part)

- Tests: the parser reads the answer; the probe's pacing, freshness and
  in-order timing; a key press brings one question and its answer is
  logged; keys go on to the app while the question's write is stuck; no
  key, no question; at most one a second.
- The owner's check: timings from the second computer with
  `ObscureKeystrokeTiming` on and off, to choose the hint's signal.
