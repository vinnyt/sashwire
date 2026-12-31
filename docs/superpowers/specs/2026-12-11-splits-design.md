# Splits (issue 15) — design

- Date: 2026-12-11. Issue 15 (milestone 1.2). Builds on issue 10 (resize
  the shared window to fit its pane), described here as the baseline.
- Status: ready for planning. The owner's decisions are binding; calls
  made for the owner, or in this design, are marked and open to change.
- File:line pointers are to `main` at 84f565d (issue 10 merged, pull
  request 39) and shift as code changes. Files are under
  `Sources/<module>/`. "Spec" is
  `docs/superpowers/specs/2026-11-30-casement-design.md`.

## Intent

Show several Mac windows at once in one `sashwire` run, each in its own
pane. Prefix `|` or `-` splits the focused pane, the new pane opens with
the picker, and keys and clicks go only to the focused pane. Every pane
that shows a window keeps that window fitted to its own size (issue 10).

Why: it is the main thing the single-pane view can't do. It is the
spec's goal 3 (spec :46-48), and the README lists it as not done yet.

## Goals

1. Prefix `|` splits the focused pane right, `-` below; the new pane
   takes focus and opens with the window picker.
2. Prefix arrows and `o` move focus; prefix `x` closes the focused pane.
3. Several panes live at once over one connection, input reaching only
   the focused pane.
4. Each window fitted to its pane, at once, on split, close and
   terminal resize.
5. A run with one pane looks and behaves as in 1.1.

## Non-goals

- Zoom: a pane filling the terminal for a while.
- Resizing or equalising splits. Even halves only, so three panes side
  by side are 50/25/25.
- Starting with several panes, or named layouts: issue 41.
- One capture stream per window shared by panes or runs: issue 9.
  Splits don't need it: a run shows a window in one pane at a time.
- Adaptive frame rate or scale: issue 8.
- Rebinding keys, or changing the 4-pane warning: issue 7.
- The text menu (prefix `m`) and per-pane fps in title rows (issue 14).

## Anti-goals (failure even if it works)

- A stray key ends a multi-pane setup. With more than one pane, only
  prefix `q` ends the run.
- Typing lags in the focused pane because other panes are busy. The
  spec's target (about 150 ms keystroke echo at 20 Mbit/s and 30 ms
  round trip, spec :108-111) holds in the focused pane while the other
  panes show mostly still windows.
- A window left resized on the Mac after its pane closes, moves to
  another pane, or the run ends, beyond issue 10's known limits
  (spec :373-378).
- One pane's drawing erases or covers another's: images, title rows,
  picker text.
- Any change to a one-pane run of 1.1, other than prefix `|`, `-`, `o`,
  `x` and the arrows now acting, and the help listing them.

## Constraints

- **AGENTS.md:** TDD with the failing test shown first; Swift Testing
  only; no warnings, none silenced; no force unwraps; macOS APIs only
  behind protocols we own, tested with fakes; original code only;
  `scripts/test.sh`, ≥ 95% line coverage per module.
- **Security rules:** never log keystrokes or window contents; every
  string from another app reaches the terminal only through
  `TerminalText.fitted(_:toCells:)`, now fitted to the pane's columns.
- **SwiftLint `strict: true`:** files ≤ 400 lines, type bodies ≤ 250,
  function bodies ≤ 50, complexity ≤ 10. At or near the limit:
  `ShareController.swift` 400, `PaneLayout.swift` 399,
  `PickerText.swift` 389, `ShowFlow+Switch.swift` 372, `ShowFlow.swift`
  362, `ShowInbox.swift` 353. Split a file before adding to it.
- **The 1.0 key promise** (`PrefixKeys.swift:51-54`): after the prefix,
  `|`, `-`, `o`, `m`, `x` and unmodified arrows do nothing, so binding
  them changes no key; every other key goes with ⌘ (`:162`). Splits use
  only these; `m` stays kept for the text menu.
