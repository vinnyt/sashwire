# Casement — design

> This design predates the rename to Sashwire, so it uses the old name.
> It is the long-term plan: its "v1" is that plan, not the 1.0.0
> release. The [README](../../../README.md) says what 1.0.0 does.

- Date: 2026-11-30
- Status: draft, under review
- Working name: **Casement** (a hinged window). Rename freely before the repo goes public.

## Intent

Use individual GUI app windows on your Mac from anywhere you can SSH,
inside the terminal you already use. SSH in, pick a running app's window
(or launch an app), and that one window appears live in the terminal via
the Kitty graphics protocol. Type and click into it. A configurable key
combo splits the terminal so a second window sits beside the first.

No VNC, no Screen Sharing, no extra network port, nothing to install on
the machine you're sitting at. The Mac is assumed logged in and awake.

**Why.** The owner wants this for their own Mac and as a public
open-source project. The unit is the **individual window**, not the
desktop. The owner hasn't described a specific day-to-day use; this
design assumes windows are used interactively (typing and clicking), not
only watched.

**Why not krd.** [krd](https://github.com/zzjcool/krd) (MIT, Swift)
paints the Mac's desktop, or one window at a time, into a terminal over
SSH. It differs in two ways that matter here:

1. It is one binary that captures from inside the SSH session. On macOS
   26 that only works if Screen Recording is granted to
   `/usr/libexec/sshd-keygen-wrapper`, after which every SSH session on
   the Mac can record the screen.
2. Its unit is the desktop. It has no side-by-side windows.

Casement is window-first and keeps both permissions on one signed app.

## Goals (v1)

1. From an SSH session on the Mac: list running apps and their windows;
   launch an app by name.
2. Show one window live in a terminal pane; send keyboard and mouse input
   to it.
3. Splits: a prefix key, then a key, opens a new pane beside (or below)
   the current one with a window picker in it. Move focus between panes,
   close a pane. Prefix and bindings are configurable.
4. A menu bar app on the Mac that holds the permissions and shows what is
   being shared and to which SSH session, with "Stop all sharing", an
   "Allow remote viewing" off switch, and permission status.
5. Shipped as a Developer ID-signed, notarized app with Sparkle updates.
   The command-line tool ships inside the app and updates with it.
6. Public GitHub repo, GPL-3.0.

## Non-goals (v1)

- Whole-desktop mirroring (krd covers it).
- Audio.
- Clipboard sync. Candidate for v2 (OSC 52 out, bracketed paste in).
- Terminals without the Kitty graphics protocol (no Sixel or iTerm2
  image fallback).
- Running inside tmux or screen on either end.
- Hosts other than macOS. Mac App Store distribution.
- Other user accounts on the Mac. The login window and lock screen.
- Someone physically using the Mac while windows are shared. The owner
  confirmed the Mac is unattended; Casement raises windows, moves the
  pointer and resizes windows freely.
- Headless Macs, or closed laptops with no external display.

## Anti-goals (failure even if it works)

- Requiring Screen Recording or Accessibility to be granted to
  `sshd-keygen-wrapper`, a terminal app, or anything except Casement.app.
- Opening any network listener. SSH is the only way in.
- Sharing that is not visible in the menu bar.
- An update that silently drops permissions or kills a live session.
- Touching windows or posting input when nothing is being shared.

## Constraints

- **Host:** macOS 15+, universal binary (Apple Silicon + Intel). Dev Mac
  runs 26.6.
- **Language and tests:** Swift. Tests use Swift Testing (`@Test`,
  `#expect`), never XCTest. Tests are written first and seen failing.
- **Client terminal:** must speak the Kitty graphics protocol. Ghostty is
  the reference terminal; Kitty, WezTerm and Konsole should work, and
  iTerm2 3.7.9 or later through its own Kitty graphics support (earlier
  versions leak memory when images are redrawn). iTerm2's inline-image
  protocol is not used: see `docs/research/2026-11-30-iterm2-graphics.md`. Use the
  Kitty keyboard protocol and SGR-pixel mouse reporting (mode 1016) where
  the terminal offers them.
- **Transport:** everything crosses SSH as text; image data is base64.
  Bandwidth is the main performance limit.
- **Permissions:** on macOS 26, TCC charges Screen Recording and
  Accessibility to the *responsible process*. Casement.app runs as a
  login item in the GUI session, so it is its own responsible process.
  No process inside the SSH session ever calls capture or input APIs.
- **Signing:** Developer ID Application certificate (present on the dev
  Mac), hardened runtime. The same identity on every release, or macOS
  asks for the permissions again.
- **Mac state:** an unattended Mac that is logged in, awake and unlocked,
  with a display (built-in with the lid open, or external). The owner's
  Mac is a MacBook Pro (M2 Max) kept awake with Caffeine; its screen
  locks immediately when the display sleeps. Casement never unlocks the
  Mac. If it is locked, panes say "Mac is locked". Spike E02-01 confirms
  what capture and input do in that state.
- **Performance target (v1 done):** at 20 Mbit/s with 30 ms round trip,
  typing in a text editor shows each keystroke within about 150 ms, and a
  mostly static window holds at least 10 frames/s. Slower links degrade
  (lower frame rate, scale, colour) but aren't tuned for in v1.

## Built from scratch

All code is original. krd is cited only as prior art: no code from it is
copied, translated or adapted, and builders don't consult its source.
Ideas come from Apple's documentation and the published protocol specs
(Kitty graphics, Kitty keyboard, xterm control sequences).

## Approaches considered

1. **Build our own: menu bar app + bundled CLI (chosen).** The app holds
   the permissions and does capture and input; the CLI in the SSH session
   draws, splits and handles keys. Clean permission story and window-first
   design. Cost: rendering work krd has already tuned (tile diffing,
   colour reduction, adaptive rate) is built again, from scratch.
2. **Fork krd and add the app, Sparkle and splits.** Starts with tuned
   rendering, but krd captures from the SSH session itself, so adding the
   helper means rebuilding its core, and the fork must track a project
   that changes weekly.
3. **Contribute upstream to krd.** Least work, but krd's author decides,
   and a menu bar app with Sparkle conflicts with krd's "one binary,
   nothing to install" stance.

Chosen: 1. Recommended to the owner and not objected to; the owner's
emphasis on individual windows rather than the desktop supports it.

## Architecture

```
 machine you sit at                     the Mac
 ┌──────────────┐   ssh   ┌──────────── SSH session ───────────────┐
 │ Ghostty      │ ◀─────▶ │ `casement` CLI                          │
 │ (Kitty gfx)  │         │  panes, prefix keys, picker             │
 └──────────────┘         │  tile diff + Kitty encode               │
                          │  key/mouse parse                        │
                          └──────────────┬──────────────────────────┘
                                         │ Unix socket (0600, same UID)
                                         │ ↑ frames + dirty rects
                                         │ ↓ input, show/hide, list, launch
                          ┌──────────────┴──── GUI login session ───┐
                          │ Casement.app (menu bar, login item)      │
                          │  ScreenCaptureKit per-window streams     │
                          │  CGEvent input, AX raise/resize/move     │
                          │  app list + launch, status menu, Sparkle │
                          └──────────────────────────────────────────┘
```

### Casement.app (menu bar, GUI session)

- `LSUIElement` menu bar app, registered as a login item
  (`SMAppService.mainApp`).
- Owns: ScreenCaptureKit window streams; input injection (CGEvent);
  window raise, resize and move (Accessibility API); listing apps and
  windows (NSWorkspace + SCShareableContent) and launching apps
  (`NSWorkspace.openApplication`); the status menu; Sparkle.
- Listens on a Unix domain socket at
  `~/Library/Application Support/Casement/casement.sock`. Directory mode
  0700, socket 0600. Checks the peer UID with `getpeereid` and rejects
  anything else.
- One `SCStream` per shared window. The stream captures the window's
  display filtered to **only that app's windows**, cropped to the shared
  window's frame (`sourceRect`). Because the app's menus, pop-up buttons,
  sheets, popovers and autocomplete lists are its own windows, they show
  up in the pane; other apps' windows covering it don't. Another window
  of the same app lying over the shared window shows too. While the
  app's focused window is its own Open or Save panel, on the shared
  window's display, the panel is captured with every other window of
  the app below the menu level left out, so its menus and lists show,
  and drawn centred over a dimmed, blurred picture of the window, at
  the window's size. A sheet of the
  shared window (or a sheet on it or on the panel) widens the crop to
  cover the window and the sheets; every other window of the app below
  the menu level that reaches past them is left out of the capture
  (since CAS-110, at any level but the menus below), and one lying over
  them still shows. Input goes to the panel or sheet.
  The owner's rule: "Other windows of the same app are never shown or
  take input", and other apps never take input. A click or scroll is
  posted only where the window server's own hit test finds the shared
  window, the panel or a sheet, or another window of the app that the
  picture shows and Accessibility finds to be a popover of those or any
  menu of the app (a window at the pop-up menu level); anywhere else, on
  another app's window at any level (the Dock, a status item, a banner,
  another app's menu) or another window of the app, it is dropped. The
  design falls short of the rule in places, such as another window of
  the app lying over the shared window still showing in the plain
  picture; its Known limits list each (CAS-89; see
  `2026-12-08-panels-in-shared-window-design.md`).
  The app's open menus, pop-up button lists and completion lists that
  touch the shared window, its sheets or the panel, or a menu that does
  (its windows in ScreenCaptureKit's list of on-screen windows, from
  the pop-up menu level up to, not including, the help level of
  tooltips), widen the crop too, the window's or the panel's, so they
  show whole; the app's other windows reaching past the window and its
  sheets, or the panel, stay out, and where no included window lies the
  picture is black (CAS-110; see
  `2026-12-09-whole-menus-in-share-design.md`). The tracker reads the
  window with its app's windows, and the panel or sheet, about once a
  second; every 100 ms while such a menu is open, asking for the panel
  or sheet only once a second then; about 30, 100 and 250 ms after a
  posted button press or release; and at once and 250 ms after a
  posted key up. Panels drawn by another process (Print, Share, Quick
  Look) aren't captured. Spike E02-06 verifies this.
- Sharing a window on another Space or minimised brings it onto the
  current Space first.
- Frames go to the CLI as raw pixels plus `SCStreamFrameInfo` dirty rects
  over the local socket. The app does no image encoding.
- Holds a display-sleep power assertion while anything is shared;
  releases it when sharing stops.
- "Allow remote viewing" off (persisted): listing still works; show and
  input are refused with a clear message to the CLI.

### `casement` CLI (inside the SSH session)

- Ships at `Casement.app/Contents/Helpers/casement`. A menu item
  "Install Command-Line Tool…" symlinks it into `/usr/local/bin` (admin
  prompt). A copy running from a read-only volume (a disk image) or
  translocated by macOS links nothing and asks to be dragged to
  Applications in Finder first, since the link would break once it is
  gone; setup's tool step says the same, and Ready shows it under a
  warning sign instead of the check, with no helper path and no
  confetti. A copy whose helper can't be read links nothing and says to
  reinstall. Homebrew's link counts as installed either way, while it
  leads somewhere and not into this very copy.
- Talks only to the socket; never calls capture or input APIs. If the
  app isn't running, it tries to start it (`open -a Casement`), otherwise
  prints how to.
- Until it takes over the terminal, waits at most 30 seconds for each of
  the app's answers (its hello, the window list, the installed apps, a
  launch): a little above the app's own 20-second launch limit. Past
  that it says the app didn't answer and exits with status 1, so a
  script never hangs on a stuck app. Once it has the terminal, no
  answer from the app is limited: a show waits for its first frame as
  long as it takes.
