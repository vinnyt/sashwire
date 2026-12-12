# Sashwire: a hint when SSH is holding keystrokes

Research date: 2026-12-12. Scope: issue 24 (show a hint while OpenSSH's
`ObscureKeystrokeTiming` holds what the terminal sends). No code was
changed. OpenSSH was read on the web: the latest release, 10.6p2
(2026-11-05), unless a line names another; its obfuscation code is the
same on master as of 2026-12-12. I checked every release's notes since
9.5 for changes to it [R3], and read Sashwire's code on main [L1]. Keys
such as [C3] point to the list at the end. "Inferred" marks what I
reasoned from the code rather than read.

## Recommendation (short)

1. **The current probe can't see the clock.** Its round trip starts when
   the question is written, a moment that has nothing to do with the SSH
   client's clock. So the hold is mixed with the link's own delay, and no
   single round trip, or 5-second min, average or max, can be split
   into the two.
2. **OpenSSH does treat the terminal's answers as keystrokes.** They
   reach `ssh` on its standard input, where typing comes from, and
   nothing tells them apart [C10], [C5], [C3].
3. **The README's advice is off.** "The difference is what it costs
   you" isn't so. The probe's answer waits for the clock from a fixed
   point, so the on/off difference depends on the link's delay modulo
   20 ms: from about 0 to about 18 ms. A key you type waits 0 to 22 ms,
   about 10 ms on average, whatever the link (section 2).
4. **Rule: question pairs.** While typing, ask a second status question
   10 ms after the first. Not held, the answers come back about 10 ms
   apart. Held, the client sends them in one tick or one tick apart
   (18 to 22 ms), never 10 ms apart. The link's delay is in both answers
   and cancels. Count only "one tick apart" as held: frames in flight
   can bunch two questions into one read with the setting off too. Show
   the hint after 6 held pairs in a row; hide it after 2 pairs that came
   back as asked (section 3.4).
