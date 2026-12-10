# Casement: should the CLI also speak iTerm2's inline images protocol (OSC 1337 File)?

Research date: 2026-11-30. Scope: design spec
`docs/superpowers/specs/2026-11-30-casement-design.md`
(Architecture, `casement` CLI, Terminal UX, Risks). No repository files were changed.

## Recommendation (short)

**Do not add iTerm2's inline images protocol (IIP) in v1, and do not plan it for v1.x.** Keep the
v1 non-goal as written ("no Sixel or iTerm2 image fallback"). Instead:

1. **Treat iTerm2 as a Kitty-graphics terminal.** iTerm2 itself has implemented the Kitty graphics
   protocol, the Kitty keyboard protocol and SGR-pixel mouse (1016) for over a year. An iTerm2 user
   gains nothing from IIP that Kitty graphics does not already give them.
2. Add an **iTerm2 ≥ 3.7.9 spike** next to risk 3 (Ghostty), because iTerm2's Kitty implementation
   has had a long tail of bugs that hit exactly Casement's pattern (id reuse, multipart chunks,
   cache eviction, memory growth), and its animation-frame commands are still unimplemented.
3. In E03-02 (Kitty encoder), keep one cheap seam that would make IIP (or Sixel) possible later
   without building it now: **cell-aligned tiles**, and **cursor positioning owned by the caller,
   not the encoder**. Do not add a multi-backend abstraction until a second backend is actually
   scheduled (YAGNI).

The only clients that would actually gain from IIP are terminals that have IIP but not Kitty
graphics. Among the terminals checked, that is essentially **mintty/wsltty on Windows** (plus
fringe terminals such as Tabby and Bobcat, where the evidence conflicts). Every other IIP
terminal (iTerm2, WezTerm, Konsole, Warp, Rio, VS Code) also does Kitty graphics now.

IIP would also be a worse fit for the tile-diff design. It has no image ids, no delete, no re-place
and no "don't move the cursor" flag in iTerm2. Replacement semantics are unspecified and differ
between terminals. iTerm2 leaked memory for exactly this "draw over the previous image" pattern
until 3.7.8 (18 Nov 2026).

---

## 1. What the iTerm2 protocol can do (relevant to Casement)

Primary spec: https://iterm2.com/documentation-images.html. Escape-code reference:
https://iterm2.com/documentation-escape-codes.html. Behaviour beyond the doc was read from iTerm2
source on GitHub (gnachman/iTerm2, master, 2026-11-30): `sources/VT100/VT100Terminal.m`,
`sources/InlineImages/VT100InlineImageHelper.m` and
`sources/VT100Screen/VT100ScreenMutableState+TerminalDelegate.m`.