- Owns the terminal: raw mode, alternate screen, Kitty graphics output,
  key and mouse parsing, pane layout, prefix-key state machine, picker,
  one title row per pane.
- Encoding: split each frame into tiles, compare with what was last sent,
  send only changed tiles as Kitty images (zlib-compressed) placed at
  cell positions. Drop stale frames; never queue them. Adapt frame rate
  and scale to measured throughput.
- Detection: send a Kitty graphics `a=q` query followed by DA1; if no
  graphics reply arrives before the DA1 answer, say the terminal lacks
  Kitty graphics and exit. XTVERSION names the terminal for diagnostics.
- Pixel geometry: read cell size from `TIOCGWINSZ`; SSH PTYs may report
  zero pixels, so fall back to terminal queries (`CSI 14 t` / `CSI 16 t`).

### Protocol between CLI and app

- Length-prefixed messages; a version handshake first.
- CLI and app come from the same bundle, but a Sparkle update can leave a
  running old app with a new CLI, or the reverse. On mismatch the CLI
  says so in one line and tells the user how to recover.
- Protocol 2: the CLI numbers its requests from 1 in each run, and the
  app echoes the number in its reply, or in the `error` refusing the
  request. After the handshake every error names exactly one id:
  `requestID` for a refused list, apps, launch or menu request,
  `windowID` for a refused `show`, `resize` or input, or a share's
  end. The CLI drops a reply or error naming nothing it waits for; an
  error with neither ends the run. Nothing is held while a launch
  waits. Bodies ignore unknown keys. A session shares any number of
  windows, one share per window id: a `show` of a window it shares is
  that share's `resize`, and `hide` stops one. The teardown stops every
  share side by side, but their windows are put back one Accessibility
  call at a time, so slow apps' put-backs add up against the app's 2 s
  stop limit. `raise` raises a shared window and confirms its focus, as
  before a key, within 300 ms, posting nothing; it is ignored for a
  window the session doesn't share, while remote viewing is off, and
  until setup is finished. The CLI sends it when focus moves to a pane
  by keys, for the window that pane shows, once its first frame has
  come and unless it closed and the pane waits for the app's new one;
  a pane with its picker raises nothing. A moved share is a `resize`:
  when `y` answers the picker's same-window question, the window moves
  to that pane, and the CLI sends one `resize` for the new pane's size,
  no `show` and no `hide`. The app keeps its share and its fit. Asking
  sends nothing. Two panes hold one window id only while one waits for
  the app's new window since it closed: the app's errors about the
  window go to the pane that shows it again, the waiting pane sends it
  no `resize`, and a pane that lets it go hides it only when no other
  pane has its frames.