- **Targets** (spec :108-111): at 20 Mbit/s and 30 ms round trip, about
  150 ms keystroke echo and ≥ 10 frames/s for a still window. They
  apply to the focused pane.
- **Terminals:** Ghostty is the reference; iTerm2 3.7.9+ and the other
  Kitty-graphics terminals must keep working. Drawing uses the Kitty
  commands in use today (transmit and place, delete all), box-drawing
  characters and SGR dim, plus one command new to shipping code: delete
  by id (`a=d,d=I`). No colour.
- **Delete by id is unproven on some terminals** (decided in this
  design; open to change). The iTerm2 research leaves it to a hands-on
  test (`docs/research/2026-11-30-iterm2-graphics.md:331-332`).
  Increment 1 checks by hand that Ghostty, Kitty, WezTerm and iTerm2
  3.7.9+ honour it. On a terminal that doesn't, whenever one pane needs
  a whole redraw (a refit, prefix `w`, a close, back to the picker) the
  CLI redraws the whole terminal instead: delete all, then every pane.
  The pictures stay right; those moments send more data. How the CLI
  knows which terminals need this is left to the builder.

## Approaches

- **A. One connection carries several windows, protocol 2 (chosen by
  the owner).** Several shares per session; errors name their window;
  requests and replies carry ids. One handshake and peer check per run,
  as in the spec's architecture (spec :138-157); the wire is
  window-keyed already except for errors; request ids end the launch
  hold for every pane; one session knows the run's windows, so each
  capture can leave out the others. Cost: app and wire changes.
- **B. One connection per pane.** No app or wire change. Cost: a
  handshake and peer check per pane, readers merged in the CLI, errors
  unkeyed for good, a launch still freezing its pane for up to 20 s, and
  no way for the app to know which sessions are one run.
- **C. Hybrid:** one connection for lists and launch, one per shown
  window. A's wire work and B's merging both.

Why A: the owner's choice; it keeps one CLI to one socket, ends the
launch freeze, and makes same-app exclusion simple.

## Behaviour

### Keys

After the prefix (Ctrl-]):

- `|` splits the focused pane right, `-` below. The new pane takes focus
  and opens with the window picker. A split that would leave a half
  below 10 × 3 cells changes nothing; the title row says so briefly.
- Arrows move focus to the neighbour on that side, `o` to the next pane
  in reading order, by `PaneLayout`'s rules (`PaneLayout.swift:172-198`).
- `x` closes the focused pane, whatever it shows; its window is hidden
  and put back (issue 10). Its sibling takes the space and focus
  (`:158-170`). In the last pane `x` quits, like `q` (decided for the
  owner; open to change).
- `q` quits the run, every pane. `w`, `?` and the prefix twice work as
  in 1.1, in the focused pane.
- A prefix armed in one pane never acts in another: a focus change by
  the mouse disarms it.

Esc and Ctrl-C (owner): wherever 1.1 ends the run with them, they close
the focused pane instead, and quit only in the last pane. Those places
(`ShowFlow.swift:13-19`; `ShowFlow+Input.swift:100-139`, `:156-182`):
Esc in a picker with no window to go back to; Ctrl-C in a picker or
launch list, before a window's first frame, or while the pane waits for
the app's new window. Esc that goes back does so as in 1.1. In a shown
window both go to the window.

Leaving a pane, by key or click, releases every key and button its
window holds, as terminal focus lost does (`InputForwarder.swift:129-130`).

### What a pane shows

- **New pane:** the picker. It may show the run's latest list at once
  and refresh it; one list request serves every picker and hint.
- **Window goes away** (closed, stopped at the Mac, moved display,
  capture failed, setup unfinished): only that pane changes, as the one
  pane does in 1.1 (following the app's new window after a close, else
  its picker with the same notice and Esc). Other panes are untouched.
