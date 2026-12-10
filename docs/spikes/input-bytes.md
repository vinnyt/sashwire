# Spike E02-04: what the terminal sends for keys and the mouse

## Question

Which bytes does a Kitty-graphics terminal send over SSH for keys,
modifier keys, Cmd shortcuts, clicks, drags, the wheel, focus and paste,
with the Kitty keyboard protocol on and off? Which of them can Sashwire
forward to the Mac, and what does it need to undo?

## Setup

- Date: 2026-12-01.
- Terminal: Ghostty 1.4.0 (XTVERSION reply `ESC P >|ghostty 1.4.0 ESC \`)
  on a macOS client, connected over SSH. `TERM=xterm-ghostty`.
- Kitty keyboard flags 31 pushed; the terminal answered `CSI ? 31 u`. A
  second round with the flags popped (legacy keys). SGR-pixel mouse
  reports, focus events and bracketed paste on.
- A script on the far end recorded the bytes that arrived for each
  prompt. The capture file stays outside the repository. Its prompt labels
  drifted from the keys actually pressed, so each fixture row taken from
  it is labelled by decoding its bytes:
  `Tests/SashwireCoreTests/Fixtures/Input/ghostty-1.4.0-macos-*.tsv`.

## Findings

Kitty keys (flags 31):

- Modifier keys are events of their own: left shift is key 57441, left
  ctrl 57442, left alt (Option) 57443, left super (Cmd) 57444. Each
  arrives pressed (`CSI 57441;2u`) and released (`CSI 57441;1:3u`); every
  release carries event type 3 (`:3`).
- Super is modifier bit 8, so a Cmd shortcut arrives with modifiers 9:
  Cmd-C is `CSI 99;9u`.
- Cmd shortcuts that arrive as key events: C, S, B, L, R, I, Y, P and
  Shift-Z. Cmd-Left arrives only as Ghostty's keybind byte (below).
- Cmd shortcuts Ghostty keeps for itself, so that only a stray release or
  nothing arrives: A (only `CSI 97;1:3u`), Z, F, Return, and V, which
  arrives as a bracketed paste of the client Mac's clipboard. In the
  Cmd-click round only super's press and release arrived, not the click.
  Elsewhere, clicks made while super was held arrived as plain clicks:
  SGR reports have no super bit.
- Option arrives as alt with no text: Option-A is `CSI 97;3u`, Option-E
  `CSI 101;3u`. Nothing is composed on the client.
- Ghostty's default keybinds answer some keys with bytes of their own:
  Cmd-Left sends `0x01` (then Left's release, `CSI 1;1:3D`), Option-Left
  sends `ESC b`.

Mouse, focus and paste:

- SGR-pixel reports are in device pixels: all 1,935 captured reports have
  even coordinates (x 180 to 1712, y 530 to 1628), points times 2 on the
  client's Retina display.
- Buttons 0 and 2 press (`M`) and release (`m`); drags are 32 and 34; alt
  adds 8 and ctrl 16. The wheel is 64 to 67 (up, down, left, right), many
  reports per trackpad gesture.
- Ghostty keeps Shift-click: in the Shift-click round only Shift's press
  and release arrived, and no captured report has the shift bit (4).
- Focus changes, `CSI I` and `CSI O`, arrive interleaved with keys and
  mouse reports.

Legacy keys (flags popped):

- Plain bytes, no releases and no modifier keys: `a`, `A`, `0x01` for
  Ctrl-A, `ESC a` for Option-A, `ESC [ Z` for Shift-Tab, `ESC [ A` for Up,
  `ESC O P` for F1, `ESC [ 15 ~` for F5.
- Once, Ctrl-[ arrived as `CSI 91;5u` although the flags were popped.

## Decisions

- Super is forwarded as Cmd.
- The Cmd shortcuts Ghostty keeps are sent with the prefix: Ctrl-] then
  the key sends Cmd + that key.
- In Kitty mode real keys never arrive as raw bytes, so Ghostty's keybind
  output is mapped back to the keys pressed: `0x01` to Cmd-Left and
  `ESC b` to Option-Left, as captured, and by the same defaults `0x05` to
  Cmd-Right and `ESC f` to Option-Right (not captured). In legacy mode
  these stay Ctrl-A, Ctrl-E, Option-B and Option-F.
- Cmd-click: the CLI remembers the modifiers of the last key event and
  adds Cmd to mouse events while super is held.
- Kitty keyboard flags 31 (disambiguate, event types, alternate keys, all
  keys as escape codes, associated text), as captured, so the fixtures are
  exactly what the CLI receives.
- Known limit: a paste stalled for 1 s or more ends by its timeout, and
  the rest of it decodes as input. In legacy mode it is typed as keys and
  can arm the prefix; in Kitty mode its plain bytes are taps, which the
  forwarder drops (Task 13), but an escape sequence in that rest is sent
  as a key.

## Open

- A Linux client: its terminal keybinds differ and it has no Cmd key. No
  capture yet; the fixture format takes one when it exists.
- Shift-click never reached the far end (Findings). Task 16 checks whether
  Ghostty ever reports it.
- Unverified: Ghostty's macOS defaults may bind Cmd-Backspace to
  `text:\x15`, which arrives as Ctrl-U. Task 16 checks; if it does, Task
  13's keybind map can add it.