Wire format:

```
every message:  length UInt32 BE  (bytes after this field; ≥ 1)
                type   UInt8      (MessageType)
                body   length-1 bytes
hello  (0x01, frozen forever): version UInt16 BE, releaseLength UInt16 BE, release UTF-8
frame  (0x07): windowID UInt32, sequence UInt64, width UInt32, height UInt32,
               bytesPerRow UInt32, rectCount UInt16, rects (x,y,w,h UInt32 each),
               pixels (height × bytesPerRow bytes, BGRA8)
clientInfo (0x0F): JSON { sshClient: String? }, a display label only
listRequest (0x02), appsRequest (0x10): JSON { requestID }
launch, menuRequest, listReply, appsReply, launchReply, menuReply:
               JSON of the type's payload struct, plus requestID
error  (0x0E): JSON { code, message }, plus requestID or windowID
raise  (0x13): JSON { windowID }
others: body is JSON of the type's payload struct
```

A window entry in `listReply` and `launchReply` may carry `place`
(`"dock"`, `"hiddenApp"` or `"otherSpace"`), left out for a window on
screen; a peer that doesn't know the key ignores it, and an unknown
value is malformed. It needs no version change. `show`'s pane may carry
`bringHere` (`"agreed"`), left out unless the person agreed in the pane
to bring an off-screen window onto the Mac's screen; the app brings none
without it.