- **Stop all sharing** (menu): every pane goes to its picker with
  "Sharing was stopped at the Mac." **Remote viewing turned off** still
  ends the run, as in 1.1: no pane could show anything (decided in this
  design; open to change).
- **Same window in another pane** (owner): choosing it asks first, in
  the picker's notice row, for example "TextEdit is shown in another
  pane. Show it here? [y/n]". `y`: the other pane goes back to its
  picker, this pane shows the window, and the window refits here (the
  last two decided for the owner; open to change). `n` or Esc: stays in
  the picker; other keys do nothing. The CLI moves the share rather than
  hiding and showing it: the app sees only a `resize`, so the window
  refits once and is never put back in between (decided in this design;
  the person sees what the owner chose). Follow-new-window and the "+N
  window" hint skip windows other panes show.
- **Pane limit** (owner): 4 panes showing windows, counted from `show`
  until the pane goes back to its picker. Choosing a window for a fifth
  asks first, for example "A 5th window means more work for the Mac,
  more data over SSH and less smooth panes. Show it? [y/n]"; `n` stays
  in the picker. Decided for the owner (open to change): asked once per
  run, so after a `y` no pane asks again; no ceiling beyond the 10 × 3
  minimum; the 4 becomes a setting with issue 7. Moving a window never
  asks.
- A launch picks its window as in 1.1, then the two rules above apply.
  The app runs one launch at a time (`AppSession.swift:20-24`); another
  pane's launch meanwhile is refused in that pane, with today's message.

### Mouse (owner)

- A press anywhere in an unfocused pane (picture, letterbox, title row,
  picker) only focuses it and raises its window on the Mac (spec
  :312-313). Neither the press nor its release goes on.
- A press on a divider, which belongs to no pane
  (`PaneLayout.swift:211-215`), does nothing: this design's reading of
  "dividers only focus" (open to change).
- Wheel and pointer moves over an unfocused pane are ignored.
- A button pressed in the focused pane keeps going to it until released,
  clamped to its picture's edge as today. A press of another button in
  another pane meanwhile does nothing; one of the same button means its
  release was lost, so it moves focus.
- Under the help or the same-window question, a press in another pane
  does nothing: they read only their keys.
- In a focused picker pane, clicks and the wheel work as in 1.1, rows
  counted from the pane's top, not the screen's
  (`PickerKeys.swift:170-195`).
- Moving focus by keys raises the new pane's window too (decided in this
  design; open to change).

### Sizes (owner)

- Even halves only (`PaneLayout.swift:4-6`).
- Splitting a pane refits its window to the half at once; closing a pane
  refits its neighbours' windows; a terminal resize refits every shown
  window.
- A pane a terminal resize makes smaller than 10 × 3 (`isUsable` false,
  `LayoutTypes.swift:162-170`) keeps its window at its last size (no
  `resize`), draws no picture and says "too small" in its title row
  until it is large enough. With one pane, as in 1.1, nothing says so.

### Look (owner)

