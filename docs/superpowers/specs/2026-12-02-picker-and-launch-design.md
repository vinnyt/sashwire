# Window picker and launch — design

Date: 2026-12-02. Tickets: E05-03 picker and subcommands (CAS-37),
E04-04 app and window listing, app launch (CAS-27), the `w` and `?`
bindings of E03-06 (CAS-18), and CAS-59 (legacy Caps Lock with prefix
letters). Parent design: `2026-11-30-casement-design.md` (Terminal UX).
This is the first part of slice 3 (build order step 3). Splits, the text
menu and the config file follow, each with its own design.

## Intent

Today you need to know an app's name to see one of its windows:
`casement show Safari` shows the first window of the first app called
Safari. To switch windows you quit and run the command again, and nothing
can start an app that isn't running.

The picker makes `casement` on its own the way in. You see what's open,
type a few letters, press Enter and you're in the window. `Ctrl-]` `w`
takes you back to switch, and **Launch…** starts an app that isn't
running. Every new split pane will open with the picker (the next part of
slice 3), so it is built as the first thing a pane can hold.

## Goals

- `casement` with no arguments opens the picker. Enter shows the chosen
  window on the same screen, with no flicker and no reconnect.
- Windows listed as text: app name, then window title. Type to filter.
  Keys and mouse both work.
- `Ctrl-]` `w` goes from a shown window back to the picker. When the
  shown window closes, the picker comes back with a one-line notice.
- **Launch…** lists the installed apps. Type to filter; Enter starts the
  app, waits for its first window and shows it.
- `casement launch <app>` starts an app from a script.
- `Ctrl-]` `?` shows the key bindings.
- The title row hints when the shown app opens more windows
  ("+1 window, prefix w"), as the parent design says.
- CAS-59 is settled as `w` gets bound (see Prefix keys).

## Non-goals

- Splits, moving focus between panes, closing a pane, the text menu
  (`m`) and the config file: later parts of slice 3.
- Window pictures in the picker: after v1 (CAS-58).
- Fuzzy matching. Launching by path, with arguments or with documents.
  Quitting apps.