Limits (`WireLimits`): `maxControlBytes = 1 << 20`,
`maxFrameBytes = 64 << 20`, `maxFrameDimension = 8192`,
`maxDirtyRects = 1024`, `maxStringBytes = 4096`, `maxListWindows = 4096`,
`maxMenuEntries = 4096`, `maxMenuLevel = 16`, `headerBytes = 5`.

### Input

- **Keys:** the CLI parses Kitty keyboard protocol (legacy encoding as
  fallback) into key events with modifiers; the app posts CGEvents. Before
  posting, the app makes the target app frontmost and raises the window if
  it isn't already. When the app's focus is on its own Open or Save panel,
  or a sheet of the shared window, input goes there; if the app isn't
  frontmost, only the app is made frontmost: raising the window would
  cover the panel.
- **Mouse:** SGR-pixel coordinates in the pane → window points → global
  screen coordinates → CGEvent click, drag or scroll. Coordinates map
  onto the last picture sent; the terminal shows it a moment later, so
  a click made in that moment maps by the new picture. A click or
  scroll is posted only where the window server's hit test finds the
  shared window, its panel or sheet, a popover of those, or any menu of
  the app at the pop-up menu level, that the picture shows. A drag or
  release off the part of the window the button was pressed on is
  decided as a click there would be, and goes there if a click may land
  now, such as onto a menu the press opened; otherwise it stays on that
  part. A drag or release past the picture's edge is sent clamped to
  it and marked (`MouseEvent.isPastEdge`, an optional `"edge":"past"`
  key), and no other part may take its point. A release nothing may
  take goes up where the pointer last went, or at its press after a
  drag onto a menu or with a menu there, or, pressed on a menu, beside
  it where no menu lies, so it picks no item.
- **Cmd shortcuts:** the client terminal keeps many Cmd keys for itself
  (Cmd-C, Cmd-W…). When the terminal reports the Super modifier, forward
  it as Cmd. Fallback: prefix then a key sends Cmd+that key.
- **Focus:** only the focused pane gets keys. Clicking a pane focuses it
  and raises its window on the Mac. So does moving focus by keys: the
  prefix, then an arrow for the pane that way or `o` for the next pane
  (debug builds with splits on). Keys typed after one, in the same
  read, go to the pane focused then. Leaving a pane releases what it
  holds: its window gets the ups of every key and button it holds
  before the new pane's window is raised, and a prefix armed there is
  disarmed. A pane whose window closed and waits for the app's new one
  sends no ups, as the app let go of them when that share ended.
- **Without Accessibility** nothing is served, viewing included, until
  setup at the Mac is finished. Input that arrives once it is missing
  stops the share, and the CLI opens the picker with the message to
  finish setup. See `2026-12-03-require-setup-design.md`, which replaced
  "input is refused and viewing goes on".
- **Never posted:** Ctrl-Cmd-Q, Shift-Cmd-Q and Opt-Shift-Cmd-Q (they lock
  the Mac or log out, and it can't be unlocked remotely) and Opt-Cmd-Esc,
  matched by US key position: on a Mac with another layout they sit on
  other keys.
- **Released on stop:** every key and button Casement pressed is released
  when sharing of that window stops.

### Window sizing

When a window is shown or its pane changes size, the app resizes the real
window (Accessibility API) so its pixel size matches the pane, which
keeps text sharp. Windows with min/max sizes are scaled and letterboxed.
The original frame is restored when sharing of that window stops.

Decisions (2026-12-10):

- **Which window:** the one Accessibility finds for the shared window's
  number, as input focus does (`AXElements.sharedWindow`).
- **Size and place:** the pane's pixels over the display's scale, capped
  to the display's visible frame (no menu bar, no Dock). The window keeps
  its top-left corner; if the frame its app lets it take leaves the
  visible frame, only its position is set, moving it in as little as it
  must. A window whose minimum size is larger than the visible frame
  stays larger. The capture follows whatever size the app allowed,
  pixel for pixel, and the CLI scales the picture to fit the pane,
  centred.
- **Left alone:** a window whose size isn't settable, or that is in
  native full screen (`AXFullScreen`), keeps today's scale-and-centre
  and gets no write, not even at restore; the fit logs "window N keeps
  its size". One whose settability Accessibility can't read is asked
  again at the next fit.
- **One fit at a time:** pane changes during a fit wait; only the newest
  is applied.
- **Two shares of one window:** one record per window ID is shared by
  every session of the app. The first share of a window fits it and
  keeps its frame from before that fit. A later share while another
  share of the window remains doesn't fit it, and keeps scale-and-centre
  until it is the window's only share left; its next fit then fits the
  window. Only the last share to stop puts the window back. The record
  keeps the frame until the window is back, so a share that starts
  while it is put back keeps that frame too, and the put-back stops at
  its next try. A fitted frame is never kept as the original.
- **Stopping:** a share stops fitting before anything else stops, so
  no fit starts after; one already under way finishes its write, but
  doesn't move the window in. Then the window goes back to its
  frame from before the first fit, even if moved by hand since.
- **Putting back:** the frame read back must match within a point;
  otherwise it is tried again, three tries 0.2 s apart, meant to end
  inside the 2 s stop limit at quit (a slow app may be cut short). A
  window that has gone ends it. If every try fails,
  "window N not put back" is logged, and the frame is kept so the
  window's next share puts it back to it. The tries run in a task of
  their own, so a share that stops itself from a cancelled task, as when
  its capture ends, still waits between them.
- **Limits:** a crash leaves the window fitted; a quit puts it back only
  within the 2 s stop limit, with Accessibility on and the app
  answering; a dropped connection only once sshd notices. A window put
  in full screen after it was fitted can't be put back: the tries fail
  and are logged, and leaving full screen returns it to the fitted
  size.

### Terminal UX

- `casement` with no arguments: a picker of running apps and their
  windows, type to filter, Enter to show. A "Launch…" entry opens an app
  by name.
- `casement list`, `casement show <app | window id>`,
  `casement launch <app>` for scripts.
- Default prefix **Ctrl-]**. Ctrl-B (tmux's default) moves the cursor in
  Cocoa text fields; Ctrl-] is rarely used by Mac apps. After the prefix:
  - `|` split the focused pane right, `-` below; the new pane takes focus
    and opens with the picker
  - arrow keys move focus to the pane that way, `o` to the next pane
  - `w` reopen the picker in this pane (switch window)
  - `m` open the shared app's menu bar as a text menu in the pane, read
    and pressed through the Accessibility API (the real menu bar isn't
    part of the window, so it can't be captured)
  - `x` close the pane, quitting in the last; `q` quit, every pane
  - the prefix again sends the prefix key itself
  - `?` shows the bindings over every pane: the keys after the prefix
    that work, the pane keys only with splits on; any key closes it, and
    every pane is drawn again
- Esc and Ctrl-C close the focused pane where they would quit, and quit
  in the last one: Esc in a picker with no window to go back to; Ctrl-C
  in a picker or launch list, before the first frame of a window chosen
  there, or while the pane waits for the app's new window.
- Every other key, Ctrl-C included, goes to the shown window. In release
  builds, after the prefix, `|`, `-`, `o`, `x` and the arrows do nothing
  until splits are turned on; `m` waits for the text menu. In Kitty mode
  every real key arrives as a key event, so raw text taps are dropped
  unless they are Ghostty's keybinds or non-ASCII text (from an input
  method, dictation or the emoji picker): any other is the tail of a
  stalled sequence.