- **One pane:** exactly 1.1. No ●, no lines, no dimming.
- **Title rows:** the text (window title with hint or notice, or the
  picker's first row), then ● in the focused pane only, then a line to
  the pane's right edge; a line cell may lead, as sketched. The text is
  cut first, so ● always shows. Unfocused panes' titles are dimmed
  (SGR 2).
- **Lines, tmux-style:** a cell of a divider or a title row's line is
  heavy (━ ┃) where it borders the focused pane, thin (─ │) and dimmed
  elsewhere, with matching corners and tees where lines meet. Nothing
  along the terminal's edges, and nothing takes cells of its own:
  vertical lines are `PaneLayout`'s dividers; horizontal ones are title
  rows, since stacked panes have no divider row (`PaneLayout.swift:6-16`).
  So the title row just below the focused pane is heavy while its text,
  another pane's, stays dimmed (decided in this design; open to change).
- **Picker panes:** the picker fills the pane; its first row (title or
  notice) is the pane's title row.
- **Help** (prefix `?`) covers the whole terminal and lists the split,
  focus and close keys; any key closes it and every pane is redrawn.

Two panes, left focused; then three, top right focused:

```
━ Safari — GitHub ● ━━━━━━━━━━━━━━┱─ Notes — Groceries ───────────────
                                  ┃
          (live window)           ┃          (live window)
                                  ┃

─ Safari — GitHub ────────────────┲━ Notes — Groceries ● ━━━━━━━━━━━━━
                                  ┃
          (live window)           ┃          (live window)
                                  ┃
                                  ┡━ Terminal — build ━━━━━━━━━━━━━━━━
                                  │
                                  │          (live window)
                                  │
```

Thin lines and every title without ● are dimmed. In the second, the
heavy row over "Terminal — build" is Notes' lower border. The exact
characters are the builder's.

### Frame rate (owner)

- The focused pane draws every frame, up to the capture's 20 frames/s
  (`CaptureTypes.swift:134`).
- An unfocused pane draws at most one frame every 200 ms (about 5
  frames/s, below the spec's 10 on purpose); a newer frame replaces a
  waiting one. The app still sends at capture rate over the local
  socket: this saves SSH bandwidth, not Mac work.
- One frame slot per window, so a busy window never replaces another's
  frame. The inbox hands out other events first, then the focused
  window's frame, then the unfocused frame waiting longest once its
  200 ms have passed. That frame is drawn when its 200 ms pass even if
  nothing else arrives, so a pane never stops one frame short. A window
  that gains focus gets its waiting frame at once.

### Two windows of one app (decided for the owner; open to change)

Each share's capture also leaves out the windows the run's other panes
show; nothing moves on the Mac. The filter is already the app's windows
minus a list (`CaptureTypes.swift:90-94`), filled today for sheets,
panels and menus (`CaptureTracking.swift:75`, `:153`). A click landing
on a window left out is dropped (`FocusReport.swift:280`), and the
focused pane's window is raised before any press
(`InputInjector.swift:3-55`), so input still reaches the right window.
This keeps the owner's rule "Other windows of the same app are never
shown or take input" (spec :187-188).

## Protocol 2

### On the wire

Today (protocol 1, `SashwireVersion.swift:5`) `show` and `resize`
(`PaneSize`, `ControlPayloads.swift:75-90`), `hide`, `input` and `frame`
name their window, but `ErrorReply` is `{code, message}`
(`ControlPayloads.swift:190-202`), no reply names its request, and
`listRequest` and `appsRequest` have no body (`Message.swift:26-27`,
`:68-69`).

| Message | Protocol 1 | Protocol 2 |
|---|---|---|
| `hello` | version 1 | version 2; layout unchanged |
| `listRequest`, `appsRequest` | no body | `{"requestID": n}` |
| `launch`, `menuRequest` | payload | payload + `requestID` |
| `listReply`, `appsReply`, `launchReply`, `menuReply` | payload | `{"requestID": n, …}` with the payload |
| `error` | `{code, message}` | + `requestID` when it refuses a request; + `windowID` when it is about a window |
| `raise` (new, `0x13`) | — | `{"windowID": w}` |
| `show`, `resize`, `hide`, `input`, `frame`, `status`, `clientInfo` | unchanged | unchanged |

- The CLI numbers its requests from 1 in each run; the app only echoes
  the number.
- After the handshake every error carries exactly one id: `requestID`
  when it refuses a list, apps, launch or menu request; `windowID` when
  it refuses a `show`, `resize` or input, or ends a share. One with
  neither, such as a peer's refusal before the handshake, ends the run
  with its message, as today.
- A reply or error naming a request or window nothing waits for is
  dropped: its pane closed or left that window meanwhile.
- JSON bodies ignore unknown keys, so a later optional field (a
  frame-rate cap moved into the app, issue 8) needs no new version. This
  change does: a protocol 1 app replaces its share on every `show` and
  refuses a body on `listRequest`.

### Versions

No negotiation: as today, both sides must speak the same version.
Checked in the code: the app sends its hello first; each side's decoder
reads the version before anything else (`WireDecoder.swift:170-180`);
the app ends the session as `.versionMismatch`
(`AppSession.swift:183-194`); the CLI prints one line
(`AppLink.swift:40-48`, `CLIFailure.swift:151-159`):

- new CLI, old app still running: "Sashwire.app is older than this
  sashwire (protocol 1 vs 2). Quit Sashwire.app and open it again."
- old CLI (a copy outside the app), new app: "this sashwire is older
  than Sashwire.app (protocol 1 vs 2). Use
  Sashwire.app/Contents/Helpers/sashwire or reinstall the command-line
  tool." The app logs `.ended(.peerClosed)`, not `versionMismatch`: the
  old CLI's decoder fails on the app's hello, and it closes without
  sending one of its own (`AppSession.swift`, `read()`).

`list` and `launch` refuse the same way. Sparkle doesn't install while a
CLI is connected (spec :458-459), so no running session meets one.
Falling back to one pane with a protocol 1 app was rejected: CLI and app
ship in one bundle (decided in this design).

### The app

- **Several shares.** Today one: `SessionState.share`
  (`SessionState.swift:85`); "One window is shared at a time: another
  `show` replaces it" (`AppSession.swift:12-14`); `show` stops any share
  first (`ShareController.swift:32-40`); a `resize` for another window
  is ignored (`:42-56`); the teardown stops one share
  (`SessionState.swift:284-296`). Now shares are kept by window id,
  `show` adds one, and a `show` of a window the session already shares
  is that share's `resize`. The teardown stops every share side by side,
  but their windows are put back one Accessibility call at a time, so
  slow apps' put-backs add up against the 2 s stop limit
  (`AppServer.swift:44`).
  `ShareController.swift` is at 400 lines: split it first.
- **Keyed errors.** A share's end is unkeyed today
  (`ShareController.swift:294-306`; `SessionReplies.swift:27-30`,
  `:43-49`, `:110-125`). That error and refusals of `show`, `resize`
  and input carry the window's id; answers to requests echo its id.
- **Frames** need nothing: each share has its own one-frame `FrameSink`
  (`FrameSink.swift:29-43`), and many tasks may send on one connection,
  each message whole (`SashwireAppCore/Seams.swift:35-40`).
- **`raise(windowID)`.** Today nothing raises a window without input:
  `InputInjector` raises and confirms focus only before a key down,
  button down or scroll (`InputInjector.swift:3-55`). Now `AppSession`
  passes `raise` on: if the session shares the window, remote viewing
  is on and setup is finished, the injector raises it and confirms
  focus as before a key, within the same 300 ms, and posts nothing.
  Otherwise it is ignored.
- **Same-app exclusion.** The tracker gets the session's other shared
  window ids through a closure like `pane:` (`ShareController.swift:251`)
  and adds them to every filter it builds; a share starting or stopping
  wakes the others' trackers.
- No limit on shares per session (none on sessions either; the CLI asks
  before a fifth). One launch at a time stays. `FittedWindows`,
  `WindowFitter`, `ShareRegistry` and the menu (a row per share) don't
  change.

### The CLI

- **State.** Today `ShowGeometry` lays out one fixed `PaneID(1)`
  (`ShowGeometry.swift:50-52`) and `ShowState` has one `shown`, picker,
  launch list, help flag, ticker and request queue
  (`ShowState.swift:72-104`). Now `ShowState` holds a `PaneLayout`
  (finished and tested, `PaneLayout.swift:137-236`) and, per pane, a
  picker (window or launch list, notice, window to go back to) or a
  `ShownWindow`. Run-wide: input modes, terminal size, help, one ticker
  at the fastest interval any pane needs, requests, and the 5-pane
  answer. Sizes for `show` and `resize` and frame placements come from
  each pane's `PaneFrame`.
- **Drawing inside a pane.** Today title rows erase the whole line at
  row 0 (`ShownWindow.swift:78-94`, `TerminalControl.swift:128-142`),
  the picker draws every terminal row (`PickerText.swift:84-89`), and
  the help and redraws clear the screen (`HelpText.swift:17-25`,
  `ShowFlow+Loop.swift:185-208`). Now rows are padded to the pane's
  width, strings fitted to its columns, and the screen cleared only for
  whole-terminal redraws (terminal resize, layout change, help closing).
- **Images.** Today tiles have fixed ids, 32 + index
  (`FrameDrawing.swift:17-22`, `:106-107`), and a whole frame deletes
  every image (`a=d,d=A`, `:37-41`). Now each pane draws with ids from a
  band of its own, and a whole-frame draw deletes only the ids that pane
  drew last (`a=d,d=I`, `KittyGraphics.swift:158`); `a=d,d=A` only when
  the whole terminal is redrawn. The probe's id, 31, stays outside.
- **Slots.** Today the inbox has one frame slot and one window filter
  (`ShowInbox.swift:129-151`, `:180-181`, `:292-301`), and `LinkSender`
  one waiting resize for any window (`LinkSender.swift:21-22`,
  `:104-107`). Now a frame slot per window, handed out as Frame rate
  says, a set of shown windows, and one waiting resize per window.
- **Requests and errors.** Today replies are matched by order, every
  message is held while a launch waits up to 20 s
  (`PickerRequests.swift:3-11`), and errors are classed by code and by
  what waits (`ShowFlow+Switch.swift:157-206`, `:286-323`). Now replies
  match by id, nothing is held, and one list request is still out at a
  time. An error with a `windowID` goes to the pane showing it and is
  handled there by code as 1.1 does (`ShowFlow+Switch.swift:254-286`).
- **Input.** Today the prefix lives in each window's forwarder and,
  apart, in `PickerKeys` (`PickerKeys.swift:46-58`, `:89-95`). Now
  `PrefixKeys` decides `|`, `-`, arrows, `o` and `x` the same way for
  pickers and windows. Input goes to the help if open, else the focused
  pane; the mouse is routed by `PaneLayout.pane(atColumn:row:)`, a held
  button staying with its pane. A focus change releases what the pane
  left holds and sends `raise`.
- **Cleanup.** Today it hides one window (`ShowFlow+Cleanup.swift:56-59`).
  Now every shown window, all within one `hideTimeout` (`:9-11`).

## Window fitting with splits (issue 10)

Baseline: each share's `WindowFitter` fits its window, one fit at a
time, newest wins (`WindowFitter.swift:13-41`). `FittedWindows` is
app-wide, per window id: the first share fits the window, a later share
(another run) is scaled until it is the only one left, and the last to
leave puts the window back (`FittedWindows.swift:4-21`).

- Each pane sends its own `resize`; a split, close or terminal resize
  sends one per window it changes. A run shares a window once, so the
  two-share rule applies only between runs, unchanged.
- **Moving a window to another pane** is only a `resize`: the record and
  the frame from before the first fit stay, and the window refits once.
- **Closing a pane, sending it to its picker, or ending the run:**
  `hide` (or the teardown); the window goes back to its frame from
  before the first fit unless another run still shows it. Issue 10's
  limits stay (spec :373-378).

## Security

- **New things the app trusts:** request ids, which it only echoes;
  several shares per session, each in the menu with its SSH label as
  today; `raise`, only for a window the session shares, under the
  gates input has, posting no event. A signed CLI in an SSH session can
  already open many sessions and raise a shared window by sending it a
  key, so nothing reaches further than before. Nothing new is exposed:
  no listener; logs hold only `SessionEvent`s.
- **Strings:** titles, app names (the same-window question too) and
  notices go through `TerminalText.fitted(_:toCells:)` at the pane's
  width; text and images stay inside their pane.
- The same-app exclusion keeps windows the person didn't pick out of a
  pane's picture and input.

## Increments

One pull request each, tested on its own; the main spec and README
change with the pull request that changes what they describe.

`main` stays releasable after every increment, so a 1.1.x fix can ship
at any time (decided in this design; open to change). Splits stay off
in release builds, with prefix `|` and `-` doing what they do in 1.1,
until increments 3 to 6 have all merged; the last of them turns splits
on. Dev builds can turn them on earlier for hand checks, by a switch
the builder chooses that a release build can't set.

1. **Panes inside, one on screen (refactor; nothing visible changes).**
   CLI: one-pane `PaneLayout` in `ShowState`, geometry from `PaneFrame`,
   drawing bounded to the pane, image id bands, frame and resize slots
   per window. Tests: 1.1's behaviour tests pass; nothing drawn outside
   a pane; two windows' frames and resizes both kept.
2. **Protocol 2 and several shares (nothing visible changes).** Wire,
   app, CLI id matching and keyed errors, no launch hold. Tests: changed
   messages round-trip; protocol 1 refused both ways; with fakes, two
   `show`s make two shares, `hide` stops one, one capture ending names
   its window and leaves the other, Stop all sharing sends a keyed error
   per share, the teardown puts back every window, `raise` is gated and
   posts nothing; the CLI matches replies out of order and sends input
   while a launch waits. May land as 2a (ids, keyed errors) and 2b
   (several shares, `raise`), both before a release.
3. **Splits by keyboard — meets issue 15's Done-when.** Prefix keys, the
   new pane's picker, keys only to the focused pane (the mouse outside it
   dropped), Esc and Ctrl-C rules, per-pane errors, the same-window
   question, refits, `raise` on focus, ● and dimmed titles, the help,
   cleanup of every window, README bindings. Tests: split, refused
   split, close, last pane, focus moves; keys reach only the focused
   pane, a prefix never acts across panes, leaving releases held input;
   one window's error changes only its pane; `y` and `n`; one pane's
   drawing keeps another's images; hostile titles fitted to the pane.
   By hand: two windows side by side in Ghostty over SSH from another
   machine, both live, input reaching only the focused one.
4. **Mouse across panes,** as in Mouse; tested in cell and pixel modes.
5. **Look and cost:** lines, "too small", the unfocused frame cap, the
   5-pane question. Tests: line weight per cell for several layouts;
   one pane draws as 1.1; unfocused frames at most every 200 ms and the
   last one drawn; the question once per run. By hand: focused echo with
   another pane busy, at 20 Mbit/s and 30 ms.
6. **Same-app windows (app),** any time after 2. Tests: each tracker's
   filter holds the other shares' windows and follows them.

## Left to the builder

- Line and junction characters, and the wording of notices and
  questions (their shape is decided above).
- Pane id allocation and the image id band size.
- Whether a split or close redraws the whole terminal or only the panes
  that changed.
- How the inbox wakes for an unfocused frame's 200 ms.
- Where the prefix state lives, given it never acts across panes.
- Whether the picker marks windows other panes show.
- Whether the app runs `show` off its request loop, as it does
  `launch`, if focused input is measured waiting behind another pane's
  `show`.
- If busy unfocused panes break the echo target: holding unfocused
  frames briefly after a key (no wire change); otherwise issue 8.
- Timings and the timing log per pane or per run; the new message's
  name.

## Done when

- Issue 15: two windows side by side in Ghostty over SSH, both live,
  input only to the focused one; layout, focus and keys tested (increment 3).
- All increments merged; a one-pane run behaves as 1.1; every window is
  put back when its pane closes and when the run ends; the README's
  bindings and the main spec's Terminal UX, Input and Protocol sections
  describe splits and protocol 2.
