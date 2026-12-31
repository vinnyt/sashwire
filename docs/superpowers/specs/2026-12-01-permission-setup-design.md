# Permission setup window — design

Date: 2026-12-01. Ticket: E04-02 (CAS-25), permission status and
onboarding. Parent design: `2026-11-30-casement-design.md`.

## Intent

Setting Casement up must be dead simple (owner's words). Casement.app
needs two macOS permissions that only a person at the Mac can grant:
**Screen Recording** (to show windows) and **Accessibility** (to type and
click into them; arrives with slice 2). Today the app only fires macOS's
own Screen Recording prompt on first launch, and the menu shows "Screen
Recording not granted". People get stuck finding the right System
Settings page, finding Casement in the list, or noticing that Screen
Recording only takes effect after a restart.

The setup window walks the person at the Mac through each permission:
open the exact System Settings page, turn Casement on (or drag its icon
into the list), tick it off, move on.

## Goals

- A first-run setup window that takes someone from a fresh install to a
  working Casement with no reading of docs.
- One step per missing permission. Each step says in one line why
  Casement needs it, has one button, and ticks itself off within about a
  second of the grant.
- A floating helper beside System Settings with Casement's icon to drag
  into the list, for when Casement isn't listed.
- A Reopen step after Screen Recording, because macOS applies that grant
  only to a fresh launch.
- The window comes back by itself when a permission goes missing later,
  and is always reachable from the menu ("Set Up Casement…").

## Non-goals

- Granting anything automatically. macOS doesn't allow it. The person at
  the Mac flips the switch.
- Anything usable over SSH. The setup window is on the Mac's screen. Over
  SSH, the CLI says setup isn't finished and to finish it at the Mac,
  from the Casement menu (`2026-12-03-require-setup-design.md`).
- Installing the command-line tool (E04-09), login item (E04-01), keeping
  the Mac awake (E04-08).
- Localisation.

## Anti-goals

- Nagging. Someone who declines Accessibility mustn't get the window at
  every launch. (There is no view-only use since
  `2026-12-03-require-setup-design.md`.)
- Copying code. Open-source libraries for this drag helper exist; the
  project's rule is original code only.
- Stealing focus. The setup window never takes keyboard focus by
  itself: it comes to the front, and takes focus only when someone opens
  it from the menu or clicks it. No guessing whether someone is at the
  Mac.
- Asking for a permission Casement doesn't use yet. See "Accessibility
  step".

## Approaches

- **A. Step-by-step window plus a floating drag helper.** Chosen by the
  owner. Covers the case where people get stuck: Casement missing from
  the list.
- B. One checklist window, no drag helper. Simpler, but leaves the "not in
  the list" case to the user (click +, find the app).
- C. macOS's own prompts plus menu status lines. Almost nothing to build,
  and the confusing experience this replaces.

## Design

### Steps

The steps derive from the permissions now, not from saved progress:

1. **Screen Recording**, if not granted: "Casement needs Screen
   Recording to show your windows in a terminal." Button: **Open System
   Settings**.
2. **Reopen**, if Screen Recording was granted while this copy runs but
   isn't in effect yet: "Casement needs to reopen to use Screen
   Recording." Button: **Reopen Casement**.
3. **Accessibility**, if not granted and Casement has input (see
   "Accessibility step"): "Casement needs Accessibility to type and click
   into windows for you." Buttons: **Open System Settings**, and **Not
   now**, which only closes the window (the message and the rule changed
   in `2026-12-03-require-setup-design.md`: Casement can't be used until
   this is on).
4. **Remote Login**, if nothing on this Mac accepts SSH connections:
   "Turn on Remote Login so you can connect to this Mac over SSH."
   Buttons: **Open Sharing Settings** (General › Sharing), and **Skip**
   (for SSH set up some other way). No drag helper. Ticks off once a
   connection to this Mac's SSH port succeeds. The check needs no admin
   rights; the builder picks how (for example, connecting to
   127.0.0.1:22).
5. **Done**: "Casement is ready." Shows how to connect:
   `ssh <user>@<this Mac's name>` then
   `~/Applications/Casement.app/Contents/Helpers/casement show Safari`
   (the bundle path as installed). Button: **Done**.

Ticks: each step shows a check once done, its number in a filled circle
while current and in an outlined circle while still to come (drawn as
symbols, as in the sketch below; see "Visuals"). Above the steps, a
notice line says when a permission the person was sent to grant has
come on (see "Detecting grants").

```
┌────────────────────────────────────────────────┐
│ [icon] Set up Casement                         │
│        4 quick steps · Step 2 of 4             │
│ ( ✓ Screen Recording                         ) │
│ ╭ ❷ Accessibility                            ╮ │
│ │   Casement needs Accessibility to type and │ │
│ │   click into windows for you.              │ │
│ ╰   [Open System Settings]  Not now          ╯ │
│ ( ③ Remote Login   to connect over SSH       ) │
│ ( ④ Ready                                    ) │
└────────────────────────────────────────────────┘
```

A done step is one line, its check and name; the current step is a
tinted card with its message and buttons; a step still to do shows its
reason. "Visuals" has the details.

### Open System Settings

The button:

1. opens the exact page:
   - `x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture`;
   - `x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility`;
   - or whatever macOS 15 and 26 need, verified on both at build time;
2. shows the drag helper;
3. remembers (in the app's defaults) that the person was sent to grant
   that permission, so the window can announce the grant (see
   "Detecting grants").

It never asks macOS for the permission (`CGRequestScreenCaptureAccess`,
or `AXIsProcessTrustedWithOptions` with the prompt option): asking
raises macOS's own "would like to record this computer's screen" alert
over the setup window. So macOS doesn't add Casement to the list
beforehand: the person drags the helper's icon into the list, or adds
Casement with the list's **+** button, then turns it on.

**Changed in December 2026, for macOS 27.3 and later.** System Settings'
lists take no drag there, so setup does ask for Screen Recording, moves its
window clear of the alert, and rings the app's row on the page. Finding the
row needs control of System Settings, so that step comes first. Setup never
turns the switch on itself.

The person can also let the app control only the apps they choose. Setup
recommends full access, says that it covers data the app doesn't need and
that the limit to shown windows is the app's own,
and takes chosen apps if the person wants it so (**Use Chosen Apps**). Other
apps, and every Open and Save panel, are then view-only, and the terminal says
so. Setup doesn't ask again until it is opened from the menu.

### Drag helper

A small floating panel. It:

- doesn't take focus;
- stays above System Settings and shows on all Spaces;
- is placed just outside System Settings' window when its frame can be
  read, or beside the setup window otherwise.

It shows Casement's icon and: "Drag this icon into the list, then turn
Casement on." with, on a quieter line, "Already listed? Just turn it
on." Dragging the icon drags Casement.app's bundle as a file. The panel
closes when the step ticks off, when System Settings closes, or with
its close button.

### Detecting grants

While the window is open, the app reads both permissions about once a
second and updates the steps.

- Accessibility (`AXIsProcessTrusted`) changes live.
- Screen Recording's preflight can keep reporting "not granted" until
  relaunch. A Screen Recording grant counts once
  `CGPreflightScreenCaptureAccess` says so, or the shareable-content list
  can be read. The builder confirms which works on macOS 15 and 26.
- If no reliable live signal exists, the Screen Recording step shows
  **Reopen Casement** next to **Open System Settings**, with "Turned it
  on? Reopen Casement to use it." After reopening, the grant reads true
  and the step ticks off.

**Changed in December 2026.** After a reopen the window comes back on the
Screen Recording step, says that it is on, and about a second later goes on
to the next step. Every page change is one movement: the finished step
ticks off and closes as the next one opens, and the window's top edge stays
where it is. With Reduce Motion on, the page changes at once.

When a permission the person was sent to grant is in effect, the window
announces it above the steps, one line each (a green check, then the
first sentence in bold over the second):

- "Screen Recording is on." over "Casement can now show your windows."
  Screen Recording is in effect once preflight says granted with no
  reopen pending, so in practice at the launch after the grant: a grant
  seen while this copy runs shows the Reopen step instead.
- "Accessibility is on." over "You can now type and click into windows."
  Accessibility is in effect as soon as it reads granted, but only once
  Casement has input.

The check runs at launch, on every poll and when the menu opens. Each
grant is announced once: it then leaves the remembered set. The notice
stays until the next button press, until the window closes, or until
another step becomes current. As a notice first appears, a short burst of
confetti in Casement's colours (about 1.5 s, falling from the top of the
window) plays once, without sound, taking no clicks or focus; redraws of
that notice don't replay it, and with Reduce Motion on it doesn't play.

### Visuals

The owner chose design A2 from the setup mockups (2026-12-01): checklist
cards in Casement's teal, with finished steps collapsed to one line. The
mockup (`setup-mockup/index.html` in the task notes) draws every state
in light and dark; its key values:

- **Window:** 460 points wide, transparent title bar with the title
  hidden (VoiceOver still reads "Set up Casement"), a translucent
  backdrop. A header shows Casement's icon, "Set up Casement" and "3
  quick steps · Step 1 of 3"; Reopen takes Screen Recording's number
  and isn't counted, so the count doesn't jump.
- **Cards** (12-point corners, 8 apart): a done step is a green check
  and its name; a step to do is its number in an outlined circle, its
  name and its reason; the current step is a teal-tinted card with its
  number in a filled teal circle, its message, any detail, one filled
  teal button (its way forward) and link-style "Not now" or "Skip". Once
  System Settings was opened for Screen Recording, Reopen Casement is
  the filled button and Open System Settings an ordinary one beside it.
- **Ready:** a large green check over "Casement is ready.", then each
  command in its own monospaced box with a Copy button that copies the
  whole command and reads "Copied" for about 1.5 s.
- **Grant notice:** a green card above the steps.
- **Drag helper:** a translucent card with only a close button;
  Casement's icon in a dashed teal ring, lifting a little under the
  pointer.
- **VoiceOver:** each mark is read as "Done", "Current step" or "To
  do"; a one-line row is one element ("Done: Screen Recording"); a Copy
  button names its command and announces "Copied" once pressed.
- **Colours** (light / dark), the mockup's values, since the mockup
  isn't in the repository:
  - accent `#1F7A8C` / `#1A7F93`; links `#155E6C` / `#5CC8D6`;
  - done green `#1E9E45` / `#30D158`;
  - the current card: the accent at 14% / 24%, its edge at 34% / 44%;
  - other cards: black at 4% / white at 5%, their edge black at 5% /
    white at 6%;
  - the grant notice: the green at 13%, its edge at 40%;
  - a command's box: white at 78% / black at 22%, its edge black /
    white at 10%;
  - the helper's dashed ring: the accent at 70%, filled at 7%.

  Text uses the system's label colours.

### Reopen

Casement quits and starts again from its bundle. The new copy must start
only after this one has released the socket: the server refuses a second
Casement (`anotherCasementRunning`). Reopening must therefore wait for
this process to exit before launching the new copy. After reopening, the
setup window opens again at the next missing step.

### When the window opens

- **At launch:** when any permission is missing, except Accessibility
  after "Not now".
- **After a grant comes on:** at launch, or when the menu opens, if a
  permission the person was sent to grant is now in effect. The window
  comes to the front without focus, even when no step is missing, and
  shows the notice above the current step (Remote Login, or Ready
  "Casement is ready.").
- **When the grant goes missing while running:** when the menu or a
  request finds Screen Recording, or an Accessibility the person didn't
  decline, revoked.
- **When a remote request needs a missing permission:** the CLI gets
  `setupNeeded`, which says to finish setup at the Mac from the Casement
  menu (Casement menu › Set Up Casement…), as the person may have closed
  the window (`2026-12-03-require-setup-design.md`). The window comes to
  the front without taking focus, so nobody's typing is interrupted.
- **When the CLI started the app:** same as at launch. The window comes
  to the front without focus. The CLI starts Casement in the background
  (`LaunchPlan` runs `/usr/bin/open -g`), so the app itself doesn't take
  focus either.
- **From the menu:** "Set Up Casement…" is always there. The
  "Permissions: Screen ✗" line opens it too.

"Not now" is remembered (in the app's defaults) until the person opens
setup from the menu, or a remote request needs Accessibility. The window
then shows again, without taking focus.

### Accessibility step

Casement.app can post keys and clicks since slice 2's PR 2, but none
reach it until the CLI forwards them in slice 2's PR 3. Until then:
- the Accessibility step is hidden, so setup never opens its page;
- the menu shows no Input mark;
- an awaited Accessibility grant isn't announced.

One switch in CasementAppCore turns all three on, and slice 2 flips it.
Even then Casement never asks macOS for Accessibility: like Screen
Recording, the step opens its System Settings page, shows the drag
helper and awaits the grant (see "Open System Settings").
Replaced by `2026-12-03-require-setup-design.md`: Casement serves
nothing, `show` and `list` included, until Accessibility is granted too,
and there is no view-only use. The window comes forward once per run of
refusals, not on every retry.

### Menu

The permissions line becomes "Permissions: Screen ✓ Input ✓", as in the
parent design. A missing permission shows ✗ and opens the setup window.

### Code layout

Code is split by the project's rules:

- **CasementAppCore** (gated, tested with fakes):
  - the step list;
  - when the window opens;
  - the "Not now" rule;
  - the reopen decision;
  - all text.
- **CasementMac** (thin AppKit and system adapters):
  - the window and the drag panel;
  - the permission readers;
  - opening System Settings;
  - finding System Settings' window frame;
  - the relaunch.
- **CasementApp:** wiring only.

`PermissionReading` gains `accessibility()`.

## Constraints

- macOS 15 or later; verified on macOS 26.6.2 only (no macOS 15 Mac).
- Original code only; TDD; Swift Testing; macOS APIs behind protocols we
  own; no force unwraps; no warnings.
- The Done step's user and Mac names appear only in AppKit labels;
  nothing in setup reaches a terminal.
- The app must stay responsive with no permissions at all.
- Visibility: new types internal unless the app target needs them.
  Widening any existing private member needs the owner's approval.

## Left to the builder

- Window and panel layout, sizes, fonts, colours (standard AppKit look);
  superseded by the owner's choice in "Visuals".
- The exact System Settings URLs and grant-detection method. Verify them
  on macOS 26 (the owner's Mac). Write the macOS 15 paths from Apple's
  documentation, and mark them unverified in the pull request until
  someone runs them on macOS 15.
- How to read System Settings' window frame for placing the helper, and
  the fallback placement.
- The relaunch mechanism, as long as the new copy starts only after this
  one has exited.
- The polling interval, within "about a second".

## Owner decisions (2026-12-01)

- Remote Login is a setup step, with Skip.
- Accessibility can be declined with "Not now".
- A remote request that needs a missing permission brings the setup
  window to the front on the Mac, without taking focus.
- The design is approved; build it alongside slice 2's input.
- (Slice 2, recorded here for reference) The prefix stays Ctrl-]; Ctrl-]
  then q quits a show.

## Owner decisions (2026-12-01, live test)

- No macOS permission alert. **Open System Settings** only opens the
  page and shows the drag helper; Casement never asks macOS for a
  permission. Accepted consequence: Casement isn't listed until the
  person drags it in or adds it with **+**.
- After a grant, the setup window says so: when Casement launches and a
  permission the person was sent to grant is now on, the window comes to
  the front without focus with a success line, even when nothing is
  missing. Doing the same when the menu opens was a controller ruling,
  not the owner's (see "Calls made without the owner").
- The window's look: design A2 from the setup mockups (see "Visuals").

## Calls made without the owner

- The window never takes focus by itself, whatever opened it; no
  detection of someone at the Mac.
- The Accessibility step stays hidden until input exists.
- Verification on macOS 26 only.
- (Live-test amendment) A Screen Recording grant is announced only once
  it is in effect, after a reopen; while it waits for one, the Reopen
  step shows instead. Without input, an awaited Accessibility is not
  announced (nothing types or clicks yet) and stays remembered.
- (Live-test amendment, controller ruling) The notice also goes when the
  window closes, and opening the menu after a grant came on brings the
  window to the front as a launch does. A permission stays awaited until
  it comes on, also after the window closes, so macOS's own "Quit &
  Reopen" still leads to the notice.