- Each pane has a title row. With several panes, the focused pane's ends
  in ● and the others' are dimmed; one pane has no mark.
- Panes don't follow new windows automatically. When the shared app opens
  a new window, the pane's title row shows a hint ("+1 window, prefix w").
- Config at `~/.config/casement/config.toml` on the Mac: prefix,
  bindings, frame-rate cap, quality.

```
┌ Safari — GitHub  ● 18 fps ───────┬ Notes — Groceries   4 fps ────────┐
│                                   │                                   │
│          (live window)            │          (live window)            │
│                                   │                                   │
└───────────────────────────────────┴───────────────────────────────────┘
  ● = focused pane
```

### Menu bar app (agreed with owner)

```
 ◉  (filled while sharing, hollow when idle)
 ┌─────────────────────────────────────┐
 │ Sharing 2 windows                   │
 │   Safari — "GitHub"   ssh 10.0.0.12 │
 │   Notes — "Groceries" ssh 10.0.0.12 │
 │ ─────────────────────────────────── │
 │ Stop all sharing                    │
 │ ✓ Allow remote viewing              │
 │ Permissions: Screen ✓  Input ✓      │
 │ Install Command-Line Tool…          │
 │ Check for Updates…                  │
 │ Quit                                │
 └─────────────────────────────────────┘
```

macOS also shows its own screen-recording indicator while capturing; it
can't be turned off but is out of view whenever the menu bar is hidden
(in full screen, or with the menu bar set to hide automatically).

The icon itself can be hidden (issue 46; see
`docs/research/2026-12-12-menu-bar-icon.md`). macOS puts a new item
where it chooses and hides those that don't fit: any full menu bar can
hide the app's, worst on a Mac with a notch. On macOS 26 the person can
also turn it off in System Settings › Menu Bar. Apple documents no way
to choose the place or to learn that the item is hidden, so the app
doesn't try:

- It makes the item through a protocol of its own (`MenuBarItem`,
  `StatusItemMaking`) and sets only its `autosaveName`, at once, to
  `Item-0`, AppKit's own name for an app's first item, so a place the
  person chose by ⌘-dragging is kept under one fixed name. Its
  `behavior` stays empty, so ⌘-dragging can't remove the icon.
- Nothing reads or writes AppKit's `NSStatusItem …` defaults, calls
  `removeStatusItem`, or judges visibility from occlusion, window frames
  or the window list.
- Setup's Ready step says where the icon is and how to make it visible:
  make room, then ⌘-drag it toward the clock; on macOS 26, check Allow
  in the Menu Bar.
- Opening the app again while it runs (Finder, Spotlight, `open`) brings
  the setup window to the front, without focus: the app can't tell the
  person's open from the CLI's background `open -g`. The CLI runs that
  only when its first connect finds nothing listening (ENOENT or
  ECONNREFUSED): after a failed claim, with the listener closed or the
  app quitting, with the socket file deleted, in a race with a launch,
  or with the listen backlog full. A socket that accepts never sets it
  off.