- A protocol version bump. Nothing is released, so the protocol stays at
  version 1 and gains messages (owner's decision).

## Anti-goals

- A slow or silent Mac hangs the picker. Esc and Ctrl-C always work, and
  every wait has a limit and a message.
- Text from another app, or from an app bundle's `Info.plist`, reaches the
  terminal without `TerminalText.fitted(_:toCells:)`.
- Casement starts something the person didn't choose. It launches only on
  Enter on a Launch… row or from `casement launch`, and only an app found
  in its own scan of the app folders. The wire never carries a path.
- An exit path leaves the terminal broken: raw mode on, the alternate
  screen up, images left behind, or the cursor hidden.
- Switching between the picker and a window flickers, leaves the
  alternate screen or opens a new connection.

## Approaches

1. **One session holding one pane, which shows the picker or a window
   (chosen).** `casement` sets up the terminal and connects once. The
   pane's content switches between the picker and a shown window in
   place. Splits later add panes instead of rewriting this.
2. **The picker and the show as separate steps.** The picker exits, then
   the show starts; `w` ends the show and runs the picker again. This is
   less work now, but every switch leaves and re-enters the alternate
   screen and reconnects, and splits would need it rebuilt.
3. **Splits first, with the picker inside them.** This is the largest
   first step and the longest wait before anything can be tried.

The owner left the how to me ("Do it your suggestion"). I chose 1.

## Design

### Session and pane (CLI)

The CLI gets a **session** that owns everything a show owns today, for
the whole run:
- the terminal (raw mode, alternate screen, Kitty probe and modes);
- the one connection to Casement.app;
- the inbox of events;
- signals;
- cleanup on every exit path.

The session holds one **pane** covering the terminal. A pane's content is
either:
- **the picker** (window list or launch list), or
- **a shown window** (title row, frames and input, as `show` does today).

Switching content happens in place:
- **Picker to window:** send `show`, draw the title row, then frames as
  they arrive.
- **Window to picker:** send `hide`, delete the window's images, draw the
  picker. The window's keys and buttons are released, as the app already
  does when a share stops.

Starting points:
- `casement` starts the session with the picker.
- `casement show <target>` starts it with that window, so `w` and a
  closed window lead to the picker there too, a closed window after the
  wait for the app's new window (`2026-12-03-follow-new-window-design.md`).
  One behaviour, not two.
- `casement list` and `casement launch` don't start a session. They print
  and exit, as `list` does today.

Keys go to the content. In the picker, typed text edits the filter, and
plain `q` is a letter like any other. The prefix still works in the
picker: `Ctrl-]` `q` quits and `Ctrl-]` `?` shows help.

`ShowFlow.swift` is at 396 of the 400-line limit. Moving `ShowState` to
its own file is the first change, a pure move in its own commit.

### Picker: window list

```
 Casement — pick a window                    4 apps · 7 windows
 > not▏
   Notes        Groceries
 ▸ Notes        Work log
   Launch…
 ↑↓ move · Enter show · Esc quit · Ctrl-] ? keys
```

- **Header row:** the title on the left; the app and window counts on the
  right, for what is listed after filtering. When the picker came back
  because a window closed, the header shows that instead, for example
  "Safari — GitHub closed", until the next key.
- **Filter row:** `> `, the typed text, then the cursor.
- **List rows:** one per window. The app name takes a column up to 24
  cells wide, then the window title. A window with a blank title shows the
  app name alone (`TerminalText.isBlank(_:)`). The selected row is drawn
  in reverse video.
- **Footer row:** a short key hint.
- **Order:** the app's list order, which is apps by name ignoring case,
  then each app's windows in catalog order. This is the same order
  `casement list` prints. (I had played back "frontmost first". The app
  doesn't know which app is in front today, so I kept the list order. See
  the calls at the end.)
- **Launch… row:** always last, and shown whatever the filter. When
  nothing else matches, a dimmed "No windows match" row sits above it.
- **Filter:** keeps a row when the typed text appears anywhere in its app
  name or its title, ignoring case and diacritics. An empty filter keeps
  every row.
- **Selection:** starts on the first row. Across refreshes and filter
  edits it stays on the same window id while that row is still listed;
  otherwise it moves to the first row.
- **Scrolling:** when there are more rows than fit, the list scrolls to
  keep the selection in view and shows how many rows are hidden above
  and below.
- **Keys:**
  - typed text adds to the filter; Backspace deletes a character; Ctrl-U
    clears the filter;
  - ↑ and ↓ move the selection, as do Ctrl-P and Ctrl-N; Page Up, Page
    Down, Home and End also move it;
  - Enter chooses the selected row;
  - Esc: when the picker was opened with `w` over a window that is still
    open, Esc goes back to that window. Otherwise Esc quits. Ctrl-C
    always quits.
- **Mouse:** a click on a row chooses it, and the wheel moves the
  selection.
- **Refresh:** the CLI asks for the list on opening and then every 2
  seconds while the picker is up.
- **Refusals:**
  - **The list:** Casement.app refuses it only while setup at the Mac is
    unfinished: Screen Recording or, since
    `2026-12-03-require-setup-design.md`, Accessibility missing. Listing
    works while remote viewing is off, as the parent design says. On a
    refusal, the app's message replaces the rows; the CLI keeps asking
    every 2 seconds, and the list appears once setup is finished.
  - **A window chosen in the picker:** if its `show` is refused (remote
    viewing off, setup at the Mac unfinished, a pane with no pixels, a
    failed capture), the picker stays and the app's message shows in the
    header; a setup message only until the list's next answer
    (`2026-12-03-require-setup-design.md`). `casement show <target>` refused at start still ends the run,
    as today, since no picker is up yet.
  - **The connection:** losing it ends the run, as a show does today.
- **Terminal resize:** redraws the picker.

### Picker: launch list

Choosing Launch… replaces the window list with the installed apps, in the
same layout. The header reads "Launch an app" and the filter starts
empty.

- The CLI asks for the installed apps once, on entering. "Reading apps…"
  shows until the reply arrives.
- **Rows:** the app name. When two installed apps share a name (Xcode
  and Xcode-beta are both "Xcode"), each such row also shows its bundle's
  file name and folder, dimmed: `Xcode   Xcode-beta.app · /Applications`.
- **Enter:**
  1. Sends `launch` naming that one bundle (see Casement.app), and the
     row reads "Starting Notes…".
  2. When the reply lists the app's windows, the first window is shown.
  3. On a refusal or a failure (no window within the time limit), the
     message shows in the header and the launch list stays.
- **Esc:** back to the window list. Esc during "Starting Notes…" also
  goes back; the reply that arrives later is ignored, and the app keeps
  its own limits: 10 seconds for the app to open, then 10 seconds for its
  first window, so 20 seconds at most. Ctrl-C quits at any time.
- **One request at a time:** replies and errors carry no request id, so
  while a launch is waiting the CLI sends no other request (the 2-second
  refresh pauses). The next reply or error is the launch's. The app's
  limits bound the pause at 20 seconds: 10 for the open, then 10 for the
  window.
- **A running app:** launching it works the same way. If the app already
  has a window, the reply comes at once and that window is shown. An app
  that is running with no window gets the usual reopen, which in most
  apps opens a new window.

### Shown window

As today, with these changes:
- `Ctrl-]` `w` hides the window and opens the picker. Esc in that picker
  goes back to the window.
- **The window closes:** when the app's `.noSuchWindow` refusal arrives
  (`SessionReplies.windowClosed`), the session first waits up to 2 s for
  the app's new window and shows it; otherwise the picker opens with the
  header notice. See `2026-12-03-follow-new-window-design.md`.
- **The app fails:** after the window's first frame, an `.internal`
  error ("The window moved to another display…", "Capture stopped
  unexpectedly.") brings the picker back with the app's message in the
  header, and Esc there goes back to the window, whether it came from
  the picker or from `casement show`. When the hint's list request waits,
  the error answers it too. A `.permissionMissing` (setup at the Mac
  unfinished) leaves the window for the picker with the app's message,
  where Esc quits (`2026-12-03-require-setup-design.md`, which replaced
  the title-row notice); other unexpected codes still end the run.
  Before the first frame the rules under "Refusals" stay.
- **New-window hint:** while a window is shown, the CLI asks for the list
  every 3 seconds. When the shown app has more windows than it had when
  the show started, the title row adds "+N window" or "+N windows",
  followed by ", prefix w". The count goes back to zero whenever a show
  starts.

### Help (`Ctrl-]` `?`)

An overlay in the pane lists the bindings that work now:

| Keys | Action |
|---|---|
| `q` | quit |
| `w` | windows |
| `?` | this help |
| `Ctrl-]` | send `Ctrl-]` |
| any other key | send it with ⌘ |

The next key closes the overlay and isn't sent anywhere. In the picker,
the overlay covers the list. Over a shown window it covers the frame; the
window keeps streaming underneath and is redrawn when the overlay closes.

### Prefix keys

- `w` and `?` move from reserved to bound. `|`, `-`, `o`, `m`, `x` and
  the arrows stay reserved: they do nothing.
- **CAS-59:** in legacy keyboard mode, where Caps Lock can't be told apart
  from Shift, the prefix followed by the uppercase form of a bound or
  reserved letter acts like the lowercase one, as `Q` already does for
  quit. In legacy mode, Cmd-Shift plus one of those letters can't be sent
  through the prefix. Kitty mode is unchanged, because it reports Shift
  and Caps Lock separately.

### `casement launch <app>`

1. Asks Casement.app for the installed apps.
2. Matches `<app>` against each app's name and its bundle's file name
   without `.app`, ignoring case: an exact match first, otherwise a
   unique one that starts with `<app>`. If there is no match, or more
   than one, it prints up to 10 candidates with their file names and
   folders (`Xcode  Xcode-beta.app  /Applications`) and exits with status
   1. Typing the file name (`casement launch Xcode-beta`) picks one copy.
3. Sends `launch` and waits for the reply.
4. Prints "Started Notes (2 windows)." and exits with status 0, or prints
   the error and exits with status 1.

It never takes over the terminal.

### Casement.app

**Messages.** The protocol stays at version 1 and gains these:

| Message | Direction | Body |
|---|---|---|
| `appsRequest` | CLI → app | none |
| `appsReply` | app → CLI | `[InstalledApp]` |
| `launch` | CLI → app | `{ bundleID, folder, fileName }`, replacing `{ name }` |
| `launchReply` | app → CLI | the launched app's `AppEntry`, with at least one window |

- **`InstalledApp`:** `{ bundleID, name, folder, fileName }`.
- **`folder`:** one of five fixed labels, never a path: `applications`,
  `utilities`, `system`, `systemUtilities`, `home`. The CLI shows them as
  `/Applications`, `/Applications/Utilities`, `/System/Applications`,
  `/System/Applications/Utilities` and `~/Applications`, so the Mac
  user's home folder never crosses the wire.
- **`fileName`:** the bundle's file name, such as `Xcode-beta.app`. It
  tells apart two copies with the same bundle identifier.
- `launch` already exists and changes its body. The other three get the
  next free type bytes. A refusal or failure is an `error`, as now.
- **Limits:** follow the list's. Names, identifiers and file names are
  bounded by `maxStringBytes`, and the number of apps by a new
  `maxInstalledApps` (4096).

**Installed apps.** Behind a protocol the app owns, with the
`FileManager`/`Bundle` implementation in CasementMac:
- **Folders:** `.app` bundles directly inside `/Applications`,
  `/Applications/Utilities`, `/System/Applications`,
  `/System/Applications/Utilities` and `~/Applications`. No deeper
  search.
- **Bundles:** each needs a bundle identifier, and Casement itself is
  left out. Two copies of one app (the same bundle identifier in
  different files or folders) are both listed; `folder` and `fileName`
  tell them apart.
- **Name:** `CFBundleDisplayName`, else `CFBundleName`, else the file
  name without `.app`.
- **Order:** sorted by name ignoring case. The scan runs again on each
  request.

**Launch.**
- **Checks:** a fresh scan must hold a bundle with that `folder` and
  `fileName` whose identifier is `bundleID`; otherwise the reply is
  `noSuchApp`. Launch is refused like `show` while remote viewing is off.
  It also needs Casement's whole setup at the Mac: while Screen Recording
  or Accessibility is missing it is refused with `setupNeeded` before
  anything is scanned or opened. A launched app is for using, so the
  person is told to finish setup at the Mac first (the owner's call,
  2026-12-03). Since `2026-12-03-require-setup-design.md` every request
  that serves windows is refused the same way, the apps list included.
- **Starting the app:** through a launcher protocol the app owns, with an
  `NSWorkspace` implementation that opens the bundle's URL from the scan,
  never by bundle identifier alone (LaunchServices could pick a copy
  outside the five folders). The app is activated, as a person launching
  it would expect; Casement raises shown windows anyway.
- **Waiting:** the app checks the catalog every 250 ms, for up to 10
  seconds, for a window of that app that can be shown. It replies
  `launchReply` with the app's entry at the first such window. After 10
  seconds it replies with an error: "Notes started but has no window
  yet."
- **One at a time:** a session runs one launch at a time; a second launch
  while one is waiting is refused. The wait doesn't hold up the
  session's other messages.

**Messages, as fixed text:**

| When | Message |
|---|---|
| The bundle isn't in the scan | "No app with that identifier is installed." |
| Launching fails | "Casement.app couldn't start Notes." |
| No window after 10 seconds | "Notes started but has no window yet." |
| Setup isn't done at the Mac | `setupNeeded`, now for every request: "Casement isn't set up on this Mac yet. Finish setup at the Mac first (Casement menu › Set Up Casement…), then try again." (`2026-12-03-require-setup-design.md`) |

The app name in them comes from the scan, which is untrusted text: it is
bounded on the wire and fitted by the CLI, like a window title.

**The setup window and repeated refusals.** Every refusal for setup
brings the setup window forward (without focus). The picker asks every 2
seconds, so the window would keep coming back after the person at the
Mac closes it. A session now brings it forward on its first refusal for
setup, and again only after a request of that session has succeeded in
between, for the first permission missing: Screen Recording, then
Accessibility. Since `2026-12-03-require-setup-design.md` that covers
every request the app refuses for setup, not only Screen Recording and
launch. Other sessions, and a new SSH session, bring it forward as
before.

### Security

- Installed app names come from other developers' `Info.plist` files.
  They are bounded on the wire and pass through
  `TerminalText.fitted(_:toCells:)` before display, like window titles.
- `launch` carries only a bundle identifier that the app checks against
  its own scan. The wire never carries a path, arguments or documents.
- The socket checks are unchanged: a signed CLI, inside an SSH session.

### Testing

- **Pure CLI logic** (gated, at least 95% coverage): the picker's state
  (filter, selection, scrolling, Launch… row, notices), its layout into
  rows and cells, the launch-list state, `launch` name matching, the help
  overlay text and the prefix bindings (including CAS-59).
- **CLI flows** with the existing fakes (terminal, connection, sleeper):
  - picker → Enter → show, and `w` → picker → Esc → back to the window;
  - the window closes → picker with the notice;
  - Launch… → Enter → `launchReply` → show;
  - a refusal in the picker, then the list appears;
  - Ctrl-C and `Ctrl-]` `q` from the picker restore the terminal.
- **App side** with a fake scanner, launcher and catalog: scan rules,
  name fallback, ordering, the `noSuchApp` check, the 10-second wait (on
  the injected clock) and refusals.
- **End to end** through the real socket (the existing end-to-end rig):
  list, choose, first frame; launch with a fake launcher.
- **The owner's live checks** at the end: the picker over SSH from
  Ghostty, filtering, a window closing, `w` and Esc, launching a closed
  app and a running app with no windows, `casement launch` from a script,
  help, and the new-window hint.

## Constraints

- **Parent design and AGENTS.md:** TDD, Swift Testing only, no warnings,
  macOS APIs only behind protocols we own, at least 95% coverage in the
  gated modules, files of at most 400 lines and types of at most 250,
  lines of at most 100 columns.
- **Text:** every string from another app or bundle reaches the terminal
  only through `TerminalText.fitted(_:toCells:)`.
- **Protocol:** stays at version 1.
- **Terminal:** restored on every exit path, as the show does today
  (modes off, images deleted, session left, drain).

## Left to the builder

- Colours and attributes beyond reverse video for the selection and dim
  text for secondary rows.
- How the hidden-row counts are drawn.
- How the work splits into PRs. A suggestion: PR 1, the Mac side and the
  wire; PR 2, the session and pane change and the window picker; PR 3,
  the launch list, `casement launch`, help, the hint and acceptance.
- The names of the new types and files.
- New error codes, if `noSuchApp` and `internal` don't fit.

## Owner decisions (2026-12-02)

- The picker lists windows as text for v1. Pictures come after v1
  (CAS-58).
- Launch… lists the installed apps. You filter by typing; Enter starts
  the app, waits for its first window and shows it.
- How to build it was left to me (approach 1).
- The protocol stays at version 1, since there is no release yet.
- Slice 3's order: picker and launch, then splits, then the text menu,
  then the config file. I proposed it and the owner didn't object.

## Calls made without the owner (check these)

- **List order:** by app name, as `casement list` prints it, not
  "frontmost first" as I had played back. The app has no front-to-back
  order for apps today.
- **Filter:** a substring match, ignoring case and diacritics.
- **Picker refresh:** every 2 seconds.
- **Hint refresh:** the new-window hint asks for the list every 3
  seconds.
- **A closed window:** the app's new window, if it opens one within 2 s
  (`2026-12-03-follow-new-window-design.md`); otherwise the picker comes
  back with a notice. This applies to `casement show` too.
- **Esc:** goes back to the window when the picker was opened with `w`
  over a window that is still open; otherwise it quits. Ctrl-C always
  quits.
- **Help:** lists only the bindings that work now.
- **CAS-59:** in legacy mode, the uppercase form of a bound or reserved
  letter after the prefix acts like the lowercase one.
- **Launching:** the launched app is activated. The wait for its first
  window is 10 seconds, checked every 250 ms.
- **Folders scanned:** the five folders above, with no deeper search.
- **`casement launch`:** matches an exact name first, otherwise a unique
  name that starts with what was typed. Otherwise it prints up to 10
  candidates.
- **Launch refusals:** launch is refused while remote viewing is off.
  Then, by the owner's call (2026-12-03), it needs the whole setup:
  while Screen Recording or Accessibility is missing it is refused with
  `setupNeeded`, which tells the person to finish setup at the Mac, and
  nothing is scanned or opened. The list still works while remote viewing
  is off, as the parent design says.
- **A refused show from the picker:** the picker stays, with the app's
  message in the header.
- **Two copies of one app:** both are listed, told apart by file name
  and folder. `launch` names the exact bundle (identifier, folder label,
  file name), and the app opens that bundle's URL from its own scan.
  Folders cross the wire as fixed labels, never as paths.
- **Esc while an app is starting:** it goes back, and the late reply is
  ignored. While a launch waits, the CLI sends no other request.
- **The setup window:** it comes forward on a session's first refusal
  for a missing permission, not on every 2-second retry. A launch refused
  with `setupNeeded` brings it forward for the first permission missing
  (Screen Recording before Accessibility), once per run of refusals.