5. **Hint:** `  SSH holds keys, prefix ?` in the shown window's title
   row (the focused pane's, under splits). The key help then says what
   is held, the trade-off, and the README section. Nothing tells anyone
   to turn the setting off.
6. **Measure first.** The rule's numbers come from a model and a
   simulation, not from a link. Section 7 has the owner's steps: today's
   build first, then a dev build that logs the pairs' gaps.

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
  counted from when the last one fired, not from a fixed grid [C3].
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

  Output from the server doesn't stop it: every test is on what the
  client sends (inferred: no condition reads incoming data). Idle time
  does, through the decoy deadline.
- **What waits.** While active, the client doesn't ask to write to its
  socket until the tick: `(*pfdp)[1].events = (oready && …) ? POLLOUT :
  0` [C4]. So everything it would send waits, keys, terminal answers,
  other channels' data, window adjustments (inferred: the hold is on the
  connection's socket, not on a channel). X11 traffic in the last second
  lifts the hold [C3], [C12], [R5].
- **Decoys.** When a tick is due and nothing waits, the client sends
  `SSH2_MSG_PING` with "PING!", sized like a channel data message of one
  byte [C1]. Only if the server advertised ping support
  (`KEX_HAS_PING`) [C1], which came with 9.5 [R1]. sshd answers PONG in
  its transport layer [C9]; decoys never reach a channel or the pty.
  Clients 9.5 to 9.7 sent decoys even with real keys queued, which made
  them useless; 9.8 fixed it [R4]. The holding was the same throughout.
- **Which sessions.** Since 9.6, "enable it only if a channel with a TTY
  is active" [R2]; the test is `channel_tty_open()` [C11], and a session
  that requests a pty sets `client_tty` [C5]. Since 10.1 the client
  switches the connection to non-interactive while any "bulk" channel is
  open [R6], [C5]. Channels with a TTY are never bulk; without one, port
  forwards (`direct-*`, `forwarded-*`, `dynamic-*`), `tun-*`, `x11-*`,
  `session*` and `stdio-forward` are [C11]. So an `sftp`, or a forwarded
  port with traffic, on the same connection keeps the hold from starting
  and stops it once anything waits to go out (inferred from [C3], [C5],
  [C8]). In 9.5, interactive mode was set once, from the session's TTY
  request [C14].
- **Shared connections.** With `ControlMaster`, the master receives the
  new session's terminal file descriptors and opens the session itself
  [C13]. So the master's setting applies to every session it carries,
  until it exits (inferred).
- **What the Mac can see.** The CLI reads the pty; sshd writes each
  channel data message to it. While the hold is active, what the client
  sent in one tick arrives together, and ticks arrive 18 to 22 ms apart
  plus the link's jitter (inferred). The first key after a pause arrives
  unheld. Decoys never arrive. Nothing tells the Mac the setting
  (inferred: no message carries it, and sshd has no keyword [M2]). So the
  CLI can only infer the hold from timing.

## 2. What Sashwire's round trip measures today

**What is sent.** After a key press goes to the app
(`RoundTripProbe.keySent`), at the end of that loop turn, the show may
ask: the key is at most `keyFreshness` (0.5 s) old, at most one question
a second, one out at a time, another after 2 s without an answer
(`RoundTripProbe.mayAsk`). The question is DSR 5, `CSI 5 n`
(`TerminalControl.statusQuery`). `FrameOutput.ask` writes it after any
frame write under way and notes the time its write begins.

**What comes back.** `CSI 0 n`, parsed as `.statusReport`.
`ShowFlow.takeStatusReports` takes it out of the input first and times
it from the oldest question out, at the moment its read reached the
inbox (`eventPostedAt`). At most 8 are kept; one out over 5 s is
dropped.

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

**Can the probe see the clock? No.** Inferred from [C3] and the probe,
checked with a small simulation [L2]:

    key leaves ssh on a tick T0 ─► read on the Mac ─► question written
      δ later ─► answer reaches ssh after a round trip L (the link's,
      plus the terminal's time to answer) ─► held until the next tick
      ─► read on the Mac

    round trip = k × P − δ, where k = ceil((L + δ) / P), P ≈ 20 ms

The question follows a key, and the key left on a tick, so the answer
waits for the clock from a fixed point, not a random one:

| Link round trip L | On (median) | Off (median) | Difference |
|---|---|---|---|
| 2 ms | 18.9 ms | 2.5 ms | +16.4 ms |
| 10 ms | 18.8 ms | 10.5 ms | +8.3 ms |
| 18 ms | 20.0 ms | 18.5 ms | +1.5 ms |
| 30 ms | 38.8 ms | 30.5 ms | +8.3 ms |
| 41 ms | 58.7 ms | 41.5 ms | +17.2 ms |

(Simulated [L2], δ 0.3 to 2 ms, no jitter.) A key typed at a random
moment waits 10.1 ms on average, at most 21.6 ms [L2]. Consequences:

- A link with an 18 to 20 ms round trip, setting off, gives the numbers
  of a LAN with it on. The min, the average and "a floor near 20 ms"
  can't tell them apart.
- The on/off difference isn't what typing costs. It is what the probe's
  answer costs, which depends on the link.
- A frame write ahead of the question makes δ large and the round trip
  small, even while held.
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
- **False negatives:** links near a multiple of 20 ms (simulated, a
  18 ms link: +1.5 ms); questions behind a frame write.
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
are never 10 ms apart. Both answers cross the same link, so its delay
cancels.

**Classing a pair.**

| g | Class |
|---|---|
| 16 to 25 ms | held |
| 6 to 14 ms | passed (came back as asked) |
| both in one read, or anything else | no evidence |
| anything else written between the two questions | discarded |

Both answers in one read count for nothing: with the setting off, two
questions queued behind frame bytes on the way down can arrive together
too (inferred).

**Why the random lead.** The question follows a key, which left on a
tick. On a steady link the pair would land at the same point of the
clock each time: on a 3 ms link, in one tick every time (simulated
[L2]), so never evidence. A lead of 0 to 20 ms spreads it: about half
the pairs split across a tick.

**Deciding.** Show the hint after 6 held pairs in a row (a passed pair
resets the run); hide it after 2 passed pairs in a row. Pairs that are
no evidence or discarded change nothing.

**Expected numbers** (simulated [L2], one-read pairs left out):

| Jitter per hop | Off: passed | Off: held | On: held | On: passed |
|---|---|---|---|---|
| 0.5 ms | 1.00 | 0.00 | 0.50 | 0.00 |
| 1.5 ms | 0.80 | 0.03 | 0.46 | 0.00 |
| 3 ms | 0.49 | 0.16 | 0.35 | 0.04 |

At one pair a second while typing, the hint shows after about 12 s of
typing with the setting on. With it off and 3 ms of jitter per hop,
6 held in a row has a chance of about (0.16 / 0.65)⁶ ≈ 2 × 10⁻⁴ per
start.

**Fake-stopwatch tests.**

- Unit, on a pure value type in the style of `RoundTripProbe`: pairs
  answered 20 ms apart (also 18 and 22) six times → shown; 10 ms apart
  any number of times → never; one read → no change; a frame written
  between the questions → discarded; two passed after showing → hidden.
- Flow, with `ShowRig`, `FakeStopwatch` and `FakeSleeper`: type a key,
  see both questions written 10 ms apart, answer them 20 ms apart on the
  stopwatch, six times a second apart → the title row has the hint;
  answer 10 ms apart → it never does. The lead comes from an injected
  source the test fixes.

**False positives.**

- A terminal that answers on a render tick near 20 ms (inferred; not
  known for any terminal). The owner's off runs check Ghostty only.
- Heavy Wi-Fi jitter (table above).
- A network that schedules sends up on a 20 ms grid, such as some
  cellular links (inferred, unchecked).
- A second `ssh` in the chain (SSH to a host, then on to the Mac): the
  hold is real, but the setting to change is on the middle host, not on
  the machine you sit at.

**False negatives.**

- `interval:N` far from 20 ms: N of 10 or less passes as not held; with
  N of 80, pairs come back in one read or 80 ms apart, no evidence.
  People who set an interval chose it.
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
`RoundTripProbe` would keep one pair out, not one question; the logged
round trip stays question 1's.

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

- Title: `  SSH holds keys, prefix ?`: 26 cells, the same shape as
  `  +2 windows, prefix w` (22). Both: 48.
- Cut the window title first. Add the hold hint only if the title keeps
  at least 8 cells after both hints (the number is the owner's);
  otherwise leave it out and keep the window hint.
- At 80 columns, one pane, the title keeps 32 cells. In a pane about 39
  columns wide (two side by side at 80), the hold hint fits only
  without the window hint.
- It is our own fixed text, like `WindowTitle.hint`. It rides in the
  suffix that `WindowTitle.row` fits with the row through
  `TerminalText.fitted`, so nothing from another app enters it.
- If the owner wants the README named in the title:
  `  SSH holds keys, see README` (28 cells).

### 4.4 Pointing to the README, with the trade-off

While the hold is seen, the key help (`HelpText`, prefix `?`) gets four
lines, each fitted to the width:

    SSH is holding keys (about 10 ms each)
    so the network can't see when you type,
    passwords included. Before changing that,
    read README: SSH's keystroke timing obfuscation.

38, 39, 41 and 48 cells. The title says only that keys are held. The
help states what the hold protects in the same breath as it points to
the README section, and never says to turn it off. The README section
states the trade-off next to the setting already.

### 4.5 When it goes away

- After 2 passed pairs in a row.
- Not when typing stops: no new evidence changes nothing, and the
  setting can't change during a connection. The cases that lift the
  hold (paste, X11, a bulk channel) show up as passed pairs.
- Optional (owner): hide the title hint for the rest of the run once the
  help has been opened, keeping the help's lines. Nothing is kept across
  runs.

## 5. Done when (proposed details)

The issue's three points stand. In more detail:

- Unit and flow tests as in section 3.4: answers 20 ms apart show the
  hint, 10 ms apart never do, on `FakeStopwatch` readings.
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
  difference is what it costs you": not so (section 2). Suggested: the
  difference shows that keys are held; a key you type waits about 10 ms
  on average either way.
- Add: with `ControlMaster`, a changed setting applies once the shared
  connection has closed (inferred from [C13]).
- Add: since OpenSSH 10.1, an `sftp` or a busy forwarded port on the
  same connection lifts the hold while it lasts (inferred from [C5],
  [C11], [R6]).
- The help will name the section "SSH's keystroke timing obfuscation";
  renaming it means changing `HelpText` too.

## 7. By-hand checks for the owner

Only the owner does these. Agents never run `ssh`, read or edit SSH
configuration, or run the app. Sashwire never changes SSH settings; you
do, in your own file. The timing log stays off disk: watch it, never
redirect it to a file.

**Once, on the machine you sit at:**

1. `ssh -V`. The setting exists from 9.5.
2. `ssh -G example-host | grep -i -E '^(obscurekeystroketiming|controlmaster|controlpath) '`.
   `-G` prints the configuration "and exit[s]" [M3]. Expect
   `obscurekeystroketiming yes`.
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
lines' `min` and of their `avg`. Leave `max` out: frames in flight rule
it. Expected from section 2: on a link much faster than 20 ms, `min`
near 15 to 20 ms with the setting on, near the ping time with it off; on
slower links, a difference anywhere from about 0 to 18 ms. A small
difference on a fast link means the model is wrong somewhere: report
it. Why 3 runs: each line averages at most 5 round trips, each held 0 to
20 ms; 30 or more lines should put the median within a couple of
milliseconds (inferred).

**Then, with a dev build that logs the pairs** (proposed line part:
`answer pair gaps min … ms, max … ms`, numbers only, no count), repeat
steps 5 to 9 and check:

11. Off: gaps between 6 and 14 ms, on every link. Note any line whose
    min is under 2 ms (both answers in one read): if that never happens
    with the setting off, one-read pairs could count as held, and the
    hint would come twice as fast.
12. On: gaps under 2 ms or between 18 and 22 ms, never between 6 and
    14 ms. If the 18 to 22 ms gaps spread wider on Wi-Fi, widen the held
    band to match.
13. One off run in each other terminal you care about (kitty,
    WezTerm, iTerm2). Gaps near 20 ms with the setting off would mean
    that terminal answers on a beat, and the rule would mislead there.

## 8. What the owner must decide

1. The rule: question pairs (3.4), the key-gap fallback (3.3), or no
   hint until there are numbers.
2. A dev build that logs the pairs' gaps, before thresholds are fixed;
   and, after step 11, whether one-read pairs count.
3. The title text: `prefix ?` with the help's lines, or `see README`.
4. Narrow titles: which hint goes first, and the title's minimum cells
   (8 proposed).
5. Lifetime: until 2 passed pairs only, or also hidden once the help has
   been opened.
6. The README corrections in section 6.

---

## Sources (all read 2026-12-12)

OpenSSH release notes:

- [R1] OpenSSH 9.5: "add keystroke timing obfuscation to the client …
  sending interactive traffic at fixed intervals (default: every 20ms)
  when there is only a small amount of data being sent. It also sends
  fake "chaff" keystrokes for a random interval after the last real
  keystroke"; the ping extension: https://www.openssh.org/txt/release-9.5
- [R2] OpenSSH 9.6: "when deciding whether to enable the keystroke
  timing obfuscation, enable it only if a channel with a TTY is active":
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
  SSH channels open at the time":
  https://www.openssh.org/txt/release-10.1

Manual pages:

- [M1] ssh_config(5), the order of sources ("command-line options",
  then "user's configuration file"; "the first specified value will be
  used") and `ObscureKeystrokeTiming` ("for interactive sessions, ssh(1)
  will send keystrokes at fixed intervals of a few tens of milliseconds
  and will send fake keystroke packets for some time after typing
  ceases"): https://man.openbsd.org/ssh_config.5#ObscureKeystrokeTiming
- [M2] sshd_config(5) at 10.6p2, no such keyword:
  https://github.com/openssh/openssh-portable/blob/V_10_6_P2/sshd_config.5
- [M3] ssh(1), `-G` ("print its configuration after evaluating Host and
  Match blocks and exit") and `-S` ("the string "none" to disable
  connection sharing"): https://man.openbsd.org/ssh.1

OpenSSH source, openssh-portable at tag `V_10_6_P2` unless noted:

- [C1] `send_chaff()`: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/clientloop.c#L511-L530
- [C2] `SSH_KEYSTROKE_TIMING_FUZZ` and `set_next_interval()`: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/clientloop.c#L107-L108 and https://github.com/openssh/openssh-portable/blob/V_10_6_P2/clientloop.c#L532-L567
- [C3] `obfuscate_keystroke_timing()`: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/clientloop.c#L569-L675
- [C4] Arming the socket for writing: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/clientloop.c#L707-L714
- [C5] Main loop, `channel_did_enqueue` and interactive mode: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/clientloop.c#L1584 and https://github.com/openssh/openssh-portable/blob/V_10_6_P2/clientloop.c#L1636-L1640; `c->client_tty = 1` on a pty request: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/clientloop.c#L2750
- [C6] Default interval and decoy times: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/readconf.h#L234-L236
- [C7] Parsing (`interval:`, 1 to 1000) and `ssh -G` output: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/readconf.c#L2471-L2510 and https://github.com/openssh/openssh-portable/blob/V_10_6_P2/readconf.c#L3649-L3661
- [C8] `ssh_packet_have_data_to_write()` and `ssh_packet_interactive_data_to_write()` (`< 256`): https://github.com/openssh/openssh-portable/blob/V_10_6_P2/packet.c#L2252-L2278
- [C9] PING answered with PONG in the transport layer: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/packet.c#L1928-L1944
- [C10] `ssh_session2_open()`, `in = dup(STDIN_FILENO);`: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/ssh.c#L2212-L2240
- [C11] `channel_tty_open()`, `channel_classify()` and the bulk patterns: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/channels.c#L1034-L1049, https://github.com/openssh/openssh-portable/blob/V_10_6_P2/channels.c#L397-L410 and https://github.com/openssh/openssh-portable/blob/V_10_6_P2/channels.h#L85-L88
- [C12] `x11_channel_used_recently()`: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/channels.c#L5488-L5506
- [C13] `ControlMaster`: the master receives the client's descriptors and sets up the session: https://github.com/openssh/openssh-portable/blob/V_10_6_P2/mux.c#L394-L397 and https://github.com/openssh/openssh-portable/blob/V_10_6_P2/mux.c#L1451-L1452
- [C14] OpenSSH 9.5, interactive mode from the TTY request: https://github.com/openssh/openssh-portable/blob/V_9_5_P1/clientloop.c#L2717-L2718

Local evidence:

- [L1] Sashwire's source on main as of 2026-12-12: `RoundTripProbe`,
  `ShowFlow+RoundTrip`, `FrameOutput`, `ShowTimings`, `WindowTitle`,
  `ShownWindow`, `HelpText`, `OSLogTimingLog`; the designs
  `docs/superpowers/specs/2026-12-07-terminal-round-trip-design.md` and
  `docs/superpowers/specs/2026-12-11-splits-design.md`.
- [L2] A short Python model of the client's clock as [C2] and [C3]
  describe it (intervals 18 to 22 ms, a per-burst offset, ticks counted
  from the last one), run on 2026-12-12 and not kept. It checks the
  reasoning; it measures nothing. The jitter in section 3.4 is Gaussian,
  per hop, on the way down and up.