## Distribution and updates

- **License: GPL-3.0.** The owner doesn't want anyone selling it as
  their own product. GPL allows sale but requires the full source under
  GPL to go with any copy, so a closed paid version is not allowed.
  Sparkle (MIT) is compatible.
- **Signing and notarization:** Developer ID Application, hardened
  runtime, notarized with the owner's Apple developer account
  (`notarytool` keychain profile), stapled.
- **Sparkle 2:** EdDSA update key made with Sparkle's `generate_keys`;
  private key in the owner's keychain, public key in `Info.plist`.
  Appcast at a stable URL:
  `https://casement.homelab.digital/updates/appcast.xml`.
- **Release process:** one script run on the owner's Mac does build →
  sign → notarize → staple → archive → Sparkle-sign → appcast →
  Sparkle-sign the appcast → verify both signatures → the site's
  `updates/` folder → wait until the site serves it. Signing keys
  never go to GitHub. GitHub Actions only builds and tests pull requests.
- **No restart mid-session:** Sparkle postpones installing while any
  CLI is connected and installs once none is.

### Homebrew (planned; shapes decisions now)

The owner wants Casement installable with Homebrew eventually.

- **A cask, never a formula.** A formula builds from source, so the result
  isn't signed with the project's Developer ID. macOS would then ask for the
  permissions again after every upgrade, and the app would refuse the
  unsigned CLI (see Security). The cask installs the notarized release.
- **Own tap first:** `vinnyt/homebrew-tap`, installed with
  `brew install --cask vinnyt/tap/casement`. Submit to the official
  `homebrew/cask` once the project meets its notability rules.
- **One release artifact for both channels:** a universal, notarized,
  stapled `Casement-<version>.zip` under
  `https://casement.homelab.digital/updates/`, used by Sparkle and by the
  cask (version and SHA-256 in the cask).
- **The cask links the CLI** from inside the bundle:
  `binary "#{appdir}/Casement.app/Contents/Helpers/casement"`. No admin
  prompt. The menu item "Install Command-Line Tool…" stays for direct
  downloads and detects an existing Homebrew link.
- **The CLI resolves its own symlink** to find its app bundle (version
  check, starting the app), since it may run as
  `/opt/homebrew/bin/casement`.
- **Sparkle owns updates:** the cask sets `auto_updates true` so
  `brew upgrade` doesn't fight Sparkle, and uses `livecheck` with the
  Sparkle appcast, `https://casement.homelab.digital/updates/appcast.xml`.
- Cask also declares `depends_on macos: ">= :sequoia"`,
  `uninstall quit:` the bundle ID, and `zap` for
  `~/Library/Application Support/Casement`, `~/.config/casement`, and the
  app's preferences and caches.
- **Fixed identifiers, chosen now** (my call): app bundle ID
  `org.vinnyt.casement`, CLI signing identifier `org.vinnyt.casement.cli`.
  Changing them later would break permissions and the socket's signature
  check for existing users.

## Security

Casement.app holds Screen Recording and Accessibility. Anything that can
drive it can see windows and type into them, so the app must not become
a way around macOS's permission checks.

**Threats and answers**

| Threat | Answer |
|---|---|
| Remote attacker on the network | No listener. SSH is the only way in. |
| Another user account on the Mac | Socket directory 0700 and socket 0600 in the owner's home; peer UID checked with `getpeereid`. |
| Another program running as the owner, with no permissions of its own, connecting to the socket to capture windows or inject input | Two checks. The peer is identified by its audit token: XNU finds it through the PID that last used the peer's end of the socket at the time of the read (a forked child that sent last, until it exits), so the app reads it at once after `accept`, before anything else; the token then names that process even if its PID is reused, and its effective user must equal `getpeereid`'s, which keeps out other users. Its ancestors are found by parent PID: after the walk every child is read again and must still name the same parent, since a dead parent's children move to launchd before its PID can be reused, and no parent may have started after its child; any change refuses the connection (a debugger detaching is the known exception: see Remaining risk). The checks: (1) its code signature must be the Casement CLI signed with the project's Team ID and Developer ID certificate, and it must run with the hardened runtime and without `get-task-allow`, as the kernel reports them for the process, and have neither `disable-library-validation` nor `allow-dyld-environment-variables`; (2) it must be running inside an SSH session: an ancestor process runs `/usr/libexec/sshd-session` or `/usr/sbin/sshd` as root, matched by executable path, never by name. Every build enforces both; there is no bypass (dev builds are signed with the release identity). |
| Code injected into the signed CLI | The CLI is built with the hardened runtime and library validation, so `DYLD_INSERT_LIBRARIES`, unsigned plug-ins and debugger attachment are refused. |
| Socket path hijack or symlink tricks | On startup the app checks the directory's owner and mode with `lstat`, refuses to follow symlinks, and only removes a stale socket it owns. The CLI talks only to a listener with the owner's UID that satisfies Casement.app's code requirement; if another program holds the socket, the app says so in its menu and doesn't serve. |
| Window titles or app names containing escape sequences | Every string from another app is stripped of control characters before it reaches the terminal. |
| Malformed or hostile terminal input (keys, mouse, query replies) | The parser is bounds-checked, has no force-unwraps, and is tested with random and malformed byte streams. |
| Malformed socket messages | Version handshake first; maximum message size; frame dimensions and counts validated; unknown types rejected. |
| Tampered update | Sparkle checks the EdDSA signature and the Developer ID signature; appcast and downloads over HTTPS only. From the first signed-feed release (planned as 1.0.0) the appcast is EdDSA-signed too and required (`SURequireSignedFeed`), and the archive is verified before it is unpacked (`SUVerifyUpdateBeforeExtraction`). |
| Leaking what was seen or typed | Never log frame contents or key events: typed keys can be passwords. Logs hold session start/stop, window identity and errors only. |
| Sharing outlives the session | When the SSH session or socket closes, streams stop at once, windows are restored, and the power assertion is released. |

