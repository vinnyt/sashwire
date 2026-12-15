# Sashwire: a hint when SSH is holding keystrokes

Research date: 2026-12-12; corrected the same day after a fact-check.
Scope: issue 24 (show a hint while OpenSSH's `ObscureKeystrokeTiming`
holds what the terminal sends). No code was changed. OpenSSH was read on
the web: the latest release, 10.6p2 (2026-11-05), unless a line names
another. Its obfuscation code is the same on master as of 2026-12-12
[C15]. I read the release notes of every version since 9.5 [R3]; those
that touch the feature are [R1], [R2], [R4] to [R8]. I read Sashwire's
code on main [L1]. Keys such as [C3] point to the list at the end.
"Inferred" marks what I reasoned from the code rather than read.
**Nothing here was measured on a link.** Every number about timing
comes from the code or from a model of it (appendix).

## Recommendation (short)

1. **The current probe can't see the clock.** A question goes out at
   the end of any loop turn up to 0.5 s after a key. In the key's own
   turn, its write is tied to the clock, since the key left on a tick.
   On a frame or timer turn, or behind a frame write, it isn't. Either
   way the hold is mixed with the link's delay and with queueing behind
   frames, and no round trip, or 5-second min, average or max, can be
   split into the two.
2. **OpenSSH does treat the terminal's answers as keystrokes.** They
   reach `ssh` on its standard input, where typing comes from, and
   nothing tells them apart [C10], [C5], [C3].
3. **The README's "the difference is what it costs you" is imprecise.**
   When questions land at random points of the clock, the on/off
   difference averages about 10 ms. A typed key also waits about 10 ms
   on average with the setting on, so the sentence holds on average.
   When they land in the key's own turn on a quiet, steady link, the
   difference can be anything from 0 to about 20 ms (22 with fuzz),
   depending on the link's delay (model, section 2).
4. **Rule: question pairs, with a random lead.** While typing, wait a
   random 0 to 20 ms, then ask two status questions 10 ms apart. With
   the setting off, the answers come back about 10 ms apart. With it on,
   `ssh` sends them in one tick or one tick apart (18 to 22 ms), never
   10 ms apart; jitter on the way can blur a few. The link's delay is in
   both answers and cancels. Count only "one tick apart" as held and
   "as asked" as passed. Show the hint after 8 held pairs in a row, hide
   it after 4 passed in a row (section 3.4). It detects any batching of
   about 20 ms on the way up, not only OpenSSH's.