| Need for Casement | iTerm2 IIP (OSC 1337 File) | Kitty graphics (for comparison) |
|---|---|---|
| **Sequence** | `ESC ] 1337 ; File = [args] : <base64 file> BEL/ST`. Args: `name`, `size`, `width`, `height`, `preserveAspectRatio` (default 1), `inline` (default 0, so `inline=1` is required to display). The source also accepts undocumented `type`, `mode`, and `insetTop/Left/Bottom/Right` (`VT100Terminal.m executeFileCommandWithValue:`). | `ESC _ G <keys> ; <base64> ESC \` |
| **Placement** | **Cursor only.** The image is written at the cursor cell. No sub-cell pixel offset and no absolute position: send CUP first. | Also at the cursor, plus `X`/`Y` pixel offsets within the cell, Unicode placeholders, and relative placements. https://sw.kovidgoyal.net/kitty/graphics-protocol/ |
| **Cursor afterwards** | iTerm2 writes the image row by row, issuing a **linefeed between rows**, and leaves the cursor at column start+width on the image's last row (`VT100InlineImageHelper.m writeBaseCharacter:…`; the source also has `// TODO: Support scroll regions`). A tile whose bottom would pass the screen bottom therefore **scrolls the screen**. iTerm2 has **no `doNotMoveCursor`** for IIP. WezTerm (https://wezterm.org/imgcat.html), mintty (https://github.com/mintty/mintty/wiki/CtrlSeqs) and Konsole (source: `Vt102Emulation.cpp`) add a `doNotMoveCursor=1` extension. | `C=1` means no cursor movement. |
| **Sizing** | `width`/`height` as `N` (cells), `Npx`, `N%` or `auto`. With both set in cells and `preserveAspectRatio=0`, the image is stretched to exactly that cell box. The width is clamped to the columns left on the line, and the height is **capped at 255 rows** (`VT100InlineImageHelper.m`). Retina has been handled since 3.2.0. | Native pixel size, or `c`/`r` cells; source rect `x,y,w,h`. |
| **Transparency** | Yes, for formats with alpha (PNG and others). | RGBA (`f=32`) or PNG. |
| **Formats / compression** | "Any image format that macOS supports" (PNG, JPEG, GIF, PDF, PICT…; HEIC since 3.6.0). **No raw pixels.** Compression is whatever the file format does: PNG is lossless deflate; JPEG is lossy. | Raw RGB/RGBA, optionally zlib (`o=z`), or PNG (`f=100`). No lossy format. |
| **Image ids / replace in place** | **None.** In iTerm2 an IIP image becomes *cell content* (special image characters per cell), so drawing a new image over the same cells replaces them, exactly like overwriting text. The doc does not specify this. Warp, for example, stacks images instead (see §3). | Image id + placement id. "If you send two placements with the same image id and placement id the second one will replace the first … without flicker." |
| **Delete** | **None.** You erase by overwriting the cells (spaces, ED/EL), as with text. | `a=d` by id, placement, cell, region, z… |
| **Reuse / re-place** | **None.** Every redraw resends the full bytes. | Transmit once, place many times (`a=p`). |
| **Partial update of an image** | Not possible. You draw a new, smaller image over the cells. | Separate tile images, or animation frames `a=f` with `x,y` (not in iTerm2's Kitty implementation; see §2). |
| **Multipart** | Since 3.5: `MultipartFile=[args]`, then `FilePart=<b64>` × n, then `FileEnd`. It exists so images work in **tmux integration**. "iTerm2 also imposes a limit of 1,048,576 bytes" per sequence (3.5.0 notes: "Stop parsing OSC control sequences after 1 megabyte"). Casement tiles are far below 1 MB and tmux is a non-goal, so a single `File=` per tile suffices. | 4096-byte chunks with `m=1`. |
| **Animation / reuse** | Animated GIF only (since 2.9.20150512). No frame API. | Frame API (`a=f`, `a=a`, `a=c`). |
| **Drawing over an existing image** | In iTerm2, the covered cells are replaced. **Before 3.7.8 the replaced images were not freed**: "Inline images drawn over by newer ones, as a program showing a live picture does, stayed in memory until the tab was closed or its buffer cleared, so memory could grow by gigabytes in minutes" (3.7.8 notes, built 18 Nov 2026, https://iterm2.com/downloads.html). | Same id+placement replaces. iTerm2 fixed a stale-image bug on id reuse in 3.7.5. |
| **Scrollback / alternate screen** | Images are cells, so anything that scrolls carries them into history. In the alternate screen, lines only reach scrollback if the profile setting "Save lines to scrollback in alternate screen mode" is on *and* the screen scrolls. Casement never scrolls on purpose, but an IIP tile that overruns the bottom row will scroll (linefeeds, as above). | Images scroll with text; `C=1` avoids accidental scroll. |
| **Per-image cost inside iTerm2** | Each `File=` pauses iTerm2's token executor and hops to the main queue to ask `screenConfirmDownloadAllowed` (`VT100ScreenMutableState+TerminalDelegate.m terminalWillReceiveInlineFileNamed:` → `reallyWillReceiveInlineFileNamed:`). This is a likely bottleneck for hundreds of tiles per second; untested. | Kitty path is in Swift (`KittyImageController.swift`); not measured either. |
| **Trust gate** | If the advanced setting "Disable potentially insecure escape sequences" is on, iTerm2 shows 🚫 and discards the image (`VT100Terminal.m`, `VT100ScreenState.m terminalIsTrusted`). It is off by default. | n/a |
| **Responses** | None (fire and forget). | OK/error replies, which `q=1/2` suppresses. |

Other OSC 1337 pieces Casement could use: `ReportCellSize` returns `height;width;scale` in **points**
plus the backing scale (pixels = points × scale; values can be fractional) (escape-codes doc).
`Capabilities` is covered in §5.

## 2. Who implements IIP, and who would actually gain

### iTerm2's own Kitty support (the key fact)

- iTerm2's image doc: "In addition to it, iTerm2 also supports the Kitty graphics protocol (using
  APC G escape sequences)". https://iterm2.com/documentation-images.html
- Changelog (https://iterm2.com/downloads.html), test release 3.5.4beta2/3.5.5beta1, built
  2024-09-09: "Add support for the Kitty key reporting protocol. Add support for the Kitty graphics
  protocol (except animation)." The 3.5.x stable notes after that never mention Kitty graphics. The
  first stable that contains it appears to be **3.6.0 (2025-09-16)**. 3.6.1 then says "File and
  shared memory transfer for Kitty image protocol is now supported."
- Kitty-graphics fixes that matter for Casement's pattern:
  - 3.6.2–3.6.8: "Fix bugs in Kitty image protocol" (repeatedly).
  - 3.6.9 betas: `a=T` with id 0; base64 strictness.
  - 3.7.0 (2026-09-08): "Fix multipart Kitty image transmission where independently-encoded padded
    chunks did not decode".
  - 3.7.3 (2026-09-22): "Fixed unbounded memory growth with programs that animate using the Kitty
    graphics protocol. Each redrawn frame was kept for the life of the window".
  - 3.7.5 (2026-10-14): "transmitting a new image under an image id already in use kept drawing the
    old image".
  - 3.7.8 (2026-11-18): Kitty image cache evicted the oldest image rather than the least recently
    displayed one.
  - 3.7.9 (2026-11-20, security): "a crafted file … could run arbitrary commands by abusing the
    Kitty image and drag-and-drop protocols".
- **Animation frames are still unimplemented.** In `sources/InlineImages/KittyImageController.swift`
  (master), `executeLoadAnimationFrame`, `executeComposeAnimationFrame` and `executeControlAnimation`
  are each just `// TODO`. Partial updates on iTerm2 must therefore use separate tile images, which
  is Casement's current plan.
- Parsed keys in `KittyImageCommand.swift` include `f=24/32/100`, `o=z` (zlib), `t=d/f/t/s`,
  `C=1` (doNotMoveCursor), `q`, `U` placeholders, and `a=d` delete.
- Input:
  - SGR-pixel mouse: "DEC(RE)SET 1016" was added in **3.5.0** (2024-05-17), together with
    DECSET 2026 (synchronized updates).
  - Kitty keyboard: ucs-detect reports all five flags supported on **iTerm2 3.7.7**
    (https://ucs-detect.readthedocs.io/sw_results/iterm2.html).
  - 3.7.7 notes: Kitty keyboard now survives a later modifyOtherKeys request, "so Command keys" keep
    being reported.
- ucs-detect on iTerm2 3.7.7: Sixel yes, IIP yes, **Kitty graphics yes** ("query returned OK"),
  XTVERSION `iTerm2 3.7.7`, DA1 `ESC[?64;1;2;4;6;17;18;21;22;52c`, XTGETTCAP full.

### Matrix (images / keyboard / mouse)

Main sources: ucs-detect results (https://ucs-detect.readthedocs.io/results.html) plus each
project's own docs or source.

| Terminal | IIP | Kitty graphics | Kitty keyboard | 1016 | Gains from IIP? |
|---|---|---|---|---|---|
| iTerm2 ≥ 3.6 (macOS) | yes (native) | yes, no animation frames | yes | yes (3.5.0) | **No** |
| Ghostty 1.4 | no | yes, "100% of the published specification" incl. animation (1.4.0, 2026-10-27, https://ghostty.org/docs/install/release-notes/1-4-0) | yes | — | n/a (Kitty already) |
| WezTerm | yes, plus `doNotMoveCursor` | yes; `enable_kitty_graphics` defaults to **true** (wezterm `config/src/config.rs`); WezTerm docs list "Kitty graphics support" (https://github.com/wezterm/wezterm/blob/main/docs/features.md) | off by default (`enable_kitty_keyboard`) | — | No |
| Konsole | yes, plus `doNotMoveCursor`, `ReportCellSize` | subset: "Animation and transfer modes other than direct are not supported" (https://invent.kde.org/utilities/konsole/-/merge_requests/594); zlib handled (`Vt102Emulation.cpp`, `qUncompress`) | yes (source) | yes (source) | No |
| Warp (macOS/Linux) | yes | yes: "Warp also supports iTerm2 and Kitty Image protocols on macOS and Linux" (https://docs.warp.dev/terminal/more-features/files-and-links.md) | yes (https://docs.warp.dev/terminal/more-features/full-screen-apps) | — | No |
| VS Code terminal | yes (Linux/macOS) | **yes**, since a Feb 2026 xterm.js bump (commit "Enable kitty graphics protocol, bump xterm.js (#295701)"). Setting text: "The kitty graphics protocol is supported on all platforms"; images are off by default (`terminal.integrated.enableImages`). The public docs page still says Sixel/IIP only (https://code.visualstudio.com/docs/terminal/advanced). xterm.js README: Kitty support "still WIP" (https://github.com/xtermjs/xterm.js/tree/master/addons/addon-image) | `enableKittyKeyboardProtocol` defaults to true | yes (xterm.js) | Marginal: only if its WIP Kitty support fails |
| Rio | yes (Yazi: "renders images at incorrect sizes") | yes (ucs-detect 0.5.29) | yes | — | No |
| **mintty / wsltty** (Windows) | **yes**, plus `doNotMoveCursor` (mintty wiki CtrlSeqs; changelog "Graphic image output support (iTerm2)"). ucs-detect's cursor-advance probe did *not* detect it on 3.8.3 | **no** | **no** | yes ("Mouse mode 1016 with pixel coordinates") | **Yes**, the main beneficiary |
| Tabby, Bobcat | conflicting (Yazi lists IIP; ucs-detect found none on Tabby 1.0.230 / Bobcat 0.9.9) | no | ? | ? | Maybe (fringe) |
| Windows Terminal, foot, xterm | no (Sixel only) | no | WT and foot yes | — | No; they would need Sixel |
| Terminal.app, GNOME/VTE, Alacritty | no | no | — | — | No |

Bottom line: IIP's extra reach is mintty/wsltty users (and maybe Tabby/Bobcat). These are Windows
users SSHing into the Mac. The spec's stated client is Ghostty; the owner's own setups would not
benefit.

## 3. Feasibility of tile-diff on IIP

**Mechanically possible on iTerm2.** For each changed tile:

```
CUP row;col
ESC ] 1337 ; File=inline=1;width=<cols>;height=<rows>;preserveAspectRatio=0 : <b64 PNG> BEL
```

Then CUP again, because the cursor moved. Requirements:

- Tiles must be whole cells, with tile pixels = cols × cellW_px by rows × cellH_px, so the
  stretch-to-fill is 1:1.
- No tile may extend past the bottom row, or the linefeed-between-rows behaviour scrolls the screen.
- Because iTerm2 IIP images are cell content, a new tile replaces the old cells without layering,
  so there is no stale content and no reflow. Flicker is not expected if each frame is wrapped in
  DECSET 2026 (supported since 3.5.0), but this is **untested**.

Portability problems, each of which turns into a per-terminal code path:

- **Replacement semantics are not specified.** Warp issue #16586 (opened 2026-10-21, open):
  "iTerm2 inline images leave stale content when redrawn at the same cursor position". Warp stacks
  the new image over the old one and does not evict it. The reporter notes "iTerm2's published
  protocol documentation doesn't specify replacement behavior". The workaround is to write spaces
  first. https://github.com/warpdotdev/warp/issues/16586
- **Cursor behaviour differs.**
  - iTerm2: cursor ends at right of last row, scrolls if needed.
  - xterm.js: "Cursor gets positioned at the next cell of the last image line".
  - mintty: depends on modes 7730/8452/7780, and has `doNotMoveCursor`.
  - WezTerm, Konsole: `doNotMoveCursor=1` available.
  - ucs-detect's "1×1 image advances the cursor one column" probe failed on mintty even though
    mintty documents IIP, which shows how inconsistent this is.
- **No ids and no re-place.** Anything that needs a repaint must resend every tile's bytes:
  closing the picker or help overlay, a title-row redraw that touched image cells, focus change,
  terminal resize. Kitty can re-place by id or simply leave images under a text overlay.
- **Memory.** iTerm2 < 3.7.8 leaks every overwritten image ("gigabytes in minutes"), so IIP would
  need a hard minimum of 3.7.8. xterm.js keeps a FIFO image store (default 128 MB) and erases
  alternate-screen images on buffer switch.
- **Per-image main-thread hop** in iTerm2 (§1). This is unmeasured and could cap tiles per second
  well below what the bandwidth allows.

### Cost per update: local measurement

Script: a local benchmark (`encbench.swift`, not committed).
Run on an Apple M2 Max, macOS 26.6.2, Swift 6.4.2 `-O`, single thread.

**Content:** a synthetic 1600×1000 "app window": white text column at 26 pt (Retina-like), grey
sidebar, toolbar with blue buttons, and a 360×240 noise "photo" block as the worst case. No screen
capture was used.

**Encoders compared:**
- Kitty `f=24,o=z`: Apple deflate on raw RGB.
- iTerm2 PNG via ImageIO.
- A minimal hand-written PNG: RGB, filter None, zlib-wrapped deflate.
- JPEG q0.8 via ImageIO.

**Wire size** = bytes × 4/3 for base64, which both protocols use. Escape framing (≈ 30–70 B per
tile) is ignored.

| 128 px tiles (104 per window) | avg bytes/tile | encode ms/tile | full frame on wire | 10 % of tiles on wire | fps ceiling @ 20 Mbit/s, 10 % changed |
|---|---|---|---|---|---|
| Kitty raw RGB + zlib | 3 832 | 0.22 | 519 KB | 52 KB | **≈ 47** |
| IIP PNG, minimal encoder (filter None) | 4 025 | 0.41* | 545 KB | 55 KB | ≈ 45 |
| IIP PNG via ImageIO | 4 451 | 0.98 | 603 KB | 60 KB | ≈ 40 |
| IIP JPEG q0.8 | 6 044 | 0.13 | 818 KB | 82 KB | ≈ 30 |
| raw RGB, uncompressed | 46 154 | 0.02 | 6 250 KB | 625 KB | ≈ 4 |

\* Includes a naive Swift adler32 loop; with zlib's own adler32 it would be close to the deflate
time.

**Text-only tiles (36):** Kitty+zlib 2 285 B, PNG minimal 2 511 B, ImageIO PNG 3 153 B,
JPEG 8 343 B. JPEG loses badly on text and is lossy.

**Photo-like noise tiles, 64 px:** Kitty+zlib 10 389 B, PNG ≈ 10 500 B, **JPEG 3 885 B**.
JPEG's ≈ 2.7× win on photographic or video content is the one real IIP advantage, since Kitty has
no lossy format.

**64 px tiles (400 per window):** Kitty+zlib 68 KB per 10 % frame (≈ 36 fps), minimal PNG 73 KB
(≈ 33 fps), ImageIO PNG 86 KB (≈ 29 fps).

What this shows:

- **Bandwidth is not the deciding factor.** At 10 % change both protocols sit at roughly 30–47 fps
  on 20 Mbit/s, well above the ~10 fps target. A full-frame change (scroll, first frame) costs
  ≈ 0.5–0.6 MB, about 4–5 fps, for both.
- PNG is about 5–10 % larger than raw+zlib if Casement writes its own PNG. ImageIO's PNG is 15–40 %
  larger and about 4× slower per tile: ≈ 100 ms for a full 1600×1000 frame on one core. An IIP
  backend would need its own minimal PNG writer, or parallel encoding.
- Bottlenecks are on the terminal side: IIP's per-image overhead and the lack of reuse. These need
  a hands-on test.

## 4. Input on the terminals that matter

- **iTerm2:**
  - Kitty keyboard: yes, all flags (ucs-detect 3.7.7). The 3.7.7 notes say Command keys are
    reported under it.
  - SGR-pixel 1016: yes since 3.5.0.
  - The CLI's planned path therefore works unchanged. Open question: which Cmd combos iTerm2 keeps
    for its own menus (same question as risk 4 for Ghostty).
- **mintty**, the only real IIP-only target:
  - No Kitty keyboard ("does not support the Kitty keyboard protocol", ucs-detect).
  - It has a modifyOtherKeys-style `CSI … u` encoding of its own.
  - It supports 1016.
  - Fallback: the legacy encoding Casement already plans, plus the prefix-then-key route for Cmd.
    There is no Super/Cmd on a Windows client anyway.
- **WezTerm:** Kitty keyboard is off by default, so the legacy fallback applies unless the user
  enables it.

## 5. Detection over SSH (TERM_PROGRAM does not survive)

Send one batch at startup, then read replies until the DA1 reply arrives, plus a short grace
period:

```
ESC _G i=31,s=1,v=1,a=q,t=d,f=24;AAAA ESC \     Kitty support query (spec's recommended probe)
ESC _G a=q,i=32,e=T,C=1 ESC \                   optional: Kitty 0.50+ feature query (e= key)
CSI > 0 q                                        XTVERSION → "iTerm2 3.7.7", "mintty 3.8.3", "Rio 0.5.29"…
CSI 16 t                                         cell size in pixels (xterm); iTerm2 also: OSC 1337;ReportCellSize ST
CSI c                                            DA1 sentinel
```

- **Kitty:** "If you get back a response to the graphics query, the terminal emulator supports the
  protocol; if you get back a response to the device attributes query without a response to the
  graphics query, it does not."
  (https://sw.kovidgoyal.net/kitty/graphics-protocol/#querying-support-and-available-transmission-mediums)
  The `e=` feature query is new in kitty 0.50.0. Terminals that predate it either answer the plain
  query or stay silent, so treat a missing `e` as "unknown", not "no".
- **Windows clients behind ConPTY:** conhost answers DA1 itself while the Kitty APC reply
  round-trips to the real terminal, so the DA1 sentinel can arrive first. Vim patch 9.2.0633
  (2026-06-13) adds "a short grace period after the DA1 answer because ConPTY answers DA1 by
  itself" (https://groups.google.com/g/vim_dev/c/kpDAkc_1twQ/m/v7L1m1RgCQAJ). Casement should do
  the same: about 100–300 ms after DA1.
- **IIP has no reliable query:**
  - `OSC 1337 ; Capabilities ST` → `OSC 1337 ; Capabilities=<codes> ST` (feature reporting spec,
    https://iterm2.com/feature-reporting). iTerm2 answers it, and mintty since 3.7.x ("OSC 1337
    Capabilities Feature Reporting (#1341, iTerm2)"). Konsole does not (KDE Discuss feature
    request: https://discuss.kde.org/t/feature-request-implement-iterm2-terminal-feature-reporting-osc-1337-capabilities/41615).
  - **The FILE code is ambiguous.** The spec's code table gives both FOCUS_REPORTING and FILE the
    code `F`, and iTerm2's encoder emits exactly that (`VT100Output.m
    encodedTermFeaturesForCapabilities:`: `focusReporting ? @"F"` … `file ? @"F"`). Only a second
    `F` after `Sx` means FILE.
  - The alternative probe draws a 1×1 transparent image and checks the cursor with CPR
    (ucs-detect's method). It writes to the screen and misreads terminals with different cursor
    rules (it missed mintty).
  - In practice IIP detection would be: XTVERSION allow-list plus `Capabilities`, with all the
    fragility above.
- **Input modes:** `CSI ? u` queries Kitty keyboard flags. DECRQM `CSI ? 1016 $ p` checks
  SGR-pixel (iTerm2 answers DECRQM; ucs-detect shows 1006 "changeable").

## 6. Recommendation, design impact, risks

### Decision

- **v1:** Kitty only, as specced. Add "iTerm2 ≥ 3.7.9" as a documented, spiked secondary client.
  3.7.9 is the security fix and sits after the id-reuse, multipart, cache and memory fixes; 3.7.8
  is the bare minimum.
- **v1.x / v2:** revisit IIP only if Windows (mintty/wsltty) users ask for it. Sixel would reach
  more Windows users (Windows Terminal ≥ 1.22, foot, xterm) than IIP does. If a second backend is
  ever built, compare Sixel and IIP on reach first.
- **Never:** a hybrid that mixes Kitty for text tiles with IIP JPEG for photo tiles on terminals
  that have both. It would be cheaper on video-like content, but the two protocols' layering
  differs (Kitty draws an overlay layer, IIP writes cell content), which makes the mix fragile.

### Cheap seam for E03-02 (no speculative abstraction)

1. Keep tiles **cell-aligned** (integer cols × rows, pixel size = cells × cell pixel size). Kitty
   does not need this, but IIP and Sixel do, and it simplifies hit-testing too.
2. The Kitty encoder returns the bytes for "this tile at this cell rect". The **caller** owns CUP,
   save/restore cursor, and DECSET 2026 framing. Use `C=1` with Kitty anyway.
3. Keep a "resend every tile of a pane" path that does not depend on Kitty ids. It is needed for
   terminal resets, resize and reconnect regardless, and it is exactly what an id-less backend
   would use.
4. Name the Kitty-specific features the scheduler relies on (ids, placement replace, delete) in
   one place, so a future backend knows what to emulate.

A `TileEncoder` protocol with one Kitty conformer is fine *if TDD wants a fake*. Do not add IIP
types now.

### Risks if IIP were added

- **Memory blow-up:** iTerm2 < 3.7.8, Warp's stacking bug, and unknown behaviour in others.
- **Accidental scrolling:** a tile at or past the bottom row in iTerm2, which has no
  `doNotMoveCursor`.
- **Throughput:** iTerm2's per-image main-thread confirmation round trip.
- **No ids:** overlays such as picker, help and menu destroy image cells and force a full resend.
- **Detection:** the `F` code ambiguity; the cursor-advance probe misreads.
- **Test burden:** per-terminal quirks multiply the integration test matrix for a minority of
  users.

### Side findings for the spec

- **Risk 3 is partly outdated.** Ghostty **1.4.0 (2026-10-27)** now implements Kitty animation
  frames and relative placements: "Our Kitty graphics implementation now covers 100% of the
  published specification". Retransmitting an image id replaces the old image; transient images
  are evicted first. https://ghostty.org/docs/install/release-notes/1-4-0
- So Kitty `a=f` frame edits could update a pane in place on Ghostty ≥ 1.4, but **not on iTerm2**
  (TODO stubs). If that optimisation is ever pursued, gate it on the `e=f` feature query and keep
  separate tile images as the fallback.

## Open questions only a hands-on test can settle

1. **iTerm2 3.7.9, Kitty path:** sustained fps and CPU with ~10–100 tile images per frame; replace
   by same id+placement without flicker; `a=d` deletes; image-cache eviction (3.7.8 change) and
   memory over a 30-minute session.
2. **iTerm2 cell geometry:** cells can be fractional points (e.g. 8.5 × 17.5 pt at 2×). Can tiles
   be pixel-exact, or does iTerm2 resample Kitty and IIP images at cell boundaries? Compare
   `CSI 16 t`, `ReportCellSize` and TIOCGWINSZ over SSH.
3. **iTerm2 IIP, only if pursued:** per-image main-queue cost at 100+ images/s; confirm a tile
   ending on the last row does not scroll; flicker with and without DECSET 2026; memory on 3.7.8+
   vs 3.7.7.
4. **mintty/wsltty:** overwrite semantics (replace vs stack), cursor placement with
   `doNotMoveCursor=1`, and the throughput of its image decoder.
5. **iTerm2 Kitty keyboard:** which Cmd/Super combinations reach the program vs iTerm2's own menu
   shortcuts (mirror of risk 4).
6. **Detection timing over a real 30 ms RTT** link (and a Windows/ConPTY client): how long to wait
   after DA1 before declaring "no Kitty".

## Sources (all accessed 2026-11-30)

- iTerm2 inline images: https://iterm2.com/documentation-images.html
- iTerm2 escape codes (ReportCellSize, File, Capabilities pointer): https://iterm2.com/documentation-escape-codes.html
- iTerm2 feature reporting spec: https://iterm2.com/feature-reporting
- iTerm2 release notes (stable + test builds): https://iterm2.com/downloads.html
- iTerm2 source (master): https://github.com/gnachman/iTerm2. Files:
  - `sources/VT100/VT100Terminal.m`
  - `sources/VT100/VT100Output.m`
  - `sources/InlineImages/VT100InlineImageHelper.m`
  - `sources/InlineImages/KittyImageCommand.swift`
  - `sources/InlineImages/KittyImageController.swift`
  - `sources/VT100Screen/VT100ScreenMutableState+TerminalDelegate.m`
  - `sources/VT100Screen/VT100ScreenState.m`
- Kitty graphics protocol: https://sw.kovidgoyal.net/kitty/graphics-protocol/
- Ghostty 1.4.0 notes: https://ghostty.org/docs/install/release-notes/1-4-0
- WezTerm: https://wezterm.org/imgcat.html; `docs/features.md` and `config/src/config.rs` in https://github.com/wezterm/wezterm
- Konsole: https://invent.kde.org/utilities/konsole/-/merge_requests/594; `src/Vt102Emulation.cpp` in https://github.com/KDE/konsole
- mintty: https://github.com/mintty/mintty/wiki/CtrlSeqs; https://github.com/mintty/mintty/blob/master/wiki/Changelog.md
- VS Code: https://code.visualstudio.com/docs/terminal/advanced; `terminalConfiguration.ts` in https://github.com/microsoft/vscode (commit #295701)
- xterm.js image addon: https://github.com/xtermjs/xterm.js/tree/master/addons/addon-image
- Warp:
  - https://docs.warp.dev/terminal/more-features/files-and-links.md
  - https://docs.warp.dev/terminal/more-features/full-screen-apps
  - https://github.com/warpdotdev/warp/issues/16586
- Cross-terminal probe results: https://ucs-detect.readthedocs.io/results.html (and per-terminal pages for iterm2, mintty, rio)
- Yazi image-preview terminal table: https://yazi-rs.github.io/docs/image-preview
- Vim ConPTY/DA1 note: https://groups.google.com/g/vim_dev/c/kpDAkc_1twQ/m/v7L1m1RgCQAJ
- KDE Discuss, OSC 1337 Capabilities request: https://discuss.kde.org/t/feature-request-implement-iterm2-terminal-feature-reporting-osc-1337-capabilities/41615