**Remaining risk (documented in SECURITY.md):** a program running as the
owner can give itself SSH access without a password, by adding a key to
`~/.ssh/authorized_keys` or a command to `~/.zshrc` or `~/.ssh/rc`, and
then run `ssh localhost …/casement show <app>` under its own pty. Both
checks pass: the CLI really is signed and really runs in an SSH session.
The visible signs are the menu bar entry, which shows a session the
owner didn't start when the entry itself is visible (the notch or a full
menu bar can hide it, and on macOS 26 it can be turned off: see Menu bar
app), and macOS's screen-recording indicator, which can't be turned off
but is out of view whenever the menu bar is hidden (in full screen, or
with the menu bar set to hide automatically). The entry's `ssh …` label
is read from the SSH server's own connection, so such a session shows
`(via this Mac)`, or, if the program relays through another host it can
reach (`ssh -A laptop ssh mac …`), that host, perhaps the owner's own
laptop. Only when the connection can't be read does the label fall back
to `SSH_CONNECTION`, which such a program can set, marked
`(unverified)`. The label is for display, never a security check.

A narrower one: the ancestry check trusts parent PIDs once each link is
re-read. When a debugger detaches (`PT_DETACH`), XNU hands the traced
process back to its original parent by plain PID, which may name another
process by then, so a program running as the owner that may debug other
processes can forge a parent link. Planned hardening: compare each
child's parent unique ID (`p_puniqueid`) with its parent's unique ID
(`p_uniqueid`), read with `proc_pidinfo`.

**Other rules**

- Hardened runtime; no entitlements beyond what's needed. App Sandbox is
  not possible, because posting input to other apps requires leaving it.
- The CLI has no entitlements and no permissions.
- One third-party dependency, Sparkle, pinned to an exact version with
  `Package.resolved` committed. Dependabot alerts on.
- Notary credentials and the Sparkle private key live only in the
  owner's keychain. Never in the repo, CI or logs.
- `SECURITY.md` explains how to report vulnerabilities privately (GitHub
  private advisories).
- Unsafe pointer code (pixel buffers, socket I/O) stays inside small,
  separately tested modules. Four exceptions: the capture adapter
  copies each frame out of its locked `CVPixelBuffer` with
  `Data(bytes:count:)`, and everything after that copy is tested;
  CasementCodeSign passes Security's out-parameters
  (`SecRequirementCreateWithString`, `SecCodeCopyGuestWithAttributes`,
  `SecCodeCopyStaticCode`, `SecCodeCopySigningInformation`) with Swift's
  inout-to-pointer `&`, and passes a running `SecCode` to
  `SecCodeCopySigningInformation` for its dynamic status with
  `unsafeBitCast` to `SecStaticCode` (in C both are pointers to the
  same `__SecCode` type, and the call takes either); and CasementMac
  passes Accessibility out-parameters (`AXUIElementCopyAttributeValue`,
  `AXValueGetValue`, `AXUIElementGetPid`,
  `AXUIElementIsAttributeSettable`) the same way, a point or size to
  `AXValueCreate`, which copies it, and typed text to
  `CGEvent.keyboardSetUnicodeString` as a Swift array; and
  `PixelConversion` (SashwireCore) passes a frame's bytes and the output
  buffer to Accelerate's `vImageConvert_BGRA8888toRGB888` from
  `withUnsafeBytes`, typing the read-only source as mutable because
  vImage uses one buffer type for both (it never writes the source).
  Every such pointer lives only for the call.

## Engineering practices

- **TDD for everything:** write the test, see it fail, write the
  smallest code that passes. Bug fixes start with a test that
  reproduces the bug.
- Swift 6 language mode, strict concurrency, warnings treated as errors.
  No suppressing warnings to get a clean build.
- `swift format` with a committed config, checked in CI.
- Small modules with one job each; capture, input and socket code behind
  their own types; the terminal layer never touches macOS APIs directly.
- Named constants for protocol values (escape codes, message types,
  limits); enums instead of boolean parameters; early returns over
  nesting; braces always.
- Conventional Commits; small pull requests; CI builds and runs all
  tests on every pull request; code review before merge.
- Public API documented briefly; README covers install, permissions,
  usage and the security model.

## Testing

- Core logic in a Swift package testable with `swift test`: Kitty escape
  encoding, tile diffing, key and mouse parsing, coordinate mapping,
  pane layout, prefix-key state machine, protocol framing and version
  handshake.
- A mock capture source (synthetic frames, fake window list) so the CLI
  and encoder run end to end without permissions or a GUI session.