5. **Hint:** `  keys held ~20 ms, prefix ?` in the shown window's title
   row (the focused pane's, under splits). The key help names the
   likely cause, OpenSSH's setting, its trade-off and the README
   section. Nothing tells anyone to turn the setting off.
6. **Measure first.** Section 7 has the owner's steps: today's build
   first, then a dev build that logs the pairs' gaps.

---

## 1. What `ObscureKeystrokeTiming` does

- **Where it runs.** Only in the client, `ssh` on the machine you sit
  at. It is an `ssh_config` keyword [M1]; `sshd_config` has none [M2].
  The Mac can neither see nor change it.
- **Values.** `yes` (20 ms), `no`, or `interval:N` for N from 1 to
  1000 ms [C7]. The man page: "The default is to obscure keystrokes using
  a 20ms packet interval" [M1]; `SSH_KEYSTROKE_DEFAULT_INTERVAL_MS 20`
  [C6]. `ssh -G` prints `obscurekeystroketiming yes`, `no`, or the
  number [C7].
- **The interval is fuzzed.** "Randomise the keystroke/chaff intervals
  in two ways: 1. Each interval has some random jitter applied … 2. The
  overall interval rate is also randomly perturbed for each chaffing
  session" [C2]. In numbers: the interval, less 10 %, plus a random 0 to
  10 % each time, plus a random 0 to 10 % drawn once per burst
  (`SSH_KEYSTROKE_TIMING_FUZZ 10`) [C2]. With the default, each wait is
  18 to 22 ms, and a burst's average is 19 to 21 ms. Each next tick is
  counted from when the last one fired, not from a fixed grid [C3]. If
  the loop wakes a whole interval late or more, the next wait is that
  many intervals longer: `set_next_interval(&now, &next_interval,
  options.obscure_keystroke_timing_interval * n, 0);` [C3].
- **When it starts.** When the client has just queued channel data, the
  connection is in interactive mode, and less than 256 bytes wait to go
  out [C3], [C8]. The code's comment: "If we're in interactive mode, and
  only have a small amount of outbound data, then we assume that the
  user is typing interactively. In this case, start quantising outbound
  packets to fixed time intervals" [C3]. The data that starts it goes at
  once (`if (just_started) return 1;`). Later data waits: "Don't arm
  output fd for poll until the timing interval has elapsed" [C3].
- **When it stops** [C3]:
  - no open channel with a TTY, or the client is quitting ("no active
    channels");
  - rekeying ("rekeying started");
  - 256 bytes or more waiting to go out, as in a paste ("output buffer
    filling");
  - no new data for a random 1.024 to 3.072 s ("chaff time expired";
    `SSH_KEYSTROKE_CHAFF_MIN_MS 1024`, `SSH_KEYSTROKE_CHAFF_RNG_MS 2048`)
    [C6].
- **Output from the server stops it only indirectly.** None of the stop
  tests reads incoming data. But:
  - Rekeying counts incoming data: `(max_blocks_in &&
    (state->p_read.blocks > max_blocks_in))` [C16]. For ciphers with
    blocks under 16 bytes there is "a 1GB limit" [C16], and the default
    chacha20-poly1305 has 8-byte blocks [C21]. So, without a
    `RekeyLimit`, a rekey every 1 GiB down.
  - Incoming data makes the client queue window adjustments. A session
    with a TTY halves its packet size to 16 KB [C10], [C22], and the
    client adjusts once more than three packets' worth is used
    (`c->local_maxpacket*3`) [C18]: one per 48 KB. These wait for the
    tick too. About 36 bytes each with chacha20-poly1305, so eight of
    them, about 380 KB of picture inside one tick, pass 256 bytes and
    stop the hold with "output buffer filling" (inferred).

  Sashwire's frames are exactly this traffic. Each stop is brief; the
  hold starts again with the next key. Questions answered across a stop
  come back as asked (section 3.4).
- **What waits.** While active, the client doesn't ask to write to its
  socket until the tick: `(*pfdp)[1].events = (oready && …) ? POLLOUT :
  0` [C4]. So everything it would send waits, keys, terminal answers,
  other channels' data, window adjustments (inferred: the hold is on the
  connection's socket, not on a channel). X11 traffic in the last second
  lifts the hold [C3], [C12], [R5]; 10.1 fixed a delay at X client
  start-up [R6].
- **Decoys.** When a tick is due and nothing waits, the client sends
  `SSH2_MSG_PING` with "PING!", sized like a channel data message of one
  byte [C1]. Only if the server advertised ping support
  (`KEX_HAS_PING`) [C1], which came with 9.5 [R1]. Before 9.6's strict
  KEX, a man in the middle could delete that advertisement, "allowing
  the attacker to disable a subset of the keystroke timing obfuscation
  features" [R2]. sshd answers PONG in its transport layer [C9]; decoys
  never reach a channel or the pty. Clients 9.5 to 9.7 sent decoys even
  with real keys queued, which made them useless; 9.8 fixed it [R4]. The
  holding was the same throughout: 9.5 too waited for the tick, `if
  (timespeccmp(&now, &next_interval, <)) return 0;` [C20].
- **Which sessions.** Since 9.6, "enable it only if a channel with a TTY
  is active" [R2]; the test is `channel_tty_open()` [C11], and a session
  that requests a pty sets `client_tty` [C5]. Since 10.1 the client
  switches the connection to non-interactive while any "bulk" channel is
  open [R6], [C5]. Channels with a TTY are never bulk; without one, port
  forwards (`direct-*`, `forwarded-*`, `dynamic-*`), `tun-*`, `x11-*`,
  `session*` and `stdio-forward` are [C11]. An open one counts, busy or
  idle: `if (c->type == SSH_CHANNEL_OPEN && c->bulk)` [C19]. So an open
  forwarded connection on the same connection keeps the hold from
  starting, and stops it once anything waits to go out (inferred from
  [C3], [C5], [C8]). `sftp`, `scp`, `git` and `ssh example-host cmd`
  make their own connections, so they share yours only through
  `ControlMaster`; then their sessions, having no TTY, are bulk too.
  10.4 fixed "several bugs that incorrectly classified bulk traffic as
  interactive" [R8], so 10.1 to 10.3 may behave differently. In 9.5,
  interactive mode was set once, from the session's TTY request [C14].
- **Shared connections.** With `ControlMaster`, the master receives the
  new session's terminal file descriptors and opens the session itself
  [C13]; 9.7 fixed the multiplexing "channel proxy" mode, "broken when
  keystroke timing obfuscation was added" [R7]. So the master's setting
  applies to every session it carries, until it exits (inferred). The
  clock's state is kept in function statics (`static int active;
  static struct timespec next_interval, chaff_until;`) [C3], so every
  session on one master shares one clock.
- **What the Mac can see.** The CLI reads the pty; sshd writes each
  channel data message to it. While the hold is active, what the client
  sent in one tick arrives together, and ticks arrive 18 to 22 ms apart
  plus the link's jitter (inferred). The first key after a pause arrives
  unheld. Decoys never arrive. Nothing tells the Mac the setting
  (inferred: no message carries it, and sshd has no keyword [M2]). So the
  CLI can only infer the hold from timing.

## 2. What Sashwire's round trip measures today

**What is sent.** `ShowFlow.askRoundTrip` runs at the end of every loop
turn, whatever the event. It asks when `RoundTripProbe.mayAsk` allows:
the last key sent to the app is at most `keyFreshness` (0.5 s) old, and
1 s has passed since the last question (2 s while one is unanswered). So
during steady typing, a question often goes out on a frame's or a
timer's turn, not the key's. The question is DSR 5, `CSI 5 n`
(`TerminalControl.statusQuery`). `FrameOutput.ask` writes it after any
frame write under way (`await before?.value`) and notes the time its
write begins.

**What comes back.** `CSI 0 n`, parsed as `.statusReport`.
`ShowFlow.takeStatusReports` takes it out of the input first and times
it from the oldest question out, at `eventPostedAt`. That is when the
read reached the inbox, or, if the loop was waiting, when the loop woke:
`ShowInbox.post` hands a waiting loop the event with no wait, and the
loop reads the stopwatch as it resumes. Either way, after the read
passed through an `AsyncThrowingStream` and a task
(`ShowFlow.readInput`). At most 8 questions are kept; one out over 5 s
is dropped.

**What is logged.** Per 5 s, `ShowTimings` adds `terminal round trips
min …, avg …, max …` to the summary line, with no count.
`OSLogTimingLog` logs it at debug level, so it stays off disk unless
someone streams it.

**The path.**

    down: CLI → pty → sshd → network → ssh → terminal
    up:   terminal → its pty → ssh's standard input → (held?) → network
          → sshd → pty → CLI

The terminal writes its answer to the pty `ssh` reads as standard input,
the same place typed keys come from. The session channel's input is
`in = dup(STDIN_FILENO);` [C10]. The main loop packs that input with
`channel_did_enqueue = channel_output_poll(ssh);` [C5], and that flag is
what the obfuscation reads as a keystroke: "Still in active mode and have
a keystroke queued" [C3]. So **yes: OpenSSH holds the answer like a
keystroke**, and each answer extends the decoy period too.

**Can the probe see the clock? No.** A model, from [C3] and the probe
(appendix). L is the round trip of the link, including any queueing
behind frame bytes already handed to the pty; δ is the time from the
key's read to the question's write, including any wait behind a frame
write; P is the interval, about 20 ms.

- **Tied to the clock:** the question goes out in the key's own turn,
  and the key left on a tick. Then round trip = k × P − δ, where
  k = ceil((L + δ) / P), and the difference from "off" is anything from
  0 to P (up to 22 ms with fuzz), set by L and δ.
- **At a random point:** the question goes out on another turn, or δ is
  long. Then the answer waits 0 to P, and the difference averages P / 2,
  about 10 ms, whatever L is.

| Link L | Tied: on | Tied: off | Tied: diff | Random: on | Random: diff |
|---|---|---|---|---|---|
| 2 ms | 18.9 | 2.5 | +16.4 | 12.5 | +10.0 |
| 10 ms | 18.8 | 10.5 | +8.3 | 20.5 | +10.0 |
| 18 ms | 19.9 | 18.5 | +1.4 | 28.2 | +9.7 |
| 30 ms | 38.8 | 30.5 | +8.3 | 40.5 | +10.0 |
| 41 ms | 58.6 | 41.5 | +17.1 | 51.0 | +9.5 |

Medians in ms, simulated, δ 0.3 to 2 ms when tied, no jitter. "Off"
reads L + 0.5 because the model gives the terminal 0.5 ms to answer;
off is the same in both cases. A key typed at a random moment waits
10.0 ms on average, at most 21.6 ms. Both cases are idealised: real
sessions mix both kinds of question, frames push towards "random",
and jitter and queueing come on top.

Consequences:

- On average the difference tends towards about 10 ms, what a typed key
  waits on average with the setting on. That is why the README's
  sentence holds on average.
- In the tied case, a link of 18 to 20 ms with the setting off gives
  the numbers of a LAN with it on. The min, the average and "a floor
  near 20 ms" can't tell them apart.
- A frame write ahead of a tied question makes δ long, which can make
  the round trip short even while held.
- What can see the clock: the answers timed against each other, not
  against the question's write. That is the rule in section 3.4.

## 3. Candidate rules

Each is judged on the same terms: what it reads, how a test with
`FakeStopwatch` would show it, and when it would be wrong.

### 3.1 Round trips near 20 ms (the issue's first example)

- **Signal:** the 5-second minimum round trip at 15 ms or more while
  typing, or round trips clustering at multiples of 20 ms.
- **Fake-stopwatch test:** answers read 19 ms after their questions'
  writes → hint; 3 ms → none.
- **False positives:** any link slower than about 15 ms: Wi-Fi under
  load, a WAN, a VPN. Frame bytes ahead of the question count in the
  round trip too.
- **False negatives:** questions at random points add only 0 to 20 ms,
  so the minimum rises little; tied questions on links near a multiple
  of 20 ms (modelled: an 18 ms link, +1.4 ms).
- **Verdict:** no.

### 3.2 Key read to answer read at multiples of 20 ms

- **Signal:** the time from the read of the key that armed the question
  to the answer's read. Held, it is k ticks, 18 to 22 ms each, whatever
  the question's write time.
- **Fake-stopwatch test:** stamp the key's read and the answer's read
  20 or 40 ms apart → hint; 13 ms → none.
- **False positives:** a steady link whose round trip plus δ stays near
  20 or 40 ms. Only a varying δ separates a lattice from a link, and
  nothing makes δ vary.
- **False negatives:** from three ticks on (links over about 40 ms), the
  per-burst rate fuzz and jitter blur the lattice: three ticks span 54
  to 66 ms.
- **Verdict:** no; better than 3.1.

### 3.3 Gaps between key reads (the issue's second example)

- **Signal:** held, reads from the client come at least 18 ms apart, at
  about 20, 40, 60 ms; not held, gaps follow the typing. Both ends are on
  the way up, so the link cancels.
- **Fake-stopwatch test:** key reads 20 ms apart → hint; 7, 33, 95 ms →
  none.
- **False positives:** key repeat at 25 or 50 Hz on the machine you sit
  at (40 or 20 ms), unless Kitty repeat events, which flags 31 report,
  are left out; a terminal that sends drag reports on a 20 ms beat
  (inferred).
- **False negatives:** slow typing gives few gaps under 50 ms, and a
  press-to-release of about 100 ms spans five ticks, already blurred.
  The first key of each burst isn't held.
- **Privacy:** it reads typing rhythm, the very thing the setting hides.
  Calibrating it means logging gap statistics of real typing.
- **Verdict:** the fallback, if no extra question is wanted.

### 3.4 Question pairs (recommended)

**How it works.** When the probe would ask today, wait a random lead of
0 to 20 ms, write question 1 (today's question), then question 2 10 ms
after question 1's write began. Let g be the time between the reads of
their answers.

    not held:  Q1 ─10 ms─ Q2   →  A1 ─≈10 ms─ A2
    held:      both answers reach ssh within 10 ms, less than one tick:
               same tick       →  A1+A2 in one read
               next tick       →  A1 ─18 to 22 ms─ A2

10 ms is less than the shortest interval, 18 ms [C2], so held answers
never *leave* `ssh` 10 ms apart. Jitter on the way can still bring a few
into the "as asked" band when they arrive (4 % of pairs at 3 ms per hop
in the model). Both answers cross the same link, so its delay cancels.

**Classing a pair.** Class g against the measured gap between the two
questions' writes (`FrameOutput`'s noted starts), not against the
nominal 10 ms.

| g | Class |
|---|---|
| 16 to 25 ms | held |
| within 4 ms of the questions' gap | passed (came back as asked) |
| both in one read, or anything else | no evidence |
| anything else written between the two questions | discarded |

Both answers in one read count for nothing: with the setting off, two
questions queued behind frame bytes on the way down can arrive together
too (inferred).

**Why the random lead.** A question in the key's own turn is tied to the
clock (section 2). On a steady link the pair would then land at the same
point of the clock each time: on a 3 ms link, in one tick every time
(modelled), so never evidence. A lead of 0 to 20 ms spreads it: about
half the pairs split across a tick. It also puts question 1, the logged
round trip, at a random point, so the README's on/off comparison comes
out at the average.

**Timing on the Mac.** Today an answer is timed when its read reaches
the inbox, or when the loop wakes (section 2). Under frame-encoding
load, a second answer stamped 6 to 15 ms late makes an "off" pair look
held, and a first answer stamped 6 to 14 ms late makes an "on" pair
look passed (inferred). Proposed: stamp each read when `read`
returns, in the reader, and carry the stamp with the bytes.

**Expected numbers** (modelled, fractions of all pairs):

| Jitter per hop | Setting | One read | Held | Passed | None |
|---|---|---|---|---|---|
| 0.5 ms | on | 0.50 | 0.50 | 0.00 | 0.00 |
| 0.5 ms | off | 0.00 | 0.00 | 1.00 | 0.00 |
| 1.5 ms | on | 0.49 | 0.48 | 0.00 | 0.02 |
| 1.5 ms | off | 0.00 | 0.03 | 0.82 | 0.16 |
| 3 ms | on | 0.50 | 0.35 | 0.04 | 0.11 |
| 3 ms | off | 0.09 | 0.15 | 0.50 | 0.26 |

The jitter is Gaussian and independent per hop, with answers kept in
order as TCP keeps them. It ignores shared queues, and the bunching that
Wi-Fi power saving and aggregation cause. Take the 3 ms rows as an
illustration, not a bound.

**Deciding.** Show the hint after N held pairs in a row (a passed pair
resets the run); hide it after M passed pairs in a row. Pairs that are
no evidence or discarded change nothing. At one pair a second of typing
and no discards, modelled:

| Show N, hide M | Jitter | Off: false shows | On: shown after | On: false hides |
|---|---|---|---|---|
| 6, 2 | 1.5 ms | about 0 | 13 s | 0.04 an hour |
| 6, 2 | 3 ms | 0.3 an hour | 23 s | 13 an hour |
| 6, 4 | 3 ms | 0.3 an hour | 23 s | 0.1 an hour |
| 8, 4 | 1.5 ms | about 0 | 17 s | about 0 |
| 8, 4 | 3 ms | 0.015 an hour | 34 s | 0.1 an hour |

With 6 and 2, the hint flickers on a jittery link: a false hide every
5 minutes or so, then about 20 s to show again. Proposed: **8 to
show, 4 to hide.** A false show is the worse error: it names a setting
that may not be in play. A false hide only takes the hint away for a
while. The cost is a later hint: about 17 s of typing on a good link.
Discarded pairs stretch all these times, and the brief stops in
section 1 add false hides the model leaves out.

**Pairs across a change in the hold.**

- The hold starting inside a pair: the first answer goes at once, the
  second waits a tick: held, rightly.
- The decoy deadline can't pass inside a pair: the first answer pushes
  it 1 s or more away [C3].
- A stop for a full buffer (section 1) inside a pair can send the held
  answer early, and the other, starting a new hold, goes at once: the
  two can leave about as asked, a false pass (inferred).
- A rekey inside a pair: the client packs no channel data while
  rekeying (`if (ssh_packet_is_rekeying(ssh)) { debug("rekeying in
  progress");` [C5]). Answers that reach `ssh` meanwhile wait for the
  rekey to end, so the pair comes back in one read or far apart: no
  evidence, now and then a false pass (inferred). With the default
  limit, that is once per GiB down (section 1).

**Typing between the questions.** On the SSH side it changes nothing:
keys share the ticks. On the Mac, the key's redraw can delay question 2
behind a frame write, and the pair is discarded.

**Frames between the questions.** Avoiding them means holding frames
back for up to 10 ms, once a second while typing, so a picture can show
10 ms later. Not holding them means many pairs are discarded while
typing redraws the window, and the hint comes later than the table
says. The owner chooses (section 8).

**Extra questions are low risk.** Status reports are taken out before
anything else reads the input (`deliver` calls `takeStatusReports`
first), and the cleanup drains up to a DA1 answer, which a status report
isn't.

**Fake-stopwatch tests.**

- Unit, on a pure value type in the style of `RoundTripProbe`: pairs
  answered 20 ms apart (also 18 and 22) eight times → shown; as asked
  any number of times → never; one read → no change; a frame written
  between the questions → discarded; four passed after showing →
  hidden; three → still shown.
- Flow, with `ShowRig`, `FakeStopwatch` and `FakeSleeper`: type a key,
  see both questions written 10 ms apart, answer them 20 ms apart on the
  stopwatch, eight times a second apart → the title row has the hint;
  answer 10 ms apart → it never does. The lead comes from an injected
  source the test fixes.

**False positives.** The rule detects any batching of about 20 ms on the
way up, so the hint must not claim more than that (section 4).

- **A terminal answering on its render tick.** At 60 Hz, the most common
  refresh rate, one frame is 16.7 ms: inside the held band. (A terminal
  that answers both questions in one write sends them in one read: no
  evidence.) Raising the band's lower edge to 17.5 ms would leave 60 Hz
  out, at the cost of a few held pairs on jittery links. Not known for
  any terminal; section 7 checks.
- **Nagle in a proxy.** OpenSSH turns Nagle off on its own connection
  only when it is a TCP socket
  (`if (!ssh_packet_connection_is_on_socket(ssh)) return;`, then
  `set_nodelay`) [C17], and on the connections it makes
  for forwards [C17]. With a `ProxyCommand` such as `nc` or `socat`,
  `ssh` talks to the proxy over pipes [C17], and the proxy's own socket
  may keep Nagle on. Then, with the setting off, the
  second answer waits for the first's acknowledgement and comes back one
  network round trip later: on a 16 to 25 ms link, a steady false hold
  (inferred). `ProxyJump` should be fine: its `ssh -W` is a socket on
  both hops (inferred from [C17]).
- **Other batching:** other SSH clients, or a network that schedules
  sends up on a 20 ms grid, such as some cellular links (inferred,
  unchecked).
- **Heavy Wi-Fi jitter** (tables above).
- **A second `ssh` in the chain** (SSH to a host, then on to the Mac):
  the hold is real, but the setting to change is on the middle host,
  not on the machine you sit at.

**False negatives.**

- `interval:N` far from 20 ms: N of 10 or less passes as not held; with
  N of 80, pairs come back in one read or 80 ms apart, no evidence.
  People who set an interval chose it.
- A terminal on a 120 Hz render tick (8.3 ms) answers about as asked
  (inferred).
- Heavy traffic down: pairs discarded or in one read; the hint comes
  late.
- tmux or screen on the Mac would answer the questions itself
  (inferred); the README doesn't support them. The same goes for mosh,
  which also can't carry Kitty graphics (inferred).
- A paste, X11 traffic or a bulk channel lifts the hold [C3], [C5]:
  pairs pass, rightly.

**Costs.** One more 4-byte question and answer, at most once a second,
only while typing; an idle session still sends nothing. With the setting
off, a watcher sees one more small packet up per second while typing,
like a keystroke (inferred); with it on, nothing new among the ticks.
Holding frames for the pair, if chosen, delays a picture by up to 10 ms
once a second. `RoundTripProbe` would keep one pair out, not one
question; the logged round trip stays question 1's.

**Privacy.** It times Sashwire's own questions, never your keys.

## 4. The hint

### 4.1 Where, today

`ShownWindow.titleRow(columns:)` draws `WindowTitle.row(title, extra:,
columns:)`: the title, then `  +2 windows, prefix w`. The hold hint goes
after that. Only on the plain title row: not with the closed or follow
notices, not in the picker, not under the help. When the decision
changes, redraw the title row as `countNewWindows` does: write
`titleRow`, unless the help is open.

### 4.2 Under splits

The hold belongs to the SSH connection, so to the whole run, not a pane.
Show it once, in the focused pane's title row, before ●; it moves with
focus. Not in unfocused, picker or "too small" panes. The splits design
cuts the text first so ● always shows; the hint shows whole or not at
all.

### 4.3 Wording and cells

- Title: `  keys held ~20 ms, prefix ?`: 28 cells, the same shape as
  `  +2 windows, prefix w` (22). Both: 50. It says what Sashwire saw,
  which stays true whatever does the batching (section 3.4).
- Cut the window title first. Add the hold hint only if the title keeps
  at least 8 cells after both hints (the number is the owner's);
  otherwise leave it out and keep the window hint.
- At 80 columns, one pane, the title keeps 30 cells. In a pane about 39
  columns wide (two side by side at 80), the hold hint fits only
  without the window hint.
- It is our own fixed text, like `WindowTitle.hint`. It rides in the
  suffix that `WindowTitle.row` fits with the row through
  `TerminalText.fitted`, so nothing from another app enters it.
- If the owner wants SSH or the README named in the title:
  `  SSH holds keys, see README` (28 cells), right only when OpenSSH is
  the cause.

### 4.4 Pointing to the README, with the trade-off

While the hold is seen, the key help (`HelpText`, prefix `?`) gets six
lines, each fitted to the width:

    Keys are held on the way, about 10 ms on average.
    Most likely SSH's ObscureKeystrokeTiming,
    which hides your typing rhythm. Without it,
    anyone watching the network sees when you
    type, passwords included. Before changing it,
    read README: SSH's keystroke timing obfuscation.

49, 41, 43, 41, 45 and 48 cells. With the setting on, the first key of a
burst still goes at once [C3], so the setting hides the rhythm, not
every moment you type (ssh_config(5): "obscure inter-keystroke timings"
[M1]). With it off, the moments show, passwords included. The title
says only what Sashwire saw. The help names the likely cause, states
what it protects in the same breath as it points to the README section,
and never says to turn it off. The README section states the trade-off
next to the setting already.

### 4.5 When it goes away

- After 4 passed pairs in a row.
- Not when typing stops: no new evidence changes nothing, and the
  setting can't change during a connection. The cases that lift the
  hold (paste, X11, a bulk channel, a full buffer) show up as passed
  pairs.
- Optional (owner): hide the title hint for the rest of the run once the
  help has been opened, keeping the help's lines. Nothing is kept across
  runs.

## 5. Done when (proposed details)

The issue's three points stand. In more detail:

- Unit and flow tests as in section 3.4: answers 20 ms apart show the
  hint, answers as asked never do, on `FakeStopwatch` readings.
- A test that the help's lines about the hold include the trade-off and
  the README section's name, and that no title or help text says to
  turn the setting off.
- No code reads, writes or runs anything of SSH's: no `ssh`, no SSH
  configuration paths. A source scan test can guard it.
- The README changes in section 6.
- `scripts/test.sh` passes, with no warnings and the coverage gate met.
- The owner's checks in section 7.

## 6. README corrections (suggested)

- "Each key can wait up to 20 ms for that clock, about 10 ms on
  average": up to about 22 ms [C2]; and the first key after a pause of 1
  to 3 seconds goes at once [C3], [C6].
- "Compare the terminal round trips with the setting on and off …; the
  difference is what it costs you": right on average, not on a quiet,
  steady link (section 2). Suggested: "Compare the average round trips
  with the setting on and off, typing the same way. With it on, a key
  you type waits about 10 ms on average, and the difference in the
  averages usually comes out near that; on a quiet, steady link it can
  be anything from 0 to about 20 ms."
- Add: with `ControlMaster`, a changed setting applies once the shared
  connection has closed (inferred from [C13]).
- Add: since OpenSSH 10.1, an open forwarded connection, busy or idle,
  or an `sftp` session sharing the connection through `ControlMaster`,
  lifts the hold while it lasts; 10.1 to 10.3 may differ (inferred from [C5], [C11], [C19],
  [R6], [R8]).
- The help will name the section "SSH's keystroke timing obfuscation";
  renaming it means changing `HelpText` too.

## 7. By-hand checks for the owner

Only the owner does these. Agents never run `ssh`, read or edit SSH
configuration, or run the app. Sashwire never changes SSH settings; you
do, in your own file. The timing log stays off disk: watch it, never
redirect it to a file.

**Once, on the machine you sit at:**

1. `ssh -V`. The setting exists from 9.5 [R1].
2. `ssh -G example-host | grep -i -E '^(obscurekeystroketiming|controlmaster|controlpath|proxycommand) '`.
   `-G` prints the configuration "and exit[s]" [M3]. Expect
   `obscurekeystroketiming yes`. Note any `proxycommand`: a proxy that
   keeps Nagle on would skew step 11.
3. If `controlpath` isn't `none`, a master already open could carry the
   test sessions with its own setting, whatever `controlmaster` says
   (inferred from [C13]). Add `-S none` to every test connection, so
   each gets a fresh connection with the setting as it is now [M3].
4. `ping -c 20 example-host`. Note the average and its spread: the
   link's own delay, for reading the numbers.

**On the Mac** (at its own screen, or in a second connection made with
`-S none`), watch the round trips, on screen only:

```sh
/usr/bin/log stream --level debug --style compact \
  --predicate 'subsystem == "org.vinnyt.sashwire.cli" AND category == "timings"' \
  | grep --line-buffered -o 'terminal round trips.*'
```

**Runs:**

5. **On** (the default): `ssh -S none example-host`, show a TextEdit
   window with `sashwire` as usual, and type the same passage steadily
   for 60 s: about 12 lines. Quit with prefix `q`.
6. Edit `~/.ssh/config` yourself, above any `Host *` block that sets it
   (the first value found wins [M1]):

   ```
   Host example-host
       ObscureKeystrokeTiming no
   ```

   Check that `ssh -G example-host | grep -i '^obscurekeystroketiming '`
   prints `obscurekeystroketiming no`. Or leave the file alone and add
   `-o ObscureKeystrokeTiming=no` to the command: command-line options
   come first [M1].
7. **Off:** as in step 5.
8. Alternate on and off until each has 3 runs: at least 36 lines, about
   150 round trips, per setting. Alternating spreads any drift of the
   link over both.
9. If you use more than one link (wired, Wi-Fi, from outside over a
   VPN), repeat 5 to 8 on each, noting the ping average.
10. Put the setting back as you want it. With it off, someone watching
    the network can see when you type, passwords included.

**Reading the numbers.** For each run, write down the median of the
lines' `avg` and of their `min`. Leave `max` out: frames in flight rule
it. Expected from the model (section 2): the `avg` about 10 ms higher
with the setting on, somewhere between 0 and 20 ms. The `min` may rise
only a few ms, since most questions land at random points; it rises
towards 15 to 20 ms only on a quiet, fast link where questions go out in
the key's own turn. An `avg` difference far from 10 ms on several links
means the model is wrong somewhere: report it. Why 3 runs: each line
averages at most 5 round trips, each held 0 to 20 ms; 30 or more lines
should put the median within a couple of milliseconds (inferred).

**Then, with a dev build that logs the pairs** (proposed line part:
`answer pair gaps min … ms, max … ms`, numbers only, no count), repeat
steps 5 to 9 and check:

11. Off: gaps between 6 and 14 ms, on every link. Note any line whose
    min is under 2 ms (both answers in one read): if that never happens
    with the setting off, one-read pairs could count as held, and the
    hint would come twice as fast. Gaps near the ping time instead of
    10 ms point to Nagle in a proxy.
12. On: gaps under 2 ms or between 18 and 22 ms; rarely between 6 and
    14 ms (the model gives 4 % of pairs at 3 ms jitter per hop). If the
    18 to 22 ms gaps spread wider on Wi-Fi, widen the held band to
    match.
13. One off run in each other terminal you care about (kitty, WezTerm,
    iTerm2), noting the display's refresh rate. Gaps near 16.7 ms
    (60 Hz) or 20 ms with the setting off mean that terminal answers on
    its render tick, and the rule would mislead there: then raise the
    held band's lower edge, or leave that terminal out.

## 8. What the owner must decide

The owner decided all nine on 2026-12-13.

1. The rule: question pairs (3.4), the key-gap fallback (3.3), or no
   hint until there are numbers.

   Decided: question pairs with a random lead (3.4).
2. A dev build that logs the pairs' gaps, before thresholds are fixed;
   and, after step 11, whether one-read pairs count.

   Decided: first a dev build that logs the pairs' gaps, numbers only;
   thresholds after steps 11 to 13. One-read pairs don't count unless
   step 11 shows they never happen with the setting off.
3. The thresholds: 8 to show and 4 to hide (proposed), against a faster
   hint with more false shows; and the held band's lower edge (16 ms,
   or 17.5 ms to leave 60 Hz terminals out).

   Decided: 8 held pairs to show, 4 passed to hide, the held band from
   16 ms; step 13 decides whether the edge moves to 17.5 ms.
4. Frames between the questions: hold them for up to 10 ms once a
   second while typing, or discard such pairs and accept a later hint.

   Decided: never hold frames; discard pairs spoiled by a frame write.
5. Stamping reads when `read` returns, in the reader, instead of when
   they reach the loop.

   Decided: stamp each read in the reader when `read` returns, and
   carry the stamp with the bytes.
6. The title text: the neutral `keys held ~20 ms, prefix ?` with the
   help's lines, or `SSH holds keys, see README`, which is wrong when
   something else batches the keys.

   Decided: the neutral `  keys held ~20 ms, prefix ?`, with the help's
   lines.
7. Narrow titles: which hint goes first, and the title's minimum cells
   (8 proposed).

   Decided: the window hint goes first. Add the hold hint only if the
   title keeps at least 8 cells after both hints; otherwise leave it
   out.
8. Lifetime: until 4 passed pairs only, or also hidden once the help has
   been opened.

   Decided: hidden after 4 passed pairs, and also for the rest of the
   run once the help has been opened; the help keeps its lines.
9. The README corrections in section 6.

   Decided: all four, in a small docs pull request now, independent of
   the hint code.

## Appendix: the model

The figures in sections 2 and 3.4 come from this script, run with
macOS's `/usr/bin/python3 -I` on 2026-12-12. It models the client's
clock as [C2] and [C3] describe it: intervals of 18 to 22 ms with a
per-burst offset, each counted from the last tick. It checks reasoning;
it measures nothing. `locked` is section 2's "tied" case. To rerun it,
save it outside the repository and run it the same way; the seed makes
the output repeat.

```python
"""A model of OpenSSH's keystroke clock as clientloop.c describes it, for
issue 24. It checks reasoning; it measures nothing. Python 3.9."""
import random
import statistics

random.seed(24)
INTERVAL, FUZZ = 20.0, 2.0  # ms: ObscureKeystrokeTiming default, 10 %


def ticks(count=300):
    """Tick times from 0: each wait is INTERVAL - FUZZ + U(0, FUZZ) plus
    a per-burst offset U(0, FUZZ) (set_next_interval)."""
    offset, t, out = random.uniform(0, FUZZ), 0.0, [0.0]
    for _ in range(count):
        t += INTERVAL - FUZZ + random.uniform(0, FUZZ) + offset
        out.append(t)
    return out


def held(ts, t):
    """When data queued at t leaves: the first tick at or after t."""
    return next(x for x in ts if x >= t)


def round_trip(link, on, locked):
    """Today's probe. locked: asked in the key's own loop turn, the key
    having left on a tick; else at a random point of the clock."""
    ts = ticks()
    if locked:
        written = ts[random.randrange(5, 100)] + link / 2 + random.uniform(0.3, 2.0)
    else:
        written = random.uniform(200, 4000)
    reaches_ssh = written + link / 2 + 0.5  # 0.5 ms: the terminal answers
    leaves = held(ts, reaches_ssh) if on else reaches_ssh
    return leaves + link / 2 - written


def pair_gap(on, jitter, gap=10.0):
    """Answer read gap for two questions `gap` ms apart after a random
    0-20 ms lead. Jitter is Gaussian per hop; TCP keeps order, so an
    answer never arrives before the one ahead of it. None: one read."""
    ts = ticks()
    q1 = random.uniform(200, 4000) + random.uniform(0, INTERVAL)
    a1 = q1 + random.gauss(0, jitter)
    a2 = max(a1, q1 + gap + random.gauss(0, jitter))
    if on:
        a1, a2 = held(ts, a1), held(ts, a2)
        if a1 == a2:
            return None
    r1 = a1 + random.gauss(0, jitter)
    r2 = max(r1, a2 + random.gauss(0, jitter))
    return r2 - r1


def kind(g):
    if g is None or g < 2:
        return "one read"
    if 16 <= g < 25:
        return "held"
    if 6 <= g <= 14:
        return "passed"
    return "none"


def runs_needed(p, n):
    """Expected evidence pairs until n in a row, each with chance p."""
    if p <= 0:
        return float("inf")
    if p >= 1:
        return float(n)
    return (1 - p ** n) / ((1 - p) * p ** n)


if __name__ == "__main__":
    for locked in (True, False):
        for link in (2, 10, 18, 30, 41):
            on = statistics.median(round_trip(link, True, locked) for _ in range(3000))
            off = statistics.median(round_trip(link, False, locked) for _ in range(3000))
            print(f"probe locked={locked!s:5} link {link:2} ms: on {on:5.1f} off {off:5.1f} diff {on - off:5.1f}")
    waits = []
    for _ in range(5000):
        ts, t = ticks(), random.uniform(200, 4000)
        waits.append(held(ts, t) - t)
    print(f"typed key wait: mean {statistics.mean(waits):.1f} max {max(waits):.1f}")
    for jitter in (0.5, 1.5, 3.0):
        share = {}
        for on in (True, False):
            kinds = [kind(pair_gap(on, jitter)) for _ in range(20000)]
            share[on] = {k: kinds.count(k) / len(kinds) for k in ("one read", "held", "passed", "none")}
            print(f"pairs jitter {jitter} on={on!s:5} " + " ".join(f"{k} {v:.3f}" for k, v in share[on].items()))
        for show, hide in ((6, 2), (6, 4), (8, 4)):
            off, on = share[False], share[True]
            ev_off, ev_on = off["held"] + off["passed"], on["held"] + on["passed"]
            false_show_h = 3600 * ev_off / runs_needed(off["held"] / ev_off, show)
            show_s = runs_needed(on["held"] / ev_on, show) / ev_on
            false_hide_h = 3600 * ev_on / runs_needed(on["passed"] / ev_on, hide)
            print(f"  show {show} hide {hide}: off false shows/h {false_show_h:.3g}; on: shows after {show_s:.0f} s, false hides/h {false_hide_h:.3g}")
```

---

## Sources (all read 2026-12-12)

OpenSSH release notes:

- [R1] OpenSSH 9.5: "add keystroke timing obfuscation to the client …
  sending interactive traffic at fixed intervals (default: every 20ms)
  when there is only a small amount of data being sent. It also sends
  fake "chaff" keystrokes for a random interval after the last real
  keystroke"; the ping extension: https://www.openssh.org/txt/release-9.5
- [R2] OpenSSH 9.6: "when deciding whether to enable the keystroke
  timing obfuscation, enable it only if a channel with a TTY is active";
  and the Terrapin fix, "allowing the attacker to disable a subset of
  the keystroke timing obfuscation features introduced in OpenSSH 9.5":
  https://www.openssh.org/txt/release-9.6
- [R3] Release notes, all versions: https://www.openssh.org/releasenotes.html
- [R4] OpenSSH 9.8, "Logic error in ssh(1) ObscureKeystrokeTiming": in
  9.5 to 9.7 "both fake and real keystroke packets were being sent
  unconditionally": https://www.openssh.org/txt/release-9.8
- [R5] OpenSSH 10.0: "don't start the ObscureKeystrokeTiming mitigations
  if there has been traffic on a X11 forwarding channel recently":
  https://www.openssh.org/txt/release-10.0
- [R6] OpenSSH 10.1: "ssh(1) and sshd(8) will switch between the
  interactive and non-interactive IPQoS values depending on the type of
  SSH channels open at the time"; and "fix delay on X client startup
  when ObscureKeystrokeTiming is enabled":
  https://www.openssh.org/txt/release-10.1
- [R7] OpenSSH 9.7: "fix the multiplexing "channel proxy" mode, broken
  when keystroke timing obfuscation was added":
  https://www.openssh.org/txt/release-9.7
- [R8] OpenSSH 10.4: "fix several bugs that incorrectly classified bulk
  traffic as interactive": https://www.openssh.org/txt/release-10.4

Manual pages:

- [M1] ssh_config(5), the order of sources ("command-line options",
  then "user's configuration file"; "the first specified value will be
  used") and `ObscureKeystrokeTiming` ("should try to obscure
  inter-keystroke timings from passive observers of network traffic";
  "for interactive sessions, ssh(1) will send keystrokes at fixed
  intervals of a few tens of milliseconds and will send fake keystroke
  packets for some time after typing ceases"):
  https://man.openbsd.org/ssh_config.5#ObscureKeystrokeTiming
- [M2] sshd_config(5) at 10.6p2, no such keyword:
  https://github.com/openssh/openssh-portable/blob/V_10_6_P2/sshd_config.5
- [M3] ssh(1), `-G` ("print its configuration after evaluating Host and
  Match blocks and exit") and `-S` ("the string "none" to disable
  connection sharing"): https://man.openbsd.org/ssh.1

OpenSSH source, openssh-portable at tag `V_10_6_P2` unless noted:

- [C1] `send_chaff()`: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/clientloop.c#L511-L530
- [C2] `SSH_KEYSTROKE_TIMING_FUZZ` and `set_next_interval()`: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/clientloop.c#L107-L108 and https://github.com/openssh/openssh-portable/blob/V_10_6_P2/clientloop.c#L532-L567
- [C3] `obfuscate_keystroke_timing()`, its static state at L577–578 and the missed intervals at L665–673: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/clientloop.c#L569-L675
- [C4] Arming the socket for writing: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/clientloop.c#L707-L714
- [C5] Main loop: no packing while rekeying, `channel_did_enqueue`, interactive mode: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/clientloop.c#L1570-L1584 and https://github.com/openssh/openssh-portable/blob/V_10_6_P2/clientloop.c#L1636-L1640; `c->client_tty = 1` on a pty request: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/clientloop.c#L2750
- [C6] Default interval and decoy times: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/readconf.h#L234-L236
- [C7] Parsing (`interval:`, 1 to 1000) and `ssh -G` output: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/readconf.c#L2471-L2510 and https://github.com/openssh/openssh-portable/blob/V_10_6_P2/readconf.c#L3649-L3661
- [C8] `ssh_packet_have_data_to_write()` and `ssh_packet_interactive_data_to_write()` (`< 256`): https://github.com/openssh/openssh-portable/blob/V_10_6_P2/packet.c#L2252-L2278
- [C9] PING answered with PONG in the transport layer: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/packet.c#L1928-L1944
- [C10] `ssh_session2_open()`: `in = dup(STDIN_FILENO);`, and a TTY session halves its window and packet size: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/ssh.c#L2212-L2240
- [C11] `channel_tty_open()`, `channel_classify()` and the bulk patterns: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/channels.c#L1034-L1049, https://github.com/openssh/openssh-portable/blob/V_10_6_P2/channels.c#L397-L410 and https://github.com/openssh/openssh-portable/blob/V_10_6_P2/channels.h#L85-L88
- [C12] `x11_channel_used_recently()`: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/channels.c#L5488-L5506
- [C13] `ControlMaster`: the master receives the client's descriptors and sets up the session: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/mux.c#L394-L397 and https://github.com/openssh/openssh-portable/blob/V_10_6_P2/mux.c#L1451-L1452
- [C14] OpenSSH 9.5, interactive mode from the TTY request: https://github.com/openssh/openssh-portable/blob/V_9_5_P1/clientloop.c#L2717-L2718
- [C15] master, the same obfuscation code (clientloop.c 1.439, 2026-12-12): https://github.com/openssh/openssh-portable/blob/master/clientloop.c
- [C16] Rekey limits, "a 1GB limit for small blocksizes", and incoming blocks counted: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/packet.c#L1055-L1071 and https://github.com/openssh/openssh-portable/blob/V_10_6_P2/packet.c#L1104-L1109
- [C17] Nagle: `apply_qos()` sets `TCP_NODELAY` only on a TCP socket, from start-up: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/packet.c#L2281-L2295, https://github.com/openssh/openssh-portable/blob/V_10_6_P2/packet.c#L443-L461 and https://github.com/openssh/openssh-portable/blob/V_10_6_P2/ssh.c#L1334; forwards' connections: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/channels.c#L4785-L4786; `ProxyCommand` over pipes: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/sshconnect.c#L237
- [C18] `channel_check_window()`: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/channels.c#L2493-L2516
- [C19] Open bulk channels counted: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/channels.c#L2749
- [C20] OpenSSH 9.5, waiting for the tick: https://github.com/openssh/openssh-portable/blob/V_9_5_P1/clientloop.c#L661-L663
- [C21] chacha20-poly1305's 8-byte blocks: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/cipher.c#L105-L106
- [C22] Session window and packet defaults: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/channels.h#L224-L225

Local evidence:

- [L1] Sashwire's source on main as of 2026-12-12: `RoundTripProbe`,
  `ShowFlow+RoundTrip`, `ShowFlow+Loop`, `ShowFlow.readInput`,
  `ShowFlow+Input` (`deliver`), `ShowInbox.post`, `FrameOutput`,
  `ShowTimings`, `WindowTitle`, `ShownWindow`, `HelpText`,
  `OSLogTimingLog`; the designs
  `docs/superpowers/specs/2026-12-07-terminal-round-trip-design.md` and
  `docs/superpowers/specs/2026-12-11-splits-design.md`.
