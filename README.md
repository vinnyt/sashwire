<p align="center">
  <img src="docs/assets/logo.svg" alt="Sashwire logo: a window with a terminal in one pane and a Mac window in the other" width="160">
</p>

<h1 align="center">Sashwire</h1>

<p align="center">
  <strong>Your Mac's windows, in your terminal, over SSH. Side by side.</strong>
</p>

<p align="center">
  <a href="https://sashwire.homelab.digital">sashwire.homelab.digital</a>
</p>

<p align="center">
  <a href="https://github.com/vinnyt/sashwire/actions/workflows/ci.yml"><img src="https://github.com/vinnyt/sashwire/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-blue" alt="License: GPL-3.0"></a>
  <img src="https://img.shields.io/badge/macOS-26%20%7C%2027-black" alt="macOS 26 or 27">
  <img src="https://img.shields.io/badge/Swift-6-orange" alt="Swift 6">
  <a href="https://github.com/vinnyt/sashwire/releases/latest"><img src="https://img.shields.io/github/v/release/vinnyt/sashwire" alt="Latest release"></a>
</p>

> [!NOTE]
> This README describes Sashwire 1.0.0, the first public release. It
> shows one Mac window at a time in your terminal, and you can type and
> click into it. Several windows side by side, and the rest of
> [Not yet](#not-yet), are planned.

SSH into your Mac, pick an app window, and it appears live in your terminal.
Type and click into it. Press a key combo to pick another window. You get
no VNC, no Screen Sharing, no extra network port, and nothing to install on
the machine you're sitting at, just the SSH session you already have and a
terminal that speaks the
[Kitty graphics protocol](https://sw.kovidgoyal.net/kitty/graphics-protocol/).

```
Safari — GitHub  +1 window, prefix w
┌──────────────────────────────────────────────────────┐
│                                                      │
│               (the live Safari window)               │
│                                                      │
└──────────────────────────────────────────────────────┘
```

## Contents

- [How it works](#how-it-works)
- [Requirements](#requirements)
- [Install](#install)
- [Usage](#usage)
- [Tips](#tips)
- [Permissions](#permissions)
- [Security](#security)
- [Not yet](#not-yet)
- [Building from source](#building-from-source)
- [Contributing](#contributing)
- [Prior art](#prior-art)
- [Acknowledgements](#acknowledgements)
- [License](#license)

## How it works

Sashwire has two parts that ship together in one signed app bundle:

- **Sashwire.app** is a menu bar app that runs in your logged-in session on
  the Mac. It alone holds the Screen Recording and Accessibility permissions.
  It captures individual windows with ScreenCaptureKit, injects keyboard and
  mouse input, and shows in the menu bar exactly what is being shared and to
  which SSH session.
- **`sashwire`** is the command you run over SSH. It talks to the app
  through a local socket and draws windows into your terminal using Kitty
  graphics. It sends only the parts of the picture that changed, up to 20
  frames a second. It also runs the window picker and the key bindings. It
  never touches capture or input APIs itself.

```
 machine you sit at                     the Mac
 ┌──────────────┐   ssh   ┌──────────── SSH session ─────────────────┐
 │ Ghostty      │ ◀─────▶ │ `sashwire` CLI                           │
 │ (Kitty gfx)  │         │  picker, prefix keys, input              │
 └──────────────┘         │  tile diff + Kitty encode                │
                          └──────────────┬───────────────────────────┘
                                         │ local socket (your user only)
                          ┌──────────────┴──── GUI login session ────┐
                          │ Sashwire.app (menu bar)                  │
                          │  window capture, input, status, updates  │
                          └──────────────────────────────────────────┘
```

The design is the long-term plan, with its decisions and threat model:
[docs/superpowers/specs/2026-11-30-casement-design.md](docs/superpowers/specs/2026-11-30-casement-design.md).
It predates the rename, so it uses the old name, Casement.

## Requirements

**The Mac you connect to**

- macOS 26 or 27, Apple Silicon or Intel. On macOS 15, use
  [Sashwire 1.1.0](https://github.com/vinnyt/sashwire/releases/tag/v1.1.0),
  the last version for it.
- Logged in, awake and unlocked, with a display (built-in with the lid open,
  or external). Sashwire never unlocks your Mac.
- Remote Login (SSH) turned on: System Settings → General → Sharing.
- Nobody using it at the same time. Sashwire brings the window you're
  viewing to the front when you type or click into it.

**The machine you sit at**

- An SSH client.
- A terminal with the Kitty graphics protocol:
  [Ghostty](https://ghostty.org), [Kitty](https://sw.kovidgoyal.net/kitty/),
  [WezTerm](https://wezterm.org), Konsole, or
  [iTerm2](https://iterm2.com) 3.7.9 or later. Sashwire is tested on
  Ghostty.
- Not supported: running inside tmux or screen, iTerm2 before 3.7.9, and
  terminals that only speak Sixel or iTerm2's older inline-image protocol.

## Install

1. Download `Sashwire-X.Y.Z.zip` from the
   [latest release](https://github.com/vinnyt/sashwire/releases/latest).
   It is signed with Sashwire's Developer ID, notarized by Apple and
   stapled. The release notes give its SHA-256.
2. Unzip it, and in Finder drag Sashwire.app into `~/Applications`, the
   Applications folder in your home folder (make the folder if it isn't
   there). `/Applications` works too. Drag it there before you open it,
   so macOS doesn't run it from a temporary copy; moving it with `mv` in
   Terminal doesn't count. Opened from a temporary copy or a disk image,
   Sashwire asks you to move it to Applications, then quits (see
   [Tips](#sashwire-asks-to-move-to-applications)).
3. Open it. macOS may ask whether to open an app downloaded from the
   internet: choose **Open**. Sashwire's setup window walks you through
   Screen Recording, Accessibility and Remote Login, then offers to
   install the `sashwire` command; install it, so it runs by name (see
   [Permissions](#permissions)). Until Screen Recording and Accessibility
   are both on, every `sashwire` command is refused.
4. On the machine you sit at, in a terminal with Kitty graphics, connect
   to the Mac and run `sashwire`:

   ```sh
   ssh my-mac
   sashwire
   ```

   Using Ghostty? Copy its terminfo entry to the Mac first (see
   [Tips](#tips)).

From then on, Sashwire looks for updates by itself and asks before it
installs one (see **Updates** under [Usage](#usage)).

## Usage

Finish Sashwire's setup at the Mac first (see
[Permissions](#permissions)). Until Screen Recording and Accessibility are
both on, every `sashwire` command that talks to the Mac (all but
`--version`) says setup isn't finished and to complete it there (Sashwire
menu › **Set Up Sashwire…**), and Sashwire brings its setup window forward
on the Mac.

**The menu.** Sashwire's menu bar icon, a circle usually near the clock,
fills in while anything is shared, and its menu lists each shared window
with its app and the SSH session viewing it: the address that session
connects from, as the SSH server's own connection shows it.
*(via this Mac)* marks a session that came through this Mac itself,
which anyone who can SSH in can arrange
(for example with `ssh -J you@mac you@localhost`), so it doesn't mean
someone at the Mac. If Sashwire can't read that connection, it shows
the address the session reports instead, marked *(unverified)*. Above
that, **About Sashwire…** shows Sashwire's version, its credits and
[acknowledgements](#acknowledgements), and under **Licenses** the
licenses of Sashwire and Sparkle. The first time you open it after an
update, it says so, with a little confetti. Below the shared windows:

- **Stop all sharing**, enabled while anything is shared, ends every
  share at once. Each `sashwire` opens its picker with a notice that
  sharing was stopped at the Mac, so you can pick again; a
  `sashwire show` whose window hadn't appeared yet ends instead.
- **Allow remote viewing** is on until you turn it off, and Sashwire
  remembers it. Off, it stops `sashwire` sessions, the running ones and
  new ones: `sashwire list` still works, but showing, launching and input
  are refused, and every shared window stops. It doesn't stop someone
  with a shell as you (see [Security](#security)).
- The permissions line marks Screen Recording and Accessibility, and
  opens setup when one is off. It says **chosen apps** if Sashwire may
  control only those (see [Permissions](#permissions)).
  **Set Up Sashwire…** opens setup.
- **Open at Login** is on after Sashwire's first launch. While macOS
  waits for your approval, choosing it opens System Settings › Login
  Items.
- **Install Command-Line Tool…** is described below.
- **Install Update X.Y.Z…** appears while an update was found and not
  yet installed or skipped, and shows Sparkle's window for it (see
  **Updates** below).
- **Check for Updates…** looks for a newer Sashwire now, in a window at
  the Mac. A copy built from source has no feed, so the item stays
  disabled there.

While anything is shared, Sashwire keeps the display awake.

**Can't see the icon?** When the menu bar is full, macOS hides the icons
that don't fit, without saying so; on a Mac with a notch, no icon shows
behind it. Sashwire can't tell when its icon is hidden. Make room: quit
another menu bar app or hide its icon. Then hold ⌘ and drag Sashwire's
icon right, toward the clock, so it stays visible once the others come
back. From macOS 26, also check that Sashwire is on under **Allow in the
Menu Bar**, in System Settings › Menu Bar. Opening Sashwire again while
it runs, from Finder, Spotlight or `open -a Sashwire`, brings its setup
window forward, and its Ready step says the same.

**Updates.** A released Sashwire checks for a new version every 5
minutes, and asks before installing it. When it finds one, it waits
until nobody has typed or moved the mouse for 10 seconds, so a stray
Return can't install it. Then Sparkle, which installs updates, shows its
window in front: **Install Update**, **Remind Me Later** or **Skip This
Version**. Meanwhile the menu offers **Install Update X.Y.Z…**, which
shows the window at once. While nobody answers, the update waits, and
**Check for Updates…** stays enabled: it brings the window forward.

- **Remind Me Later** holds that version back for 24 hours, unless a
  newer version ships, which asks at once. The menu keeps offering it.
  Cancelling its download counts the same.
- **Install Update** downloads the update, then shows **Ready to
  Install** with **Install and Relaunch**, a second click. That window
  can't be closed. Sashwire then installs and relaunches only when no
  `sashwire` is connected, so nobody is cut off: while someone is, the
  update waits until they've all left, and **Check for Updates…** is
  greyed out.
- Ticking **Automatically download and install updates in the future**
  in the update window brings back silent installs, which wait for no
  `sashwire` the same way.

Sparkle also shows a window when you can't write to the folder Sashwire
is in without an administrator's password.

**Installing the command.** `sashwire` ships inside the app, at
`Sashwire.app/Contents/Helpers/sashwire`. To run it by name, choose
**Install Command-Line Tool…** in Sashwire's menu at the Mac. The setup
window offers the same as a step after Remote Login; **Skip**, or closing
the window, leaves it to that menu item. After one
macOS password prompt, Sashwire links `/usr/local/bin/sashwire` to the
copy inside the app, so the link keeps working when the app updates. It
replaces only an earlier link into a `Sashwire.app`, and leaves anything
else at that path alone. If Homebrew has already linked
`/opt/homebrew/bin/sashwire` and that link works, it does nothing. A
copy opened on a disk image or from a temporary copy never gets this
far: it asks to be moved to Applications at launch (see
[Tips](#sashwire-asks-to-move-to-applications)). A copy whose
command-line tool is missing links nothing, and says to reinstall
Sashwire, even when Homebrew installed it.

`sashwire` then works once you `ssh` in. A one-line command such as
`ssh my-mac sashwire list` doesn't start a login shell, so it needs
`/usr/local/bin` on the PATH from `~/.zshenv` on the Mac. Sashwire shows
this line after installing, with a button that copies it; it never
edits the file itself:

```sh
export PATH="/usr/local/bin:$PATH"
```

To uninstall the command, remove the link:

```sh
sudo rm /usr/local/bin/sashwire
```

With the command installed and that line in `~/.zshenv`:

```sh
ssh -t my-mac sashwire              # pick a window and show it
ssh my-mac sashwire list            # list apps and windows
ssh -t my-mac sashwire show Safari  # show a window directly
ssh -t my-mac sashwire show 42      # or by its window id, from list
ssh my-mac sashwire launch Notes    # launch an app
sashwire --version
```

`sashwire` on its own opens the picker: the open windows, by app. Type to
filter, move with the arrow keys or the mouse wheel, and press Enter or
click a row to show the window. Prefix `w` brings the picker back, and Esc
there returns to the window; one brought out of the Dock or a hidden app
goes back there, so Esc asks about it again, as below. If the window
closes and its app opens a new window within about 2 seconds, as when
TextEdit's Open panel gives way to a document, that window shows
instead, and the title row says so: `Open closed, showing Untitled`.
Otherwise the picker comes back by itself. When the app opens more
windows, the title row says so: `+1 window, prefix w`.

Windows in the Dock and of hidden apps are listed after their app's
windows, tagged `in Dock` or `hidden` (`sashwire list` adds the tag as a
fourth field). Enter on one asks once, in the title row, saying what
will change on the Mac's screen. The ask stays on that window, even when
the list changes, and a second Enter brings the window there and shows
it. Esc goes back. When it stops being shown, after going back to its
old size, the window goes back to the Dock or its app is hidden again.
If the window is minimised, hidden or moved to another Space while
shown, the pane says so and the picker comes back. A window now in the
Dock or of a hidden app is asked about again before it is shown; one on
another Space isn't listed yet. `sashwire show` refuses such a window by
id, and takes an app's first window on screen by name. This is checked
on macOS 26 only, and is untested on macOS 15.

**Launch…**, the picker's last row, lists the apps in the Applications
folders. Enter starts one and shows its first window. `sashwire launch`
does the same from a script, printing how many windows the app has
instead.

Until it takes over the terminal, `sashwire` waits at most 30 seconds
for each answer from Sashwire.app, a little longer than a launch, its
slowest answer, can take. If the app doesn't answer in time, `sashwire`
says so and exits with status 1, so a script never hangs on a stuck app.

The window on the Mac is resized to as many pixels as your pane has,
so text stays sharp, and resized again when the pane changes. It grows
no larger than the part of the display the menu bar and the Dock leave
free, unless its app won't make it that small, and moves only as far as
it must to stay there. A window its app won't make that size is scaled
to fit the pane and centred. A window that can't be resized, one in full
screen, and one another session already shows are left as they are,
scaled to fit and centred the same way; once that other session ends,
the window is resized at your next pane change. When the window stops
being shown, as when you switch windows or quit `sashwire`, it goes
back where it was, at its old size; if another session still shows it,
it goes back once that one stops too. When the connection drops, the
window goes back only once the Mac's SSH server notices, which can take
minutes.

If a permission is turned off while a window is shown, the window gives
way to the picker, which says to finish setup in place of the window
list. For Accessibility that takes up to about 3 seconds, less if you
type. For Screen Recording the capture stops at once, and the picker's
header says so until you press a key. The picker keeps asking, and lists
the windows by itself once setup is finished; so does the launch list.

Key bindings use a prefix, then a key. The default prefix is **Ctrl-]**,
chosen because Mac apps rarely use it. Ctrl-B, tmux's default, moves the
cursor in Mac text fields. Keys marked *coming* are reserved: they do
nothing yet. For now the pane keys after the prefix work only in
development builds that turn splits on.

| Keys | Action |
|---|---|
| prefix `\|` | split right (*coming*) |
| prefix `-` | split below (*coming*) |
| prefix arrows | move focus that way (*coming*) |
| prefix `o` | move focus to the next pane (*coming*) |
| prefix `w` | pick a different window |
| prefix `m` | open the app's menu bar as a text menu (*coming*) |
| prefix `x` | close the pane, quitting in the last (*coming*) |
| prefix `q` | quit |
| prefix `?` | show the bindings |
| prefix prefix | send Ctrl-] itself |
| prefix *key* | send Cmd+*key* (for Cmd shortcuts your terminal keeps) |

A new pane takes focus and opens with the picker. Esc and Ctrl-C close
a pane where they would quit, as in a picker with no window to go back
to, and quit in the last one.

Everything else you type goes to the window, `q` and Ctrl-C included.
A paste is typed into it too. If the pasted text holds the code that
ends a paste, the paste ends there and the rest is read as keys.
Keeping that code out is your terminal's job: Ghostty 1.3.0 or later
and Kitty do; in WezTerm or iTerm2, paste only text you trust
([security model](docs/SECURITY-MODEL.md), Known limit 19). As a second
layer, from the end of a paste until no input has come for 50 ms,
Sashwire types only text, and Return and Tab without Shift: it drops
shortcuts, the prefix, Esc, Backspace, arrows and the mouse, and in the
picker and the help Return and Tab too. Input that keeps coming holds
that open, so a drag or a held arrow does nothing until it pauses, and
keys you press while a long paste is still arriving are dropped, but for
text, and Return and Tab without Shift. It is no guarantee: a large
paste can arrive in bursts, and on a slow link a rest after a pause gets
through. In the picker, a Return pressed right after a paste can be
dropped; press it again. A button you let go in that moment stays down:
your next click only lets it go, where you click, so a drag ends there.
A key held with Cmd, Ctrl or Option and let go then stays down until you
press it again.
Sashwire never sends the shortcuts that lock the screen, log out or open
Force Quit (Ctrl-Cmd-Q, Shift-Cmd-Q, Opt-Cmd-Esc): from a terminal, you
couldn't get back in. It knows them by key position on a US layout. When
sharing stops, it releases any key or button still held down.

Changing the prefix and bindings in `~/.config/sashwire/config.toml` on
the Mac is coming too.

### Timings

While it runs, `sashwire` writes a summary to the Mac's log every 5
seconds: frames drawn and skipped, bytes sent, how long frames took to
encode and write, how long frames and input from the terminal (keys,
mouse and focus reports, and the terminal's answers) waited, how long a
key press took to show, and how long the terminal took to answer a
status question Sashwire asks while you type, and how far apart it
answered two such questions asked 10 ms apart. Pairs whose questions
went out 12 ms or more apart are left out. Numbers only, never keys,
titles or pixels, and no count of inputs, key presses, round trips or
answers.

The summary is logged at debug level, so macOS doesn't keep it on disk:
it is captured only while someone watches for it. Even without counts,
it hints at typing: a summary appears only when something happened, and
frames drawn go up as typed keys show on screen. So only someone
watching live sees when you typed, and roughly how much. To watch on the
Mac while you use `sashwire`:

```sh
/usr/bin/log stream --level debug --style compact \
  --predicate 'subsystem == "org.vinnyt.sashwire.cli" AND category == "timings"'
```

(In zsh, a plain `log` runs a shell builtin, hence `/usr/bin/log`.)

## Tips

### Sashwire asks to move to Applications

If Sashwire shows **Move Sashwire to Applications** when you open it,
macOS is running it from somewhere it can't stay: a disk image, or the
temporary copy macOS makes of an app opened straight from where it was
downloaded or unzipped. Updates, the login item and the `sashwire`
command would break there, so Sashwire starts nothing. Either button
quits Sashwire; **Open Applications Folder** first opens your
Applications folder in Finder: `~/Applications` if you have one,
otherwise `/Applications`. Drag Sashwire.app into it, then open it from
there. Moving it with `mv` in Terminal doesn't count: macOS keeps
running it from a temporary copy.

### Ghostty: Backspace and arrow keys over SSH

Ghostty tells programs that it is an `xterm-ghostty` terminal. The Mac
doesn't know that name until Ghostty's terminfo entry is on it, so until
then, Backspace and the arrow keys can misbehave in your shell over SSH.
Copy the entry to the Mac once, from the machine you sit at, as
[Ghostty's terminfo guide](https://ghostty.org/docs/help/terminfo)
shows:

```sh
infocmp -x xterm-ghostty | ssh my-mac -- tic -x -
```

`tic` on the Mac may warn that older versions treat the description as
an alias; Ghostty's guide says that warning is safe to ignore. If the
machine you sit at is a Mac older than macOS 14 Sonoma, its own
`infocmp` is too old: `brew install ncurses`, then run
`/opt/homebrew/opt/ncurses/bin/infocmp` instead
(`/usr/local/opt/ncurses/bin/infocmp` on an Intel Mac). Or let
Ghostty copy the entry when you connect, with this line in Ghostty's
config ([Ghostty's SSH guide](https://ghostty.org/docs/features/ssh)):

```
shell-integration-features = ssh-terminfo
```

### SSH's keystroke timing obfuscation

OpenSSH 9.5 and later send what you type on a 20 ms clock while little
else is being sent, with decoy keystrokes for a while after the last
real one, so someone watching the network can't learn your typing
rhythm (`ObscureKeystrokeTiming`, on by default). Each key, except the
first after a pause of 1 to 3 seconds, can wait up to about 22 ms for
that clock, about 10 ms on average: small next to drawing a frame, so
check the [timings](#timings) before turning it off. Compare the average
terminal round trip with the setting on and off, typing the same way:
the difference usually comes out near a key's 10 ms average wait, but on
a quiet, steady link it can be anything from 0 to about 20 ms.

To turn it off for connections to the Mac only, add this to
`~/.ssh/config` on the machine you sit at, under the name you give
`ssh`, above any `Host *` block that sets it (the first value found
wins):

```
Host my-mac
    ObscureKeystrokeTiming no
```

The trade-off: in those sessions, someone watching the network can again
see when you type, passwords included. Sashwire never changes SSH
settings.

If you share connections with `ControlMaster`, a changed setting applies
once the shared connection has closed. And since OpenSSH 10.1, keys
don't wait for the clock while a forwarded connection, even an idle one,
is open over the same SSH connection, or while an `sftp` session shares
it through `ControlMaster`; 10.1 to 10.3 may differ. Both are inferred
from OpenSSH's code, not tested.

### Keeping the Mac awake

While a window is shown, Sashwire keeps the Mac's display awake.
Between sessions, the Mac may sleep or lock, and Sashwire needs it awake
and unlocked. To keep it awake, run this in Terminal on the Mac, where
it lasts until you press Ctrl-C, or use an app that does the same:

```sh
caffeinate -d
```

## Permissions

The first time it runs, Sashwire.app opens a setup window on the Mac that
walks you through each permission: it opens the right page of System
Settings, with a small helper beside it that says what to do there.

- **Before macOS 27.3**, Screen Recording comes first, then Accessibility.
  The helper holds Sashwire's icon: drag it into the list, then turn Sashwire
  on. If Sashwire is already listed, just turn it on.
- **From macOS 27.3**, control of your Mac comes first, then Screen
  Recording. The lists there take no drag. For Screen Recording, Sashwire
  asks macOS instead: click **Open System Settings** in its alert, then turn
  Sashwire on. With full access, Sashwire reads that page to find itself in
  the list, and draws a ring around it.

Screen Recording takes effect once Sashwire reopens; the window has a button
for that. Sashwire types and clicks into windows for you, and resizes the one
you show to fit your terminal, so it can't be used until both permissions are
on; **Not now** only puts the step off. A Remote Login step makes sure the Mac
accepts SSH connections. An optional last step offers the
command-line tool; **Skip**, or closing the window, leaves it to
**Install Command-Line Tool…** in the menu. Ready, at the end, shows how to
connect and where to find Sashwire's menu bar icon. **Set Up Sashwire…** in
the menu opens the window again, and so does opening Sashwire again while it
runs.

| Permission | Why |
|---|---|
| Screen Recording | to capture the windows you choose to share |
| Accessibility | to type and click into them, bring them to the front, and resize them to fit your pane |

macOS 27 renamed Accessibility, and setup uses the name your Mac shows:

| macOS | Name in System Settings | How to turn it on |
|---|---|---|
| 26 | Accessibility | drag Sashwire's icon into the list, then turn it on |
| 27.0 to 27.2 | Device Control and Data Access | drag Sashwire's icon into the list, then turn it on |
| 27.3 and later | System & App Protection Override | click **+**, choose Sashwire, click **Override System Protections**, then **OK** beside each item, then **Allow** |

The page macOS 27.3 calls Accessibility is for assistive apps such as screen
readers; Sashwire can't be added there.

### Full access or chosen apps

From macOS 27.3 you can let Sashwire control every app, or only the ones you
choose. Setup recommends full access, as everything works with it.

Full access covers five things that macOS grants only together. Sashwire needs
just part of one, **Control Your Mac, Apps, and Settings**. It never uses the
rest: your messages, mail and photos, hidden photos, your browsing, and
monitoring what you type. macOS can't enforce that; the limit is Sashwire's
own. It types and clicks only for the windows you show. (Another app's window
on top of one can still take a click meant for it.)

To choose apps instead, click ⓘ beside Sashwire in System Settings, add each
app and set it to **Always**; apps start at **Ask First**, which gives
Sashwire nothing. Then click **Use Chosen Apps** in setup. **Set Up
Sashwire…** offers full access again. With chosen apps:

- Every other app is view-only: you can watch it, but not type, click or
  resize. The picker and the title row say so. Its windows in the Dock, or
  hidden with it, aren't listed.
- Open and Save panels are view-only in every app, as macOS runs them outside
  the app.
- Moving a window by its title bar doesn't work.
- To choose from a menu, click it, then click the item. Pressing, dragging to
  an item and letting go leaves the menu open.

Only Sashwire.app receives these permissions.
**Don't grant Screen Recording to `sshd-keygen-wrapper` or to Terminal for
Sashwire.** That would let every SSH session on your Mac record the screen.
Sashwire is designed so you never need to.

## Security

Sashwire holds powerful permissions, so it is built to avoid becoming a way
around macOS's own checks:

- **No network listener.** SSH is the only way in.
- **Locked-down local socket.** The socket is readable only by your user.
  The app accepts a connection only from the Sashwire command-line tool,
  signed with this project's Developer ID, running with the hardened
  runtime and inside an SSH session. It identifies the connecting
  process by its audit token, and the processes above it by parent PID,
  read again after the walk so a reused PID can't pass.
- **Hardened runtime with library validation**, so code can't be injected
  into the signed command-line tool.
- **Sharing shows in the menu bar.** The menu bar icon fills in while
  anything is shared. It isn't always visible: a full menu bar can hide
  it, worst on a Mac with a notch, and from macOS 26 it can be turned off
  in System Settings › Menu Bar. Sashwire can't tell either. If you can't
  see it, make room and ⌘-drag it toward the clock, or turn it back on
  under **Allow in the Menu Bar** (see **Can't see the icon?** under
  [Usage](#usage)).
- **An off switch for `sashwire`.** Turning off **Allow remote viewing**
  stops `sashwire` sessions, the running ones and new ones. It doesn't
  stop someone with a shell as you. They can change the stored setting
  and restart Sashwire. If the icon is visible (see **Can't see the
  icon?**), you may notice: it leaves the menu bar for about a second,
  and the menu shows the switch on when you open it. A changed setting
  also takes effect whenever Sashwire next starts, such as at login,
  after a restart, or when an update or setup restarts it, and then
  nothing looks unusual.
- **Nothing sensitive in logs.** Sashwire never logs keystrokes (they can
  be passwords) or window contents.
- **Safe text.** Window titles and app names are cleaned of escape sequences
  before they reach your terminal.
- **Signed releases and updates.** Every release is signed with
  Sashwire's Developer ID, notarized by Apple and stapled. Sparkle
  installs an update only when its EdDSA signature matches the public
  key built into Sashwire. From the first release built with these
  checks (planned as 1.0.0), Sashwire also reads only an update feed
  signed with that key, and checks an update's signature before
  unpacking it.

The security model is in [docs/SECURITY-MODEL.md](docs/SECURITY-MODEL.md).
To report a vulnerability, see [SECURITY.md](SECURITY.md), which also
lists the risks that remain. Please don't open a public issue.

## Not yet

These are planned, and not in 1.2.0:

- **Splits:** several windows side by side, each in its own pane
  (prefix `|` and `-`).
- **The app's menu bar as a text menu** (prefix `m`).
- **Saying so when the Mac is locked.**
- **Lowering the frame rate to suit a slow link.**
- **A config file** for the prefix and key bindings.
- **Windows on another Space or in full screen.** The picker lists
  windows on screen, in the Dock and of hidden apps.
- **A Homebrew cask.**

## Building from source

Requirements: Xcode 26 or later (Swift 6.2+), macOS 26+. CI and releases
use Xcode 27.2.

```sh
git clone https://github.com/vinnyt/sashwire.git
cd sashwire
scripts/setup-dev.sh              # once: swiftlint + gitleaks (Brewfile), git hooks
swift build                       # also runs swift-format and SwiftLint; any issue fails the build
scripts/test.sh                   # tests + 95% coverage gate, as CI runs them
swift run sashwire --version
swift format --in-place --recursive Package.swift Sources Tests   # fix formatting
```

Building and testing need no signing. Running the app you built needs
your own Developer ID; [CONTRIBUTING.md](CONTRIBUTING.md) explains.

Every build format-checks and lints every target, through the plugins in
`Plugins/`. The pre-commit hook runs the same checks on staged files, plus
gitleaks for secrets, and refuses key files (`.p12`, `.p8`, `.env`, …)
even when they're force-added. CI repeats all of it and also scans every
commit for secrets, so `--no-verify` only delays the failure.

How tests are written, and what CI enforces, is in
[docs/TESTING.md](docs/TESTING.md).

| Path | What's there |
|---|---|
| `Sources/SashwireCore` | Logic shared by the app and the CLI: the wire protocol, Kitty graphics, terminal input, layout, the security policy. No GUI, capture or input APIs. |
| `Sources/SashwireCLI` | Command-line logic, kept in a library so it can be tested. |
| `Sources/sashwire` | Thin entry point for the `sashwire` command. |
| `Sources/SashwireAppCore` | Sashwire.app's decisions: sharing, input, setup, the menu, updates. A library, so it can be tested. |
| `Sources/SashwireMac` | Sashwire.app's macOS adapters: ScreenCaptureKit, Accessibility, AppKit, Sparkle. No logic. |
| `Sources/SashwireApp` | Thin entry point for Sashwire.app. |
| `Sources/SashwirePOSIX` | System calls: sockets, the raw terminal, signals, process ancestry. |
| `Sources/SashwireCodeSign` | Checks a process's code signature against a code requirement. |
| `Plugins/` | Build plugins: swift-format and SwiftLint on every target. |
| `Tests/` | Swift Testing suites, one per module, end-to-end tests, and the shared fakes in `SashwireTestSupport`. |
| `scripts/` | Test runner, coverage gate, app build and release, each with its own tests. |
| `ThirdParty/` | Licenses of third-party code that ships in the app (Sparkle). |
| `docs/` | Testing and release guides, the design and plans, spikes, research, acceptance checks, and assets. |

## Contributing

Issues and ideas are welcome. How to set up, the house rules and how
pull requests work are in [CONTRIBUTING.md](CONTRIBUTING.md).
Contributions are licensed under GPL-3.0.

## Prior art

- [krd](https://github.com/zzjcool/krd) shows a Mac's whole desktop in a
  terminal over SSH. Sashwire differs in two ways: it works with individual
  windows, and it keeps macOS permissions on one signed app instead of
  granting them to every SSH session. The two projects share no code.

## Acknowledgements

Sashwire builds on these, and its About window credits them:

- [Sparkle](https://sparkle-project.org), the update framework. Its MIT
  license ships inside the app, beside Sashwire's.
- The [Kitty graphics protocol](https://sw.kovidgoyal.net/kitty/graphics-protocol/)
  and [Kitty keyboard protocol](https://sw.kovidgoyal.net/kitty/keyboard-protocol/),
  by Kovid Goyal, make this possible.
- [Ghostty](https://ghostty.org), by Mitchell Hashimoto, is the reference
  terminal.
- Apple's ScreenCaptureKit, Accessibility and AppKit.

## License

[GPL-3.0](LICENSE). You may use, study, share and modify Sashwire. If you
distribute it or a modified version, you must share the source under the
same license.