- Every macOS API (ScreenCaptureKit, CGEvent, Accessibility, NSWorkspace,
  sockets) sits behind a small protocol we own; logic is tested against
  in-memory fakes, and production adapters stay thin.
- CI enforces: tests change with code (`no-tests-needed` label to opt
  out), ≥ 95% line coverage per module under `Sources/` (auto-discovered),
  warnings as errors. Details in `docs/TESTING.md`.
- Manual matrix: Ghostty over SSH from another machine on the LAN and on
  a throttled link.

## Risks to check first

Spike these before the main build; each can change the design.

1. **Locked screen and display sleep.** Does ScreenCaptureKit deliver
   window frames while the screen is locked or the display asleep? Does
   CGEvent input work while locked? If not, panes show "Mac is locked".
2. **Permission durability on macOS 26.** Do the grants survive Sparkle
   updates signed with the same identity? Does macOS re-prompt
   periodically (Sequoia did monthly; reports on 26.x are mixed)? A
   prompt on the Mac's screen can't be answered over SSH. Mitigation:
   the owner requests Apple's `com.apple.developer.persistent-content-capture`
   entitlement (offered for screen-sharing/VNC-style apps; request via
   Apple Developer › Contact Us › Development and Technical ›
   Entitlements). Approval time is unknown, and whether it works with
   Developer ID and suppresses the prompt must be confirmed. If granted,
   the app embeds a Developer ID provisioning profile and the release
   script changes. Fallback: the CLI says "macOS is asking for approval
   on the Mac's screen".
3. **Ghostty's Kitty graphics over SSH.** Which features work
   (compression, placements by id, deleting placements, many small
   images), and what throughput is achieved on LAN and a slow link.
   Ghostty 1.4.0 (October 2026) implements Kitty's animation-frame
   commands; iTerm2 does not, so the encoder must not depend on them.
   Check iTerm2 3.7.9+ in the same spike; partial updates likely need
   separate tile images. Verify.
4. **Cmd keys.** What Ghostty sends for Cmd combinations with the Kitty
   keyboard protocol on.
5. **Starting the app from SSH.** Whether `open -a Casement` from an SSH
   session launches it in the GUI session.
6. **App-filtered capture.** Does a display capture filtered to one app,
   cropped to a window, show that app's menus, sheets and popovers while
   hiding other apps' windows that cover it? Does it work for windows on
   a secondary display?

## Build order (owner decision, 2026-11-30)

Build a thin end-to-end slice first, then widen it:

1. One window, view-only: `casement show <app>` over SSH draws one live
   window in the terminal (full-frame redraw is fine at first). Ghostty
   on the Mac itself via `ssh localhost` is enough to test this step.
2. Keyboard and mouse input to that window.
3. Splits, the picker, prefix keys and the text menu bar.
4. Tile diffing, adaptive rate and the rest of the core, measured
   against the running slice; then the remaining risk spikes on a real
   network from a second machine.

Each step keeps the same rules: test-first, the socket security checks
from the first connection, reviews before merge.

## Left to the builder

- Project tooling (Xcode project, XcodeGen or Tuist), as long as core
  logic is a Swift package.
- Tile size, compression, adaptive-rate algorithm.
- Config format details and bindings beyond the prefix.
- Picker UI details, pane limits, layout structure.
- Whether two sessions may control the same window at once. (Both may
  show it; one at a time resizes it: see Window sizing.)

## Calls made without the owner (check these)

- Working name "Casement".
- macOS 15+, universal binary.
- Windows are used interactively, not only watched.
- Default prefix Ctrl-].
- Real windows are resized to match panes and restored afterwards.
- Display kept awake while sharing.
- Releases built on the owner's Mac, not in CI.
- Appcast at `https://casement.homelab.digital/updates/appcast.xml`.
- The app only accepts connections from the Casement CLI signed with the
  project's Team ID, running inside an SSH session.
- Homebrew distribution as a cask in an own tap first; bundle ID
  `org.vinnyt.casement`.

## Review decisions (2026-11-30)

A builder review raised seven questions. How each was settled:

1. **Locked Mac:** owner said the Mac is logged in and awake; it is kept
   awake with Caffeine. v1 requires it unlocked and reports "Mac is
   locked" otherwise. (From owner's statement.)
2. **Menus, sheets, pop-ups:** capture the app's windows cropped to the
   shared window, so they appear; menu bar via prefix `m` as a text menu;
   new windows via prefix `w`. (My call.)
3. **Who may use the socket:** signed CLI and SSH-session ancestry, both
   checked by audit token; residual risk documented. (My call, following
   the owner's "make sure we are secure".) (Corrected 2026-12-01: the
   peer is identified by audit token; its ancestors by parent PID — see
   the threat table.)
4. **Someone at the Mac:** non-goal; owner confirmed the Mac is
   unattended.
5. **Re-prompts:** owner to request the persistent-content-capture
   entitlement now; spike E02-02 checks behaviour. (Owner action.)
6. **Hardware:** a Mac with a display; owner's is a MacBook Pro. Headless
   is a non-goal. (My call.)
7. **Link target:** 20 Mbit/s, 30 ms round trip, ~150 ms keystroke echo,
   ≥10 frames/s for static windows. (My call.)
