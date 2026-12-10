# Slice 2: keyboard and mouse input — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** While `casement show` draws a window, the keys, clicks, drags and scrolls made in the terminal reach that window on the Mac; prefix Ctrl-] then `q` quits.

**Architecture:** One bounded parser in CasementCore (`TerminalInputParser`) turns everything the terminal sends into `TerminalInput` values: Kitty keyboard protocol (flags 31) and legacy keys, SGR and SGR-pixel mouse, focus, bracketed paste and the probe's replies. CasementCLI runs the prefix machine, translates keys to macOS key codes, maps pointer positions to frame pixels and sends wire `InputEvent`s. Casement.app accepts input only for the window its session shares now and only with Accessibility; it maps frame pixels to global points, raises and focuses the window before a press, posts CGEvents through `InputPosting`, and releases whatever it pressed when the share stops. Every rule lives in a gated module; CasementMac only translates.

**Tech Stack:** Swift 6.2 tools, Swift 6 mode, Swift Testing; Foundation; ApplicationServices (`AXUIElement*`, `AXIsProcessTrusted`) and CoreGraphics (`CGEvent`, `CGWindowListCopyWindowInfo`) in CasementMac only.

**Spec:** `docs/superpowers/specs/2026-11-30-casement-design.md`: Constraints (Kitty keyboard protocol, SGR-pixel mode 1016), Architecture, Input, Terminal UX (prefix), Security (rows "Malformed or hostile terminal input" and "Leaking what was seen or typed"), Testing, Build order step 2. Builds on slice 1 (`docs/superpowers/plans/2026-11-30-slice-1-view-only.md`, merged at `694aa4b`) and does not redefine its types. Protocol specs: Kitty keyboard <https://sw.kovidgoyal.net/kitty/keyboard-protocol/>, xterm control sequences <https://invisible-island.net/xterm/ctlseqs/ctlseqs.html>.

**Tickets:** CAS-16 (E03-04 parser), CAS-8 (E02-04 byte captures), CAS-18 (E03-06, prefix part only), CAS-39 (E05-05 forwarding), CAS-29 (E04-06 injection), CAS-25 (E04-02, Accessibility status part only). CAS-5 (E02-01) is only observed in Task 16.

**Evidence:** Ghostty 1.4.0 input captured by the owner over SSH from a macOS client on 2026-12-01 (Kitty flags 31, SGR-pixel mouse, then legacy keys). The capture file stays outside the repo; Tasks 1–3 check in decoded, relabelled excerpts. Its prompt labels are unreliable (actions often landed one prompt late), so every fixture is labelled by decoding its bytes.

**Depends on:** main at `694aa4b`. The PRs merge in order 1, 2, 3, 4: PR 2 uses `ControlCharacters` from PR 1; PR 3 uses `MacKeyCode` and `EdgeClamp`, which PR 2 adds to CasementCore. PR 2 also goes before PR 3 because a slice 1 app answers `input` with `unsupported`, which would end a show at the first key.

## Global Constraints

Still binding from slice 1, verbatim:

- Swift 6 language mode, strict concurrency, `.treatAllWarnings(as: .error)`, macOS 15 minimum, no third-party dependencies. Every new target uses `strictSettings` and both `lintPlugins`, and declares every module it imports.
- Swift Testing only (`@Suite`, `@Test("plain-English behaviour")`, `#expect`, `#require`); never XCTest. Fakes live in the test-support target `Tests/CasementTestSupport` (as `docs/TESTING.md` says), never in `Sources/`.
- swift-format strict (100 columns); SwiftLint strict: cyclomatic complexity ≤ 10, function body ≤ 50 lines, identifiers ≥ 3 characters except `id, x, y, i, ok` (write `fileDescriptor`, `terminal`, `ancestor`, never `fd`, `t`, `a`, `d`). No force unwrap, `try!` or IUO; every public declaration has a `///` comment.
- Coverage ≥ 95% lines for each gated module: CasementCore, CasementCLI, CasementPOSIX, CasementCodeSign, CasementAppCore. Ungated: `casement`, `CasementApp`, `CasementMac`. They only translate calls; every decision (filters, geometry, policy, error mapping, loops, text) lives in a gated module.
- Focused run: `env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" LANG=en_US.UTF-8 swift test --filter <Suite>`. Full run: `scripts/test.sh`. Never run SwiftPM or `build_app.py`'s subprocesses with the full shell environment; never print the environment. Never `--no-verify`.
- Pointer code only in CasementPOSIX. The one documented exception is the `Data(bytes:count:)` copy out of a locked `CVPixelBuffer` in CasementMac (the spec's "Other rules" say so after Task 3).
- Every string from another app reaches the terminal only through `TerminalText.fitted(_:toCells:)` and the menu only through `MenuText`, which calls it too. Strings sent on the wire go through `WireLimits.clampedForWire(_:)`.
- Logs: session start/stop, window ids and typed errors only. Never frame bytes, titles, app names or keys.
- Fixed identifiers: app `org.vinnyt.casement`, CLI `org.vinnyt.casement.cli`, team `6M4Q9X8ZTT`. Socket `~/Library/Application Support/Casement/casement.sock`, directory 0700, socket 0600.
- Both ends check each other from the first connection. The app requires same UID, `anchor apple generic and certificate leaf[subject.OU] = "6M4Q9X8ZTT" and identifier "org.vinnyt.casement.cli"`, and an ancestor whose `proc_pidpath` is `/usr/libexec/sshd-session` or `/usr/sbin/sshd` with real uid 0; names are never trusted. The CLI requires the listener to have the same UID and satisfy `anchor apple generic and certificate leaf[subject.OU] = "6M4Q9X8ZTT" and identifier "org.vinnyt.casement"`. The app refuses to start serving if any other program holds the socket. No environment variable, runtime switch or DEBUG flag relaxes any check.
- Dev builds (`scripts/build_app.py`) are signed `--options runtime --timestamp=none` with no entitlements, so offline rebuilds work; release builds (E07-02) use `--timestamp`. The Screen Recording grant survives rebuilds because the identifier and the Developer ID designated requirement stay the same.
- Named constants for every protocol value and limit; enums instead of boolean parameters; early returns; braces always.

New in slice 2:

- **Pointer exception, widened (Task 8):** besides the `CVPixelBuffer` copy above (the "Task 3" there is slice 1's), CasementMac may pass Accessibility out-parameters (`AXUIElementCopyAttributeValue`, `AXValueGetValue`, `AXUIElementGetPid`) with Swift's inout-to-pointer `&`, and typed text to `CGEvent.keyboardSetUnicodeString` as a Swift array; every such pointer lives only for the call. Nothing else in CasementMac touches pointers.
- **Scrubbed builds:** a task's `swift build` is always `env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" LANG=en_US.UTF-8 swift build`.
- **One copy of each shared rule,** in CasementCore: control characters (`ControlCharacters`, Task 2), the clamp choice (`EdgeClamp`, Task 4) and Mac key codes (`MacKeyCode`, Task 4).
- **Fixture bytes in other test targets:** CasementCLITests and CasementEndToEndTests can't read CasementCoreTests' resources, so they write a fixture's bytes as a string literal with a comment naming the row (file and label).
- **Never log input.** No log line, `SessionEvent`, error message or test output holds a key, key code, typed text or mouse position. The only input-related log event is `.permissionMissing(.accessibility)`, which carries nothing. Passwords are typed through this path.
- **Input reaches only the window the session shares now**, and a key down, mouse down or scroll is posted only after that window is confirmed frontmost and focused. Every key and button the app pressed is released when the share stops, however it stops.
- The CLI never calls input APIs: it sends `Message.input` only. The app posts only through `InputPosting` and raises windows only through `WindowFocusing`.
- **Visibility:** each task states the access level of everything it adds. New declarations are `internal` unless another module uses them. No existing `private` member is widened in this slice; a task that finds it needs one stops and asks the owner.
- **Cross-branch contract with `feat/permission-setup`** (its plan `docs/superpowers/plans/2026-12-01-permission-setup.md`, section "Coordination with slice 2"): one event, `SessionEvent.permissionMissing(.accessibility)` (there is no `.accessibilityMissing` event); one `FakePermissions` (`final class`, `set(_ kind: PermissionKind, _ permission: Permission)`); the menu's Accessibility status is setup's `MenuText.permissionsLine` (its Input mark), not a line of this slice's; refusal texts are constants and tests never repeat them (`SessionReplies.accessibilityMissing` takes the contract text "Casement.app doesn't have Accessibility permission, so keys and clicks are ignored. Its setup window is waiting on the Mac's screen." in whichever branch merges second); `InputSupport.current` becomes `.available` in whichever lands last of setup's PR 1 and this plan's PR 3; the shared declarations (`PermissionKind`, `InputSupport`, `PermissionReading.accessibility()`, the Accessibility reader, `FakePermissions`, `SessionEvent.permissionMissing`) are copied here only while setup's PR 1 isn't on main, with setup's file names and text, and the second to merge deletes its own copies. This slice adds no prompting, no System Settings links, no windows or panels, no "Not now" and no relaunch: those belong to that branch.
- Tests never spawn load generators, busy loops or stress tools. Random tests use the fixed-seed `SplitMix64`, print the seed on failure and feed at most 64 KiB.
- Function names normally under 30 characters. Conventional Commits ≤ 50 characters, signed; each pull request references its tickets.
- Four pull requests, each green under `scripts/test.sh`: PR 1 `feat/slice2-parser` (Tasks 1–3), PR 2 `feat/slice2-app-input` (Tasks 4–9), PR 3 `feat/slice2-cli-input` (Tasks 10–14), PR 4 `feat/slice2-acceptance` (Tasks 15–16). Tasks on one branch build on each other.

## Review Focus

1. **The SSH connection drops, or the CLI is killed, while a key or mouse button is held** (mid-drag, a held arrow key). Expected: when the share ends the app posts the matching key-ups and mouse-up, so nothing on the Mac stays pressed (Task 6 `stopReleasesHeld`, Task 9 `sessionEndReleasesInput`, Task 15 `heldKeyReleasedOnDrop`).
2. **Another window is in front on the Mac**: another app covers the shared window, or the shared app opened a new window or native tab that became key (Cmd-N). Expected: a press goes to the shared window only once it is raised and confirmed focused; its whole focus wait is bounded by a 300 ms wall-clock deadline (`InputInjector.focusBudget`, from the press's first check, checked after every step), and a press not confirmed within it is dropped, never posted late and never sent to whatever is in front. A tab shares its window's frame, so the focused window must match the shared one's title as well as its frame (Task 5 `stateRules`, Task 6 `givesUpAfterTenChecks`, `stopDuringFocusWait`, Task 9 `focusDeadlineDrops`, `lateFocusDropped`, Task 16 check 8). Known limit: windows with the same frame and the same title (two tabs showing the same name) can't be told apart. A possible later hardening: also require the shared window ID to be the front on-screen layer-0 window in `CGWindowList` order.
3. **A paste holds control bytes, escape sequences or the prefix** (`"\u{1D}q"`), or is huge. Expected: it is typed as text only, never decoded as keys or commands, and capped at 4 096 characters, unless the paste stalls for 1 s or more: see the stall limit in Review Focus 4 (Task 3 paste rows, Task 13 `pasteTypesText`, `pasteCapped`).
4. **A lone Esc, or a sequence split across reads on a slow link.** Expected: a sequence split within 50 ms still decodes. Bytes that arrive after a stall of more than 50 ms are decoded afresh. In Kitty mode every real key arrives as a CSI sequence (Esc as `CSI 27 u`), so what a stall leaves behind can only decode as taps, and the forwarder sends no tap but the mapped Ghostty keybinds: a timed-out ESC or ESC + introducer, and the tail of a split sequence (`\e[<0;400;25`, stall, `0M` → taps `0`, `M`), are dropped, never typed into the Mac window. In legacy mode a lone ESC is Escape after 50 ms, and a split `ESC [ A` can still arrive as Escape, `[`, `A`: a known limit of the legacy encoding. Known limit, both modes: a paste stalled for 1 s or more ends by its timeout and the rest of it decodes as input; in legacy mode it is typed as keys and can arm the prefix, in Kitty mode its plain bytes are taps and are dropped, but an escape sequence inside it is sent as a key. Accepted: it needs a stall of 1 s or more in the middle of a paste, and closing it would need the parser to emit a stray paste end (Task 2 `escapeThenSequenceAcrossReads`, Task 13 `kittyStalledTailDropped`, Task 14 `escapeSentAfterTimeout`, `staleIdleIgnored`).
5. **Super is forwarded as Cmd, so the terminal can send shortcuts that lock or log out the Mac** (Ctrl-Cmd-Q, Shift-Cmd-Q, Opt-Shift-Cmd-Q) or open Force Quit (Opt-Cmd-Esc). The Mac can't be unlocked remotely. Expected: never posted (Task 4 `blockedShortcuts`).

---

## Decisions (settled here)

**Terminal side (CLI and CasementCore)**

- **One parser.** `TerminalInputParser` replaces slice 1's `TerminalReplyParser` (deleted in Task 10). The probe's answer and the first keys can arrive in one read, and an `ESC [` must be framed once, so replies and keys share one state machine. PR 1 builds it beside the old parser; nothing in the CLI changes until Task 10.
- **Kitty keyboard flags 31** (disambiguate 1, event types 2, alternate keys 4, all keys as escape codes 8, associated text 16), the configuration the Ghostty captures were made with, so the fixtures are exactly what the CLI receives. Alternate keys are parsed and ignored. Pushed with `CSI > 31 u` after entering the alternate screen and popped with `CSI < u` before leaving it (the main and alternate screens keep separate stacks, so a crash can't leave the main screen in Kitty mode).
- **Modes while showing:** `?1000` and `?1002` (press, release and drag; no `?1003` hover), `?1006` SGR, then `?1016` SGR-pixel when supported, `?1004` focus events, `?2004` bracketed paste. Reset in reverse before leaving the session, on every exit path.
- **Detection:** the probe adds `CSI ? u` and DECRQM `CSI ? 1016 $ p` before DA1. A `CSI ? <flags> u` reply means Kitty keys, otherwise legacy; DECRPM `set`, `reset` or `permanentlySet` for 1016 means pixel coordinates, otherwise cell coordinates (mapped to each cell's centre).
- **Ctrl-C and `q` go to the window.** Raw mode clears `ISIG`, so typed Ctrl-C is a key, never SIGINT. `SIGINT`, `SIGTERM` and `SIGHUP` from outside still end the show cleanly, as in slice 1. Only during detection, before the window is shown, does Ctrl-C still quit. Prefix `q` quits with exit 0.
- **Prefix:** Ctrl-], no timeout, no config file. Prefix prefix sends Ctrl-]; prefix `q` quits; prefix + any other key sends Cmd + that key (its text dropped). Keys reserved for slice 3's bindings (`|`, `-`, `o`, `w`, `m`, `x`, `?`, the arrows) do nothing after the prefix, so slice 3 never changes what an existing key does.
- **Key phases:** in Kitty mode a press is sent as down and its release as up; a key that was never sent down never sends up. Encodings that never report a release (raw bytes, ESC + byte, SS3, `CSI Z`) are `tap`s, sent as down then up at once; in legacy mode every press is a tap. In Kitty mode real keys never arrive as taps, so only the mapped keybind taps are sent (next item). A repeat is another down.
- **Ghostty's keybinds, undone.** In Kitty mode real keys never arrive as raw bytes, so raw bytes come from the terminal's own bindings. Ghostty's defaults are mapped back to the keys pressed: `0x01` → Cmd-Left, `0x05` → Cmd-Right, `ESC b` → Opt-Left, `ESC f` → Opt-Right (capture: Cmd-Left gave `0x01` then the Left release; Opt-Left gave `ESC b`). In legacy mode they stay Ctrl-A, Ctrl-E, Opt-B, Opt-F. In Kitty mode a tap is sent only when it is one of these mapped keybinds (or one added to the map later); every other tap is dropped before the prefix sees it, since it can only be the tail of a stalled sequence, a timed-out ESC or ESC + introducer, or the plain bytes of a stalled paste's rest, and must never be typed into the Mac window. An escape sequence in that rest is not a tap and is sent as a key: an accepted known limit (Review Focus 4). Trade-off: a person's own Ghostty `text:` keybinds are dropped in Kitty mode too, and so is Ghostty's default Cmd-Backspace `text:` keybind, if it has one (Task 16 checks).
- **Cmd for clicks.** SGR has no super bit. In Kitty mode every key event reports the modifiers held, including the modifier keys' own events, so the forwarder keeps the last reported set and adds Cmd to mouse events while super is held (capture: Cmd held over plain clicks). Focus lost forgets it.
- **Option is a modifier,** not composed: Opt-E arrives as `e` + alt with no text and is posted as key code `e` + Option, so macOS composes the accent itself.
- **Pointer:** pane pixel → frame pixel inside the drawn picture, which is the placement's whole cells (Kitty stretches the image over them). A press, move or wheel outside the picture (title row, letterbox bars) is dropped, and so is its later release; a release or drag of a button sent down is clamped to the picture's edge, so a drag that leaves the pane still ends. SGR-pixel coordinates are taken as 0-based device pixels, the same unit as the terminal's reported size; the origin isn't verified (at most a pixel off).
- **Scroll:** one wheel report is one line: up `scrollY` +1, down −1, left `scrollX` +1, right −1 (CGEvent's wheel signs). Consecutive wheel reports at one position in one read are summed into one event, clamped to `Int16`: trackpads send dozens per gesture.
- **Paste** (`?2004`): pasted text is never decoded as keys or prefix commands, unless the paste stalls for 1 s or more (the known limit in Review Focus 4). Each character is typed as a key; CR, LF and CRLF become Return, tab becomes Tab, other control characters are dropped; at most 4 096 characters per paste.
- **Focus lost** releases every key and button the CLI sent down, forgets held modifiers and disarms the prefix.
- **Timeouts:** a sequence still open 50 ms after its last byte ends (the parser makes a lone ESC Escape and ESC plus one introducer byte Alt + that byte; anything longer is dropped); an open paste ends after 1 s without bytes. In Kitty mode Esc arrives as `CSI 27 u`, so the forwarder drops those timed-out taps, as it drops every tap but the mapped keybinds (Ghostty's keybinds, above); in legacy mode they are sent.
- **No input before the first frame.** The CLI discards input actions until the first frame of the shown window has arrived (prefix `q` still quits). The window isn't visible yet, mouse positions can't be mapped, and it orders the socket: the app can refuse input only after a frame.
- **Accessibility refusal keeps the show:** once a frame of the shown window has been read, an `ErrorReply` with code `permissionMissing` is the app refusing input. It replaces the title row (fitted) and the show goes on. Before any frame, it is the app refusing `show` (Screen Recording) and ends the show as in slice 1. Any other error reply still ends the show. The notice stays until the show ends.

**App side (CasementAppCore, CasementMac)**

- **Gate per event:** input for a window the session doesn't share now is dropped without a reply. While remote viewing is off it is refused with the existing `SessionReplies.remoteViewingOff`, as the spec requires (the switch is fixed on in this slice, so only a fake turns it off); the CLI ends the show on it, as on any refusal but Accessibility's. Without Accessibility it is refused with `SessionReplies.accessibilityMissing` (`ErrorCode.permissionMissing`, names Accessibility) and `.permissionMissing(.accessibility)` is logged, which, once setup is in, brings its window up at the Mac; viewing continues. Each refusal is sent once per share until input works again. One `shouldReport()` flag per share covers both refusal kinds, so a run of refusals that starts with remote viewing off reports only that, even if Accessibility goes too; a later slice that adds the remote-viewing switch must revisit this. A refusal first releases every key and button the share's input holds (`InputInjector.releaseHeld()`): the refused events can't release them, and a key left held would make its next down a repeat, posted without a focus check. The session delivers these refusals itself, not through `AppSession.reply(_:)`, which after setup's PR 1 matches only the exact Screen Recording refusal constant (it has no Accessibility case); slice 2 records its own `.permissionMissing(.accessibility)` event. `.status` is still not sent.
- **Mapping:** frame pixel → global point per axis, from the share's display origin, its capture `sourceRect` and the size of the last frame sent (the capture's `outputSize` before any frame). Per axis, because a frame's sides are rounded separately; slice 1's `CoordinateMapping.screenPoint` assumes one scale, so it is not used, and it stays in place (no deletion in this slice). A down, move, scroll outside the frame is dropped; an up or drag is clamped to its edge. Every mapped point is then kept `ShareGeometry.displayEdgeInset` (2 pt) inside the display on each side, for presses, moves, drags, releases and scrolls, so a drag out of the pane never reaches a hot corner (Lock Screen, Screen Saver), the auto-hidden Dock or the menu bar; the share therefore holds its display's frame, not only its origin. The display's frame is read when the share starts; rearranging displays during a share isn't followed.
- **Focus:** before a key down, mouse down or scroll, the app checks that the window's app is frontmost and its focused window is the shared one: its frame within 1 point and the same title, an empty title counting as none (a native tab shares its window's frame, so the title tells them apart). If not, it raises (Accessibility only: `AXFrontmost`, `AXRaise`, `AXMain`) the window matched by frame within 1 point and, when the shared window has a title, that title (a frame match with another title, such as a sibling tab, is never raised: the focus check would refuse it anyway; an untitled shared window takes the first untitled frame match, else the first), and checks again every 20 ms, 10 times; still not focused → the event is dropped. The whole wait is bounded by a 300 ms wall-clock deadline (`focusBudget`) on the injected clock, counted from the press's first check and checked after every step: a step that ends past it drops the press as unfocused, even a check that found the window focused, so a press is never posted late. If the app answers that it has no focused window, being frontmost is enough; a failed or timed-out Accessibility read, or a window whose frame can't be read, counts as not focused (fail closed). CasementMac only reports raw Accessibility outcomes; `WindowMatching` decides. A repeat of a held key gets a single check, with no raise and no wait: not focused → the repeat is dropped and the key stays held, so its up still posts. Ups, drags and moves follow their down without a check. Known limit: windows with the same frame and the same title can't be told apart; a possible later hardening is to also require the shared window ID to be the front on-screen layer-0 window in `CGWindowList` order.
- **Posting:** CGEvents from a `.hidSystemState` source to the HID tap. A down or scroll at a point other than the pointer's last posted point is preceded by a move there. Clicks count to 3 (same button, within 500 ms and 4 points). A key down of a held key is an autorepeat. A key with Command or Control held carries no text (nor does its repeat), so an app that reads text rather than key codes can't type it; Shift and Option keep it. A key with no key code is typed as text with key code 0, Cmd and Ctrl removed, down and up at once. Text is cut to whole characters within 20 UTF-16 units (CGEvent's limit) with control characters removed.
- **Never posted:** Ctrl-Cmd-Q (lock screen), Shift-Cmd-Q and Opt-Shift-Cmd-Q (log out), Opt-Cmd-Esc (Force Quit). Cmd-Q is allowed. They are matched by US key position (key code), which assumes the Mac uses a US layout; on another layout these shortcuts sit on other keys. Task 16 records the Mac's layout.
- **Secure Event Input:** keys are posted whatever its state; Task 16 records whether they reach a password field. Nothing about it is logged.
- **Release on stop:** the share's injector remembers held keys and buttons and posts their ups when the share stops (hide, replaced, window closed, session end); later events for it are dropped.
- **Wire:** no format change, no version bump. `MouseEvent.scrollX` and `scrollY` docs gain their signs.

## Not in this slice

Resizing the real window to the pane (E04-07), splits, the picker, the text menu bar (prefix `m`), the config file and prefix timeout (rest of E03-06), the permission setup window, prompting, System Settings links and the menu's permissions line (permission-setup branch), the "Allow remote viewing" switch (the input path already checks the setting), hover (`?1003`), mouse buttons 4 and up, clipboard sync, tile diffing, adaptive rate, locked-screen handling (E02-01: Task 16 notes what happens), and Ghostty captures from a Linux client (E02-04's other edge case; the fixture format takes them when they exist).

## File structure

```
Package.swift                         CasementCoreTests: resources [.copy("Fixtures")]
docs/spikes/input-bytes.md            Ghostty captures, Cmd decision, live results (Tasks 1, 16)
Sources/CasementCore/Terminal/        TerminalInput, TerminalInputParser (+Replies, +Keys, +Mouse,
                                      +Paste), InputModes; TerminalControl (modified);
                                      TerminalReplyParser (deleted, Task 10)
Sources/CasementCore/                 Text/ControlCharacters (Task 2), Geometry/EdgeClamp and
                                      Wire/MacKeyCode (Task 4)
Sources/CasementAppCore/              PostedInput, ShareGeometry, ClickCounter, InputState,
                                      WindowMatching, InputSeams, InputInjector; ActiveShare,
                                      SessionState, ShareController, AppSession, SessionReplies
                                      (modified); shared with setup, only while its PR 1 isn't
                                      on main: PermissionKind (new), SessionEvent, Seams
Sources/CasementMac/                  CGEventPoster, AXWindowFocus, SystemInputClock;
                                      AccessibilityPermission (shared with setup, as above)
Sources/CasementApp/AppDelegate.swift input dependencies
Sources/CasementCLI/                  KeyTranslation, PointerMapping, PrefixKeys,
                                      InputForwarder (+Keys, +Pointer), ShowFlow+Input;
                                      KittyProbe, ShowFlow*, ShowInbox (modified)
Tests/CasementCoreTests/Fixtures/Input/*.tsv, Terminal/*, Support/*
Tests/CasementTestSupport/            FakePoster, FakeFocus, FakeInputClock; FakeSettings (now
                                      mutable); FakePermissions (setup's class, shared as above)
```

---

## PR 1 — `feat/slice2-parser` (CAS-16, CAS-8)

### Task 1: Input vocabulary, framing and replies

**Files:**
- Create: `Sources/CasementCore/Terminal/TerminalInput.swift`, `TerminalInputParser.swift`, `TerminalInputParser+Replies.swift`
- Create: `Tests/CasementCoreTests/Terminal/TerminalInputParserTests.swift`, `InputFixtureTests.swift`; `Tests/CasementCoreTests/Support/InputNotation.swift`, `InputFixtures.swift`, `SplitMix64.swift`; `Tests/CasementCoreTests/Fixtures/Input/ghostty-1.4.0-macos-kitty.tsv`, `ghostty-1.4.0-macos-legacy.tsv`, `ghostty-1.4.0-macos-mouse.tsv`, `kitty-keyboard-spec.tsv`, `xterm-spec.tsv`
- Create: `docs/spikes/input-bytes.md`
- Modify: `Package.swift` — CasementCoreTests gains `resources: [.copy("Fixtures")]`

**Interfaces:**
- Consumes: nothing new.
- Produces (`public`, `Equatable, Sendable`, documented):
  - `enum TerminalInput { case key(KeyPress), mouse(MouseReport), focus(FocusChange), paste(PasteEvent), graphicsReply(imageID: UInt32, message: String), deviceAttributes, cellSize(width: Int, height: Int), keyboardFlags(Int), modeReport(mode: Int, setting: ModeSetting) }`
  - `struct KeyPress { let key: TerminalKey; let modifiers: KeyModifiers; let action: KeyAction; let text: String; init(key:modifiers:action:text:) }`
  - `enum TerminalKey { case character(Unicode.Scalar), named(NamedKey), function(Int) /* F1–F35 */, modifier(KeyModifiers) /* a modifier key alone; one bit */, unmapped(UInt32) /* a Kitty code Casement doesn't use */ }`
  - `enum NamedKey { case escape, enter, tab, backspace, insert, delete, left, right, up, down, pageUp, pageDown, home, end }`
  - `struct KeyModifiers: OptionSet { let rawValue: UInt8; static let shift (1), alt (2), control (4), superKey (8), hyper (16), meta (32), capsLock (64), numLock (128) }` — Kitty's bits.
  - `enum KeyAction { case press, repeated, release, tap /* from an encoding that never reports a release */ }`
  - `struct MouseReport { let action: MouseReportAction; let x: Int; let y: Int /* as reported, ≥ 0 */; let modifiers: KeyModifiers /* shift, alt, control */ }`; `enum MouseReportAction { case press(PointerButton), release(PointerButton), motion(PointerButton?), wheel(WheelDirection) }`; `enum PointerButton { case left, middle, right }`; `enum WheelDirection { case up, down, left, right }`
  - `enum FocusChange { case gained, lost }`; `enum PasteEvent { case started, text(String), ended }`; `enum ModeSetting: Int { case notRecognized = 0, set, reset, permanentlySet, permanentlyReset }`
  - `struct TerminalInputParser { static let maxSequenceBytes = 256; static let sequenceTimeout: Duration = .milliseconds(50); static let pasteTimeout: Duration = .seconds(1); init(); mutating func feed(_ bytes: Data) -> [TerminalInput]; mutating func flush() -> [TerminalInput]; var flushDelay: Duration? { get } }` — `flushDelay`: `nil` when nothing waits, `pasteTimeout` inside a paste, `sequenceTimeout` otherwise; `flush()` ends what waits ("the person stopped typing"). Internal `var pendingByteCount: Int`.
- Test target (`internal`): `enum InputNotation { static func describe(_ inputs: [TerminalInput]) -> String }`; `struct InputFixture: CustomTestStringConvertible { let file: String; let label: String; let bytes: Data; let expected: String }`; `enum InputFixtures { static let files: [String]; static func parse(_ text: String, file: String) throws -> [InputFixture]; static func load(_ file: String) throws -> [InputFixture] /* from Bundle.module */; static func all() -> [InputFixture] /* rows of every file that loads */ }`; `struct SplitMix64: RandomNumberGenerator { init(seed: UInt64) }`.

**Notation** (what `describe` prints; items joined by `" | "`, `"-"` for none):
- Key: `<action> <key>[+<modifier>…][ <text>]`. Action: `press`, `repeat`, `release`, `tap`. Key: the character itself (`space` for U+0020); a `NamedKey` case name; `F<n>`; `mod:<modifier>`; `unmapped:<code>`. Modifiers in bit order: `shift alt ctrl super hyper meta capsLock numLock`. Text only when not empty, as `String(reflecting:)`.
- Mouse: `mouse press|release|drag <button>[+<modifier>…] <x>,<y>` (drag = motion with that button), `mouse move[+<modifier>…] <x>,<y>`, `mouse wheel <direction>[+<modifier>…] <x>,<y>`.
- `focus in`, `focus out`; `paste start`, `paste <String(reflecting:)>`, `paste end` (adjacent paste texts merged first); `graphics <id> <String(reflecting: message)>`; `da1`; `cell <width>x<height>`; `kbd-flags <n>`; `mode <n> <ModeSetting case name>`.

**Fixture format** (`*.tsv`, UTF-8): `#` lines and blank lines are skipped; every file starts with `# source:` naming the terminal, version, client OS and date, or the spec. Each row is three fields separated by one TAB: `label`, `bytes`, `expected` (notation). `bytes`: `\e` is ESC, `\\` is a backslash, `\xNN` is any byte (two lowercase hex digits); other printable ASCII stands for itself. Fields are never trimmed. A malformed row throws from `load`, naming file and line. The fixture test feeds `bytes` in one `feed`, then calls `flush()`, and compares `describe(output)` with `expected`.

Rows added in this task (the replies; Tasks 2 and 3 add the rest of each file):

```
# ghostty-1.4.0-macos-kitty.tsv — source: Ghostty 1.4.0, macOS client over SSH, Kitty flags 31, 2026-12-01
keyboard flags reply	\e[?31u	kbd-flags 31
XTVERSION reply is ignored	\eP>|ghostty\x201.4.0\e\\	-
```
```
# xterm-spec.tsv — source: xterm control sequences and the Kitty graphics protocol
graphics reply	\e_Gi=31;OK\e\\	graphics 31 "OK"
graphics reply, extra keys	\e_Gp=1,i=31;OK\e\\	graphics 31 "OK"
graphics error	\e_Gi=31;ENOENT:no such image\e\\	graphics 31 "ENOENT:no such image"
graphics reply, image id 0	\e_Gi=0;OK\e\\	-
DA1	\e[?62;22c	da1
DA2 is not DA1	\e[>1;10;0c	-
cell size	\e[6;20;10t	cell 10x20
cell size too big	\e[6;2000;10t	-
pixel mouse mode set	\e[?1016;1$y	mode 1016 set
pixel mouse mode unknown	\e[?1016;0$y	mode 1016 notRecognized
unknown CSI is dropped	\e[5n	-
unfinished CSI, then the timeout	\e[1;5	-
```
The other three files start with their `# source:` line only (`kitty-keyboard-spec.tsv`: the Kitty keyboard protocol; the two Ghostty files as above).

- [ ] **Step 1: Write the failing tests**
  - `InputFixtureTests`: `fixturesLoad` — every name in `InputFixtures.files` loads, and the five files hold at least one row in total; `badRowsThrow` (arguments: a row of two fields, bytes `\xZZ`, bytes `\q`) → `parse` throws, naming the line; `@Test(arguments: InputFixtures.all()) func decodes(_ fixture:)` — `describe(feed + flush) == fixture.expected`.
  - `TerminalInputParserTests` (helper `parse(_ text: String) -> String` = describe of feed + flush), ported from slice 1's reply tests: `limit` (`maxSequenceBytes == 256`); `replyKeepsPrintableASCII` (`"\u{1B}_Gi=31;O\u{7}K\u{1B}\\"` → `graphics 31 "OK"`); `badImageIDDiscarded` (arguments `i=abc`, `i=99999999999`, no `i`) → `-`; `cellSizeBounds` (1 and 1024 kept, 0 and 1025 → `-`); `oversizeAPCDiscarded` (`"\u{1B}_G" + 300 × "q" + "\u{1B}\\"` → `-`, `pendingByteCount <= 256` after every one-byte feed); `oversizeCSIDiscarded`; `apcAtLimitParsed`; `apcOverLimitDiscarded`.
  - `splitAnywhere` (`@Test(arguments:)` over every split index of `"\u{1B}_Gi=31;OK\u{1B}\\\u{1B}[6;20;10t\u{1B}[?31u\u{1B}[?1016;1$y\u{1B}[?62c"`) — the two feeds give the same events as one feed.
  - `flushDelayTracksPending` — `nil` at start; `"\u{1B}["` → `.milliseconds(50)`; `flush()` → `nil`.
  - `parameterFloodBounded` — `"\u{1B}["` + 1 000 × `"1;"` + `"u"` in 7-byte feeds → no events, `pendingByteCount <= 256` after each; then `"\u{1B}[?31u"` → `kbd-flags 31`.
  - `randomBytesStayBounded` — `SplitMix64(seed: 0xCA5E)`, 64 KiB in chunks of 1–97 bytes: `pendingByteCount <= 256` after every feed; after `flush()`, `flushDelay == nil` (seed in the failure comment).
  - `mutatedFixturesNeverTrap` (`@Test(arguments: InputFixtures.all())`) — for each byte index of the row: the bytes cut before that index, and the bytes with that byte set to `0x1B`, each fed and flushed by a fresh parser → returns, and `flushDelay == nil` afterwards.

- [ ] **Step 2: Run to verify failure** — focused run `--filter "TerminalInputParserTests|InputFixtureTests"` → "cannot find 'TerminalInputParser' in scope".
- [ ] **Step 3: Implement** — framing states: ground, escape, CSI (bytes `0x20…0x3F`, final `0x40…0x7E`), SS3 (`ESC O` + one byte), strings (APC, OSC until BEL or ST, DCS until ST), string-escape, discard-until-terminator past `maxSequenceBytes`. `0x03`, `0x18`, `0x1A` end any open sequence (Task 2 turns `0x03` into Ctrl-C). Replies decoded as slice 1 did, plus `CSI ? <n> u` → `.keyboardFlags(n)` and `CSI ? <mode> ; <0…4> $ y` → `.modeReport`. Numbers: ASCII digits only, at most 9 of them. In this task bytes outside sequences produce nothing; ESC followed by a non-introducer drops both. `SplitMix64` replaces slice 1's private generator (kept until Task 10 deletes that file).
- [ ] **Step 4: Run to verify pass.**
- [ ] **Step 5: Write `docs/spikes/input-bytes.md`** (E02-04): Question; Setup (Ghostty 1.4.0, macOS client, SSH, `TERM=xterm-ghostty`, Kitty flags 31, date; the capture file stays outside the repo); Findings — modifier keys are their own events (57441 left shift, 57442 left ctrl, 57443 left alt, 57444 left super; releases `:3`), super is bit 8 (Cmd-key is `;9u`); Cmd keys that arrive: C, S, B, L, R, I, Y, P, Shift-Z, Left; kept by Ghostty (a stray release or nothing): A, Z, F, Return, V (arrives as a bracketed paste of the client's clipboard), click; Option arrives as alt with no text; Cmd-Left → `0x01`, Opt-Left → `ESC b` (Ghostty keybinds); SGR-pixel reports in device pixels, wheel 64–67, focus `CSI I`/`CSI O` interleaved; legacy mode: `CSI 91;5u` once for Ctrl-[. Decisions — Super → Cmd; prefix + key for the kept Cmd keys; keybind output mapped back in Kitty mode; Cmd-click from held super; flags 31. Open — a Linux client.
- [ ] **Step 6: Commit** — `feat: add terminal input parser and replies`

### Task 2: Keys

**Files:**
- Create: `Sources/CasementCore/Terminal/TerminalInputParser+Keys.swift`, `Sources/CasementCore/Text/ControlCharacters.swift`; Test: `Tests/CasementCoreTests/Terminal/TerminalInputKeyTests.swift`, `Tests/CasementCoreTests/Text/ControlCharactersTests.swift`
- Modify: the fixture files (rows below)

**Interfaces:**
- Consumes: Task 1.
- Produces: `feed` and `flush` now emit `.key`; `public enum ControlCharacters { static func contains(_ scalar: Unicode.Scalar) -> Bool /* C0, DEL, C1 */; static func removed(from text: String) -> String }`, the one control-character rule, also used by Tasks 4 and 11.

**Decoding rules:**
- Ground: printable ASCII and valid UTF-8 → `tap <character>` with that text (no modifiers; `A` stays `A`). `0x0D` enter, `0x09` tab, `0x7F` backspace; `0x00` → space + ctrl; other `0x01…0x1A` → letter + ctrl (`0x08` is ctrl+h, `0x0A` ctrl+j); `0x1C` `\`, `0x1D` `]`, `0x1E` `6`, `0x1F` `/`, each + ctrl. Invalid UTF-8 is dropped; a partial sequence waits for the timeout and is then dropped.
- ESC + byte that opens no sequence → that byte's key + alt, tap. ESC ESC → escape tap, and the second ESC starts again. At `flush()`: lone ESC → `tap escape`; ESC + `[`, `O`, `P`, `_` or `]` with nothing after → `tap <that byte>+alt`; anything longer → dropped.
- `CSI [1;<mods>[:<event>]] A|B|C|D|H|F|P|Q|S` → up, down, right, left, home, end, F1, F2, F4. `CSI <n>[;<mods>[:<event>]] ~`: 2 insert, 3 delete, 1 and 7 home, 4 and 8 end, 5 pageUp, 6 pageDown, 11–15 F1–F5, 17–21 F6–F10, 23–26 F11–F14, 28 F15, 29 F16, 31–34 F17–F20; others dropped. `CSI Z` → tab + shift, tap. `SS3 A|B|C|D|H|F|P|Q|R|S` → the same keys (`R` is F3), tap. Without an event field these are `press`.
- `CSI <code>[:<alts>] [; [<mods>][:<event>] [; <text>]] u`: at most 3 fields; the code field at most 3 sub-fields, the modifier field at most 2, the text field any number (bounded by the 256-byte sequence cap; Task 2 Ruling). Code: 9 tab, 13 enter, 27 escape, 127 backspace, 57376–57398 F13–F35, keypad 57399–57408 digits `0`–`9`, 57409 `.`, 57410 `/`, 57411 `*`, 57412 `-`, 57413 `+`, 57414 enter, 57415 `=`, 57416 `,`, 57417–57426 left, right, up, down, pageUp, pageDown, home, end, insert, delete; 57441/57447 shift, 57442/57448 ctrl, 57443/57449 alt, 57444/57450 super, 57445/57451 hyper, 57446/57452 meta (`.modifier`); other codes in Kitty's functional range 57344…63743 or the supplementary private-use planes (U+F0000–U+FFFFD, U+100000–U+10FFFD) → `.unmapped` (Task 3 ruling); any other Unicode scalar that `ControlCharacters.contains` rejects → `.character`; anything else (surrogates, past U+10FFFF, controls) drops the sequence. Mods 1…256 (empty = 1) → bits = mods − 1, else dropped. Event 1, 2, 3 → press, repeated, release; other → dropped. Text: colon-separated scalars; if any is not a scalar or is a control character (`ControlCharacters.contains`), the text is empty.
- `0x03` ending an open sequence → `tap c+ctrl`.

**Rows to add** (TAB-separated as in Task 1; the Ghostty rows are verbatim excerpts of the capture):

```
# ghostty-1.4.0-macos-kitty.tsv
left shift down	\e[57441;2u	press mod:shift+shift
left shift up	\e[57441;1:3u	release mod:shift
shift+a, alternate key A	\e[97:65;2;65u	press a+shift "A"
a up	\e[97;1:3u	release a
a with its text	\e[97;;97u	press a "a"
ctrl+a down, up	\e[97;5u\e[97;5:3u	press a+ctrl | release a+ctrl
left ctrl down	\e[57442;5u	press mod:ctrl+ctrl
option+a	\e[97;3u	press a+alt
ctrl+option+a	\e[97;7u	press a+alt+ctrl
option+e has no text: macOS composes	\e[101;3u	press e+alt
enter down, up	\e[13u\e[13;1:3u	press enter | release enter
tab down, up	\e[9u\e[9;1:3u	press tab | release tab
shift+tab	\e[9;2u	press tab+shift
backspace down, up	\e[127u\e[127;1:3u	press backspace | release backspace
forward delete down, up	\e[3~\e[3;1:3~	press delete | release delete
up down, up	\e[1;1:1A\e[1;1:3A	press up | release up
left down, up	\e[1;1:1D\e[1;1:3D	press left | release left
shift+left	\e[1;2:1D	press left+shift
shift+right	\e[1;2:1C	press right+shift
option+left through Ghostty's keybind	\e[57443;3u\eb\e[57443;1:3u	press mod:alt+alt | tap b+alt | release mod:alt
cmd+left through Ghostty's keybind, then left up	\e[57444;9u\x01\e[57444;1:3u\e[1;1:3D	press mod:super+super | tap a+ctrl | release mod:super | release left
page down down, up	\e[6~\e[6;1:3~	press pageDown | release pageDown
F1 down, up	\e[1;1:1P\e[1;1:3P	press F1 | release F1
F5	\e[15~	press F5
F12	\e[24~	press F12
ctrl+c	\e[99;5u	press c+ctrl
ctrl+j	\e[106;5u	press j+ctrl
prefix ctrl+], then tab, q and space	\e[93;5u\e[93;5:3u\e[57442;1:3u\e[9u\e[9;1:3u\e[113;;113u\e[32;;32u\e[113;1:3u\e[32;1:3u	press ]+ctrl | release ]+ctrl | release mod:ctrl | press tab | release tab | press q "q" | press space " " | release q | release space
ctrl+space	\e[32;5u	press space+ctrl
cmd down, up	\e[57444;9u\e[57444;1:3u	press mod:super+super | release mod:super
cmd+c, cmd let go first	\e[57444;9u\e[99;9u\e[57444;1:3u\e[99;1:3u	press mod:super+super | press c+super | release mod:super | release c
cmd+a is kept by Ghostty: only a up arrives	\e[57444;9u\e[57444;1:3u\e[97;1:3u	press mod:super+super | release mod:super | release a
cmd+shift+z	\e[57441;2u\e[57444;10u\e[122;10u\e[122;10:3u\e[57441;9:3u\e[57444;1:3u	press mod:shift+shift | press mod:super+shift+super | press z+shift+super | release z+shift+super | release mod:shift+super | release mod:super
cmd+s	\e[115;9u	press s+super
cmd+l down, up	\e[108;9u\e[108;9:3u	press l+super | release l+super
```
```
# ghostty-1.4.0-macos-legacy.tsv — source: Ghostty 1.4.0, macOS client over SSH, Kitty keyboard popped, 2026-12-01
a	a	tap a "a"
shift+a	A	tap A "A"
ctrl+a	\x01	tap a+ctrl
option+a	\ea	tap a+alt
ctrl+option+a	\e\x01	tap a+alt+ctrl
option+e, then e	\eee	tap e+alt | tap e "e"
escape alone, then the timeout	\e	tap escape
enter	\x0d	tap enter
tab	\x09	tap tab
shift+tab	\e[Z	tap tab+shift
backspace	\x7f	tap backspace
ctrl+h	\x08	tap h+ctrl
up	\e[A	press up
left	\e[D	press left
home	\e[H	press home
page down	\e[6~	press pageDown
F1	\eOP	tap F1
F5	\e[15~	press F5
F12	\e[24~	press F12
ctrl+c	\x03	tap c+ctrl
ctrl+]	\x1d	tap ]+ctrl
ctrl+[ as CSI u even in legacy mode, then q	\e[91;5uq	press [+ctrl | tap q "q"
space	\x20	tap space " "
```
```
# kitty-keyboard-spec.tsv — source: Kitty keyboard protocol
a repeats	\e[97;1:2u	repeat a
a with no other fields	\e[97u	press a
text of two code points	\e[97;;97:98u	press a "ab"
F3	\e[13~	press F3
home, tilde form	\e[7~	press home
end, letter form, released	\e[1;1:3F	release end
insert	\e[2~	press insert
F13	\e[57376u	press F13
F35	\e[57398u	press F35
keypad 5 is the digit	\e[57404u	press 5
keypad enter is enter	\e[57414u	press enter
keypad left is left	\e[57417u	press left
right super key	\e[57450;9u	press mod:super+super
caps lock key is unmapped	\e[57358u	press unmapped:57358
hyper and meta	\e[97;49u	press a+hyper+meta
caps lock and num lock bits	\e[97;193u	press a+capsLock+numLock
a control code in the text is dropped	\e[97;;7u	press a
text past Unicode is dropped	\e[97;;1114112u	press a
modifiers 0 is invalid	\e[97;0u	-
modifiers past 256 is invalid	\e[97;257u	-
event type 4 is invalid	\e[97;1:4u	-
key code past Unicode	\e[1114112u	-
surrogate key code	\e[55296u	-
four fields	\e[97;1;97;1u	-
```
```
# xterm-spec.tsv
ctrl+up	\e[1;5A	press up+ctrl
option+left	\e[1;3D	press left+alt
shift+delete	\e[3;2~	press delete+shift
shift+F1	\e[1;2P	press F1+shift
F2, F3, F4 by SS3	\eOQ\eOR\eOS	tap F2 | tap F3 | tap F4
up by SS3	\eOA	tap up
end, tilde form	\e[4~	press end
F6 to F11	\e[17~\e[18~\e[19~\e[20~\e[21~\e[23~	press F6 | press F7 | press F8 | press F9 | press F10 | press F11
F13, tilde form	\e[25~	press F13
unknown tilde key	\e[99~	-
ctrl+space as NUL	\x00	tap space+ctrl
ctrl+backslash, ctrl+6, ctrl+/	\x1c\x1e\x1f	tap \+ctrl | tap 6+ctrl | tap /+ctrl
ctrl+j	\x0a	tap j+ctrl
escape twice	\e\e	tap escape | tap escape
option+[ alone, then the timeout	\e[	tap [+alt
option+O alone, then the timeout	\eO	tap O+alt
option+P alone, then the timeout	\eP	tap P+alt
UTF-8 letter	\xc3\xa9	tap é "é"
UTF-8 emoji	\xf0\x9f\x98\x80	tap 😀 "😀"
cut-off UTF-8, then the timeout	\xc3	-
stray continuation byte, then a	\x80a	tap a "a"
ctrl+c ends an open sequence	\e[12\x03	tap c+ctrl
CAN ends an open sequence quietly	\e_Gi=31\x18q	tap q "q"
OSC reply is ignored	\e]11;rgb:0/0/0\x07x	tap x "x"
```

- [ ] **Step 1: Write the failing tests** — the rows above (they fail through `decodes`), and in `TerminalInputKeyTests`: `utf8SplitAcrossReads` (`[0xC3]` → `-`, `pendingByteCount == 1`, `flushDelay == .milliseconds(50)`; then `[0xA9]` → `tap é "é"`); `escapeThenSequenceAcrossReads` (`"\u{1B}"` → `-`; `"[A"` → `press up`); `escapeWaitsForTimeout` (`"\u{1B}"` → `-`; `flush()` → `tap escape`); `ctrlCAbortsSequence` (arguments `"\u{1B}_\u{3}"`, `"\u{1B}P" + 300 × "x" + "\u{3}"`, `"\u{1B}]0;t\u{3}"`) → `tap c+ctrl`; `subAbortsQuietly` (`"\u{1B}[1\u{1A}q"` → `tap q "q"`); `escapeRestartsSequence` (`"\u{1B}[1\u{1B}[A"` → `press up`); `invalidByteEndsCSI` (`"\u{1B}[1\u{7F}"` → `tap backspace`). `ControlCharactersTests`: `contains` (arguments U+0000, U+001F, U+007F, U+0080, U+009F → true; U+0020, U+00A0, `é` → false); `removedFromText` (`"a\u{7}b\u{9B}c"` → `"abc"`).
- [ ] **Step 2: Run to verify failure** — focused run `--filter "TerminalInputKeyTests|InputFixtureTests"`.
- [ ] **Step 3: Implement** the rules in `+Keys.swift`.
- [ ] **Step 4: Run to verify pass** (including Task 1's random and mutation tests over the new rows).
- [ ] **Step 5: Commit** — `feat: decode Kitty and legacy keys`

### Task 3: Mouse, focus and paste

**Files:**
- Create: `Sources/CasementCore/Terminal/TerminalInputParser+Mouse.swift`, `TerminalInputParser+Paste.swift`; Test: `Tests/CasementCoreTests/Terminal/TerminalInputPointerTests.swift`
- Modify: the fixture files (rows below)

**Interfaces:**
- Produces: no new API; `feed` and `flush` now emit `.mouse`, `.focus`, `.paste`.

**Decoding rules:**
- `CSI < b ; x ; y M|m`. `x`, `y`: an optional `-` (clamped to 0) then 1–6 digits; more digits drop the report. `b`: bit 128 (buttons 8+) → dropped; bit 64 → wheel, low bits 0–3 up, down, left, right, only with `M`; bit 32 → motion, low bits 0–2 left, middle, right, 3 none; else `M` press / `m` release of low bits 0–2 (3 → dropped). Bits 4, 8, 16 → shift, alt, control.
- `CSI I` → focus gained, `CSI O` → lost (no parameters).
- `CSI 200 ~` → `paste start`; from then every byte, `0x03`, `0x18` and `0x1A` included, is paste text until `ESC [ 2 0 1 ~` → `paste end`. Text is emitted at the end of each `feed` (and before `end`), holding back only a partial end marker or partial UTF-8 character; invalid UTF-8 is dropped. `flush()` in a paste emits what it holds, then `end`. A `CSI 201 ~` outside a paste is dropped.

**Rows to add:**

```
# ghostty-1.4.0-macos-kitty.tsv
focus in	\e[I	focus in
focus out	\e[O	focus out
paste (captured text replaced)	\e[200~hello\e[201~	paste start | paste "hello" | paste end
```
```
# ghostty-1.4.0-macos-mouse.tsv — source: Ghostty 1.4.0, macOS client over SSH, SGR-pixel mouse, 2026-12-01
left click	\e[<0;326;1508M\e[<0;326;1508m	mouse press left 326,1508 | mouse release left 326,1508
right click	\e[<2;1420;882M\e[<2;1420;882m	mouse press right 1420,882 | mouse release right 1420,882
right drag	\e[<34;1420;880M	mouse drag right 1420,880
ctrl+click	\e[<16;1420;882M\e[<16;1420;882m	mouse press left+ctrl 1420,882 | mouse release left+ctrl 1420,882
option+click	\e[<8;1324;1162M\e[<8;1324;1162m	mouse press left+alt 1324,1162 | mouse release left+alt 1324,1162
cmd held, then a click: SGR has no super bit	\e[57444;9u\e[<0;1420;882M\e[<0;1420;882m	press mod:super+super | mouse press left 1420,882 | mouse release left 1420,882
drag starts	\e[<0;1426;874M\e[<32;1402;874M\e[<32;1362;874M	mouse press left 1426,874 | mouse drag left 1402,874 | mouse drag left 1362,874
drag ends	\e[<32;968;860M\e[<0;968;860m	mouse drag left 968,860 | mouse release left 968,860
wheel up	\e[<64;1492;844M	mouse wheel up 1492,844
wheel down	\e[<65;180;1176M	mouse wheel down 180,1176
wheel left	\e[<66;1492;844M	mouse wheel left 1492,844
wheel right	\e[<67;1104;1098M	mouse wheel right 1104,1098
click, focus out, focus in	\e[<0;684;530M\e[<0;684;530m\e[O\e[I	mouse press left 684,530 | mouse release left 684,530 | focus out | focus in
```
```
# xterm-spec.tsv
middle button	\e[<1;10;20M\e[<1;10;20m	mouse press middle 10,20 | mouse release middle 10,20
motion, no button	\e[<35;10;20M	mouse move 10,20
shift, option and ctrl click	\e[<28;5;6M	mouse press left+shift+alt+ctrl 5,6
negative position clamps to 0	\e[<0;-5;-1m	mouse release left 0,0
extra button is dropped	\e[<128;1;1M	-
wheel has no release	\e[<64;1;1m	-
button 3 press is dropped	\e[<3;1;1M	-
seven-digit position is dropped	\e[<0;1234567;1M	-
focus in, focus out	\e[I\e[O	focus in | focus out
paste with control bytes	\e[200~a\x09b\x0d\e[201~	paste start | paste "a\tb\r" | paste end
paste holding an escape sequence and the prefix	\e[200~\e[Ax\x1dq\e[201~	paste start | paste "\u{1B}[Ax\u{1D}q" | paste end
paste holding ctrl+c: the paste wins over abort bytes	\e[200~a\x03b\e[201~	paste start | paste "a\u{03}b" | paste end
paste never ended, then the timeout	\e[200~ab	paste start | paste "ab" | paste end
end marker outside a paste	\e[201~	-
```

- [ ] **Step 1: Write the failing tests** — the rows, and in `TerminalInputPointerTests`: `pasteStreamsAcrossReads` (`"\u{1B}[200~ab"` → `paste start | paste "ab"`; `"c\u{1B}[20"` → `paste "c"`; `"1~"` → `paste end`); `pasteEndSplitAnywhere` (`@Test(arguments:)` over every split index of `"\u{1B}[200~xy\u{1B}[201~"` → `paste start | paste "xy" | paste end`); `pasteHoldsPartialUTF8` (`"\u{1B}[200~"` + `[0xC3]` → `paste start`; `[0xA9]` + `"\u{1B}[201~"` → `paste "é" | paste end`); `pasteWaitsOneSecond` (open paste: `flushDelay == .seconds(1)`); `bigPasteStaysBounded` (64 KiB of `x` between the markers in 4 KiB feeds: `pendingByteCount <= 256` after each, total text 65 536 characters).
- [ ] **Step 2: Run to verify failure.**
- [ ] **Step 3: Implement** `+Mouse.swift` and `+Paste.swift`.
- [ ] **Step 4: Run to verify pass**, then `scripts/test.sh`.
- [ ] **Step 5: Commit and open PR 1** — `feat: decode mouse, focus and paste` (body: CAS-16, CAS-8; the old parser stays until PR 3).

---

## PR 2 — `feat/slice2-app-input` (CAS-29, CAS-25)

Shared fixtures (AppCore tests): `config = CaptureConfig(displayID: 2, sourceRect: rect(100, 100, 800, 400), outputSize: PixelSize(width: 1600, height: 800))`; `geometry = ShareGeometry(displayOrigin: Point(x: -1920, y: -180), config: config)`; frame pixel `(400, 200)` maps to `p = (-1620, 20)`.

### Task 4: Posted input and its planning

**Files:**
- Create: `Sources/CasementCore/Wire/MacKeyCode.swift`, `Sources/CasementCore/Geometry/EdgeClamp.swift`; Test: `Tests/CasementCoreTests/Wire/MacKeyCodeTests.swift`
- Create: `Sources/CasementAppCore/PostedInput.swift`, `ShareGeometry.swift`, `ClickCounter.swift`, `InputState.swift`; Test: matching `Tests/CasementAppCoreTests/*Tests.swift`
- Modify: `Sources/CasementCore/Wire/InputEvent.swift` — doc comments of `scrollX` ("positive scrolls left, as CGEvent's second wheel") and `scrollY` ("positive scrolls up, as CGEvent's first wheel"); no code change

**Interfaces:**
- Consumes: `InputEvent`, `KeyEvent`, `MouseEvent`, `Modifiers`, `MouseButton`, `KeyPhase`, `MouseAction`, `CaptureConfig`, `PixelSize`, `Point`, `Rect`; `NamedKey` (Task 1); `ControlCharacters` (Task 2).
- Produces in CasementCore (`public`, `Equatable, Sendable`; one copy, also used by Tasks 11 and 12):
  - `enum EdgeClamp { case inside, toEdge }` — `inside`: a point outside is dropped; `toEdge`: it is moved to the nearest edge inside.
  - `enum ShiftLevel { case base, shifted }`; `struct MacKey { let code: UInt16; let level: ShiftLevel }`; `enum MacKeyCode { static let ansiQ: UInt16 = 0x0C; static func key(for character: Unicode.Scalar) -> MacKey?; static func code(for key: NamedKey) -> UInt16; static func code(forFunction number: Int) -> UInt16? }` — the numbers of the `kVK_*` constants in HIToolbox's `Events.h` (macOS SDK), US ANSI layout:
    - letters (either case; uppercase `.shifted`): a 0x00 s 0x01 d 0x02 f 0x03 h 0x04 g 0x05 z 0x06 x 0x07 c 0x08 v 0x09 b 0x0B q 0x0C w 0x0D e 0x0E r 0x0F y 0x10 t 0x11 o 0x1F u 0x20 i 0x22 p 0x23 l 0x25 j 0x26 k 0x28 n 0x2D m 0x2E
    - digits: 1 0x12 2 0x13 3 0x14 4 0x15 5 0x17 6 0x16 7 0x1A 8 0x1C 9 0x19 0 0x1D; `=` 0x18 `-` 0x1B `]` 0x1E `[` 0x21 `'` 0x27 `;` 0x29 `\` 0x2A `,` 0x2B `/` 0x2C `.` 0x2F `` ` `` 0x32, space 0x31
    - shifted: `~!@#$%^&*()_+{}|:"<>?` on the keys of `` `1234567890-=[]\;',./ ``
    - named: enter 0x24 tab 0x30 backspace 0x33 escape 0x35 delete 0x75 insert 0x72 (Help) home 0x73 end 0x77 pageUp 0x74 pageDown 0x79 left 0x7B right 0x7C down 0x7D up 0x7E
    - F1 0x7A F2 0x78 F3 0x63 F4 0x76 F5 0x60 F6 0x61 F7 0x62 F8 0x64 F9 0x65 F10 0x6D F11 0x67 F12 0x6F F13 0x69 F14 0x6B F15 0x71 F16 0x6A F17 0x40 F18 0x4F F19 0x50 F20 0x5A; F21+ → `nil`
- Produces in CasementAppCore:
  - `public` (`Equatable, Sendable`, for CasementMac): `enum PostedInput { case key(PostedKey), mouse(PostedMouse), scroll(PostedScroll) }`; `struct PostedKey { let keyCode: UInt16; let text: String; let flags: Modifiers; let stroke: KeyStroke; init(…) }`; `enum KeyStroke { case down, autorepeat, up }`; `struct PostedMouse { let action: PostedMouseAction; let button: MouseButton; let point: Point; let flags: Modifiers; let clickCount: Int; init(…) }`; `enum PostedMouseAction { case move, down, up, drag }`; `struct PostedScroll { let point: Point; let deltaX: Int32; let deltaY: Int32; let flags: Modifiers; init(…) }`. A move has button `.noButton` and click count 0.
  - `internal`: `struct ShareGeometry: Equatable, Sendable { let displayOrigin: Point; private(set) var sourceRect: Rect; private(set) var frameSize: PixelSize; init(displayOrigin: Point, config: CaptureConfig); mutating func reconfigure(_ config: CaptureConfig); mutating func noteFrame(width: Int, height: Int); func screenPoint(_ pixel: Point, clamp: EdgeClamp) -> Point? }` — `x = displayOrigin.x + sourceRect.origin.x + pixel.x × sourceRect.size.width / frameSize.width`, likewise `y`; `.inside` needs `0 ≤ pixel < frameSize`; `.toEdge` clamps to `[0, side − 1]`; non-finite pixel, zero frame or non-finite result → `nil`.
  - `internal struct ClickCounter { static let interval: Duration = .milliseconds(500); static let slop = 4.0 /* points */; static let maxCount = 3; mutating func count(_ button: MouseButton, at point: Point, now: ContinuousClock.Instant) -> Int }`
  - `internal struct BlockedShortcut: Equatable { let keyCode: UInt16; let modifiers: Modifiers }`; `internal struct InputState { static let maxTextUnits = 20; static let textKeyCode: UInt16 = 0; static let blocked: [BlockedShortcut] /* (MacKeyCode.ansiQ, [.control, .command]), (MacKeyCode.ansiQ, [.shift, .command]), (MacKeyCode.code(for: .escape), [.option, .command]): US key positions, see Decisions */; init(); func needsFocus(_ event: InputEvent) -> Bool; mutating func plan(_ event: InputEvent, geometry: ShareGeometry, now: ContinuousClock.Instant) -> [PostedInput]; mutating func releaseAll() -> [PostedInput] }` — a shortcut is blocked when the key code matches and the event's modifiers contain its set.

- [ ] **Step 1: Write the failing tests** (`now` from one `ContinuousClock.now` base, advanced per test)
  - `MacKeyCodeTests` (parameterised tables): `letters` (a 0x00, c 0x08, q 0x0C = `ansiQ`, z 0x06); `uppercaseIsShifted` (`A` → `(0x00, .shifted)`); `punctuation` (`]` 0x1E, `[` 0x21, `;` 0x29, `/` 0x2C, `` ` `` 0x32, `!` `(0x12, .shifted)`, `|` `(0x2A, .shifted)`, space 0x31); `named` (all fourteen); `functionKeys` (F1 0x7A, F12 0x6F, F13 0x69, F20 0x5A, F21 `nil`); `nonUSIsNil` (`é`).
  - `ShareGeometryTests`: `mapsFramePixels` (`(400, 200)` → `p`); `mapsPerAxis` (`noteFrame(width: 800, height: 800)`, `(400, 200)` → `(-1420, 20)`); `noteFrameRescales` (`noteFrame(16, 8)`, `(8, 4)` → `(-1420, 120)`); `outsideDropped` (arguments `(1600, 0)`, `(-0.5, 0)`, `(0, 800)`, `(.nan, 0)`, `(.infinity, 0)`) → `nil` with `.inside`; `clampsToEdge` (`(2000, -5)`, `.toEdge` → `(-1020.5, -80)`); `reconfigureResetsFrame` (after `noteFrame(16, 8)`, `reconfigure(config)` → `frameSize == 1600×800`); `emptyFrameMapsNothing` (`noteFrame(0, 8)` → `nil`).
  - `ClickCounterTests`: first → 1; +400 ms same point → 2; +400 ms → 3; +400 ms → 3; +600 ms → 1; 5 points away → 1; `.right` after `.left` → 1.
  - `InputStateTests`: `keyDownThenUp` (`KeyEvent(windowID: 42, keyCode: 0, text: "a", modifiers: [], phase: .down)` → `[.key(PostedKey(keyCode: 0, text: "a", flags: [], stroke: .down))]`; up → `[.key(PostedKey(keyCode: 0, text: "", flags: [], stroke: .up))]`); `heldKeyRepeats` (second down → `.autorepeat`); `upWithoutDownDropped`; `textOnlyKeyTapped` (`keyCode: nil, text: "é", [.command, .shift]` → `[down(0, "é", [.shift]), up(0, "", [.shift])]`; its up → `[]`); `emptyKeyDropped` (`nil`, `""`); `longTextCut` (30 × `"a"` → 20 × `"a"`; 11 × `"😀"` → 10 × `"😀"`); `controlTextStripped` (`"a\u{1B}b"` → `"ab"`); `blockedShortcuts` (arguments `(0x0C, [.control, .command])`, `(0x0C, [.shift, .command])`, `(0x0C, [.option, .shift, .command])`, `(0x35, [.option, .command])`) → down and up `[]`; `commandQAllowed` (`(0x0C, [.command])` → posted).
  - Mouse (`MouseEvent(windowID: 42, x:, y:, button:, action:, scrollX: 0, scrollY: 0, modifiers: [])`): `downMovesThenPresses` (`(400, 200)` down left → `[move at p, PostedMouse(action: .down, button: .left, point: p, flags: [], clickCount: 1)]`); `noMoveWhenAlreadyThere` (after its up, a second down at `(400, 200)` within 500 ms → `[down … clickCount: 2]`, no move); `upCarriesClickCount` (that down's up → `[up … clickCount: 2]`); `downOfHeldButtonDropped`; `downOutsideDropped` (`(1600, 0)`); `upClampsToEdge` (after a down, up at `(2000, -5)` → up at `(-1020.5, -80)`); `upWithoutDownDropped`; `dragNeedsHeldButton`; `dragClamps`; `noButtonDownDropped`; `scrollMovesFirst` (scroll `scrollY: -3` at `(400, 200)` → `[move at p, .scroll(PostedScroll(point: p, deltaX: 0, deltaY: -3, flags: []))]`); `flagsCarried` (`[.option]` on a down → flags `[.option]`).
  - `releaseAllUpsEverything` — held keys 0 and 8 and the left button at `p` → `[mouse up left at p, key up 0, key up 8]` (buttons first, keys in press order); again → `[]`.
  - `needsFocus` (arguments): key down not held → true; down of a held key → false; key up → false; mouse down → true; scroll → true; drag, up, move → false.
- [ ] **Step 2: Run to verify failure** — focused run `--filter "MacKeyCodeTests|ShareGeometryTests|ClickCounterTests|InputStateTests"`.
- [ ] **Step 3: Implement.** Key-up text is always empty; an up's flags are the up event's own. A down of a button already held is dropped. Text loses control characters through `ControlCharacters.removed(from:)`.
- [ ] **Step 4: Run to verify pass.**
- [ ] **Step 5: Commit** — `feat: plan posted input from wire events`

### Task 5: Window focus rules

**Files:**
- Create: `Sources/CasementAppCore/WindowMatching.swift`; Test: `WindowMatchingTests.swift`

**Interfaces:**
- Produces (`public`, `Equatable, Sendable`; CasementMac reports raw Accessibility outcomes in these types and every decision is here):
  - `struct WindowSummary { let frame: Rect; let title: String?; init(frame:title:) }`; `enum FocusState { case focused, notFocused }`; `enum RaiseResult { case raised, notFound, failed }`.
  - `enum AXRead<Value: Equatable & Sendable> { case value(Value), noValue /* the app answered that there is none */, failed /* an error or a timeout */ }`; `enum AXStep { case succeeded, failed }`.
  - `enum WindowMatching { static let frameTolerance = 1.0; static func index(of frame: Rect, title: String?, in windows: [WindowSummary]) -> Int?; static func state(frontmost: AXRead<Int32>, targetPID: Int32, targetFrame: Rect?, targetTitle: String?, focused: AXRead<WindowSummary>) -> FocusState; static func raiseTarget(frame: Rect?, title: String?, windows: AXRead<[WindowSummary]>) -> Int?; static func raiseResult(frontmost: AXStep, raise: AXStep, main: AXStep) -> RaiseResult }`.
  - Titles are compared with an empty title (`""`) counting as `nil`, on both sides.
  - `index`: windows whose origin and size are each within `frameTolerance`; one → it; several → the first whose title equals `title`, else the first; none → `nil`.
  - `state` fails closed: frontmost other than `.value(targetPID)` → `.notFocused`; `targetFrame` `nil` → `.notFocused`; `focused` `.failed` → `.notFocused`; `.noValue` → `.focused` (frontmost is enough); `.value(w)` → `.focused` when `w.frame` is within tolerance of `targetFrame` and `w.title` equals `targetTitle`, else `.notFocused` (a native tab shares its window's frame; same-frame windows with the same title are a known limit).
  - `raiseTarget`: `nil` when the frame is unknown, the windows read isn't a value, or `index` finds none (the adapter then answers `.notFound`).
  - `raiseResult`: frontmost or raise failed → `.failed`; else `.raised` (a failed `AXMain` is ignored: the re-check decides).

- [ ] **Step 1: Write the failing tests** — `exactFrameMatches`; `halfPointOffMatches`; `twoPointsOffDoesNot`; `titleBreaksTies` (two equal frames, the second titled `"GitHub"` → 1); `firstWhenNoTitleMatches` → 0; `untitledBreaksTies` (two equal frames, the second untitled; target title and second title `nil`/`nil`, `nil`/`""`, `""`/`nil` → 1); `noneMatch` → `nil`; `stateRules` (arguments): frontmost `.value(7)`, `.noValue`, `.failed` → `.notFocused`; own pid with focused `.value` of an equal frame and title → `.focused`; of another frame → `.notFocused`; of an equal frame and another title (a tab) → `.notFocused`; target `"GitHub"` and focused title `nil` → `.notFocused`; both untitled → `.focused`; `""` against `nil`, either way round → `.focused`; focused `.noValue` → `.focused`; focused `.failed` → `.notFocused`; `targetFrame: nil` → `.notFocused`. `raiseTargetRules` (arguments): frame `nil`, windows `.failed`, windows `.noValue`, no match → `nil`; a match → its index. `raiseResultRules` (arguments): all succeeded → `.raised`; frontmost failed → `.failed`; raise failed → `.failed`; only main failed → `.raised`.
- [ ] **Step 2–4:** fail, implement, pass.
- [ ] **Step 5: Commit** — `feat: match and focus the shared window`

### Task 6: Input injector

**Files:**
- Create: `Sources/CasementAppCore/InputSeams.swift`, `InputInjector.swift`; Test: `InputInjectorTests.swift`; `Tests/CasementTestSupport/FakePoster.swift`, `FakeFocus.swift`, `FakeInputClock.swift`

**Interfaces:**
- Consumes: Tasks 4–5; `PollSleeper`.
- Produces:
  - `public` seams: `protocol InputPosting: Sendable { func post(_ inputs: [PostedInput]) }` (synchronous, so posts never interleave); `struct FocusTarget: Equatable, Sendable { let pid: Int32; let windowID: UInt32; init(pid:windowID:) }`; `protocol WindowFocusing: Sendable { func state(of target: FocusTarget) async -> FocusState; func raise(_ target: FocusTarget) async -> RaiseResult }` (must not block the cooperative pool); `protocol InputClock: Sendable { func now() -> ContinuousClock.Instant }`; `struct InputDependencies: Sendable { let poster: any InputPosting; let focus: any WindowFocusing; let sleeper: any PollSleeper; let clock: any InputClock; init(poster:focus:sleeper:clock:) }`.
  - `internal`: `enum DropReason: Equatable { case stopped, unfocused, nothingToPost }`; `enum InjectionResult: Equatable { case posted, dropped(DropReason) }`; `actor InputInjector { static let focusChecks = 10; static let focusInterval: Duration = .milliseconds(20); init(target: FocusTarget, geometry: ShareGeometry, dependencies: InputDependencies); func reconfigure(_ config: CaptureConfig); func noteFrame(width: Int, height: Int); func inject(_ event: InputEvent) async -> InjectionResult; func stop(); func shouldReport() -> Bool /* true once per run of refusals */ }`.
  - `inject`: stopped → `.dropped(.stopped)`; if `needsFocus`: `state` → `.focused` goes on; else `raise` (not `.raised` → `.dropped(.unfocused)`), then up to `focusChecks` × (sleep `focusInterval`, `state`); never focused → `.dropped(.unfocused)`. After every `await` it re-checks `stopped` (actor re-entrancy). Then `plan` with `clock.now()`; empty → `.dropped(.nothingToPost)`; else `post` → `.posted`, which also re-arms `shouldReport()`. `stop()`: posts `releaseAll()` once, then refuses everything.
  - Fakes (`public`): `FakePoster` (`posted: [PostedInput]` flattened; `waitForPosts(_ count:)`); `FakeFocus(states: [FocusState], then: FocusState = .focused, raise: RaiseResult = .raised, raises: Gate.Mode = .open)` with `calls: [FocusCall]` (`enum FocusCall { case state, raise }`) and `public let raiseGate: Gate`, the gate every `raise` passes (a test waits for arrivals and releases it); `FakeInputClock` (`now()`, `advance(by:)`).

- [ ] **Step 1: Write the failing tests** (`target = FocusTarget(pid: 100, windowID: 42)`, Task 4 geometry, `FakePollSleeper(.immediate)` unless stated)
  - `postsWhenFocused` — `FakeFocus(states: [.focused])`, key down → `.posted`, posted `[down(0, "a")]`, calls `[.state]`.
  - `raisesThenPosts` — states `[.notFocused, .notFocused, .focused]` → calls `[.state, .raise, .state, .state]`, sleeper recorded `[20 ms, 20 ms]`, posted.
  - `givesUpAfterTenChecks` — always `.notFocused` → `.dropped(.unfocused)`, nothing posted, 10 × 20 ms slept.
  - `raiseFailureDrops` (arguments `.notFound`, `.failed`) → `.dropped(.unfocused)`, no sleeps.
  - `upsSkipFocus` — after a posted down, its up → posted, no further focus call.
  - `stopReleasesHeld` — key 0 down, mouse down at `(400, 200)`, `stop()` → posted ends `[mouse up left at p, key up 0]`; then a key down → `.dropped(.stopped)`; `stop()` again posts nothing.
  - `stopDuringFocusWait` — `FakeFocus(states: [.notFocused], raises: .held)`: inject waits in `raise` (`raiseGate` has one arrival); `stop()`; `raiseGate.release()` → `.dropped(.stopped)`, nothing posted.
  - `reconfigureMovesMapping` — `reconfigure(CaptureConfig(displayID: 2, sourceRect: rect(0, 0, 800, 400), outputSize: 1600×800))` → a down at `(400, 200)` goes to `(-1720, -80)`.
  - `noteFrameRescales` — `noteFrame(16, 8)` → down at `(8, 4)` → `(-1420, 120)`.
  - `clockCountsClicks` — down, up, `advance(by: .milliseconds(100))`, down → click count 2; up; `advance(by: .milliseconds(600))`, down → 1.
  - `reportsOncePerRun` — `shouldReport()` true, then false; after a posted event, true again.
- [ ] **Step 2–4:** fail, implement, pass.
- [ ] **Step 5: Commit** — `feat: inject input into the shared window`

### Task 7: Shared permission declarations

The declarations below are setup's (its plan's Tasks 1 and 7, contract in Global Constraints). **If setup's PR 1 is on main when this task starts, they are already there: check that each matches, add nothing, and go to Task 8 without a commit.** Otherwise copy them with setup's file names and text, so the second branch to merge only deletes its own copy. This slice changes no menu text: the menu's Accessibility status is setup's `permissionsLine` Input mark, shown once `InputSupport.current` is `.available`.

**Files (only while setup's PR 1 isn't on main):**
- Create: `Sources/CasementAppCore/PermissionKind.swift`, `Sources/CasementMac/AccessibilityPermission.swift`; Test: `Tests/CasementAppCoreTests/PermissionKindTests.swift`
- Modify: `Sources/CasementAppCore/Seams.swift` (`PermissionReading` and its doc), `SessionEvent.swift`; `Tests/CasementTestSupport/FakePermissions.swift` (now a `final class`); `Tests/CasementAppCoreTests/SessionEventTests.swift`

**Interfaces (`public`, documented, as setup declares them):**
- `enum PermissionKind: String, CaseIterable, Equatable, Sendable { case screenRecording, accessibility }`; `enum InputSupport: Equatable, Sendable { case unavailable, available; static let current: InputSupport = .unavailable }` (the one switch; see Task 14 for when it flips).
- `PermissionReading.accessibility() -> Permission` ("Reading never asks macOS for it."); CasementMac `extension ScreenRecordingPermission { public func accessibility() -> Permission }` = `AXIsProcessTrusted() ? .granted : .denied`.
- `SessionEvent.permissionMissing(PermissionKind)`, description `"permission missing: <rawValue>"`.
- Test support: `public final class FakePermissions: PermissionReading { init(screenRecording: Permission = .granted, accessibility: Permission = .granted); func set(_ kind: PermissionKind, _ permission: Permission) }` (state in a `Mutex`); existing call sites compile unchanged.

- [ ] **Step 1: Write the failing tests** — `PermissionKindTests`: `inputSwitchIsOff` (`InputSupport.current == .unavailable`; comment: whichever of setup's PR 1 and this plan's PR 3 lands last flips it and renames this test `inputSwitchIsOn`); `kindNamesAreFixed` (`PermissionKind.allCases.map(\.rawValue) == ["screenRecording", "accessibility"]`). `SessionEventTests.descriptions` rows `(.permissionMissing(.screenRecording), "permission missing: screenRecording")` and `(.permissionMissing(.accessibility), "permission missing: accessibility")`.
- [ ] **Step 2–4:** fail, implement, pass; `env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" LANG=en_US.UTF-8 swift build`.
- [ ] **Step 5: Commit** — `feat: add permission kinds and Accessibility`

### Task 8: Input adapters

**Files:**
- Create: `Sources/CasementMac/CGEventPoster.swift`, `AXWindowFocus.swift`, `SystemInputClock.swift`
- Modify: the spec's "Other rules" (pointer exceptions)

**Interfaces:**
- Produces (`public`, ungated, no logic): `struct CGEventPoster: InputPosting { init() }`, `struct AXWindowFocus: WindowFocusing { static let messagingTimeout: Float = 0.2; init() }`, `struct SystemInputClock: InputClock { init() }`.

No unit tests (ungated). Each method translates and reports raw outcomes; every rule is in Tasks 4–6 (`WindowMatching` decides focus and raise results).

- [ ] **Step 1: `CGEventPoster`** — `CGEventSource(stateID: .hidSystemState)`; keys: `CGEvent(keyboardEventSource:virtualKey:keyDown:)`, flags from `Modifiers` (`.maskShift`, `.maskControl`, `.maskAlternate`, `.maskCommand`), `.keyboardEventAutorepeat` = 1 for `.autorepeat`, `keyboardSetUnicodeString` with `Array(text.utf16)` when the text isn't empty; mouse: `CGEvent(mouseEventSource:mouseType:mouseCursorPosition:mouseButton:)` (`left…`, `right…`, `otherMouse…` with `.center` for middle; `.mouseMoved` for moves), `.mouseEventClickState` = click count; scroll: `CGEvent(scrollWheelEvent2Source:units: .line, wheelCount: 2, wheel1: deltaY, wheel2: deltaX, wheel3: 0)`, `location = point`; each `post(tap: .cghidEventTap)`. A `nil` event is skipped. Nothing is logged.
- [ ] **Step 2: `AXWindowFocus`** — every AX call runs on a private serial `DispatchQueue` behind a continuation, with `AXUIElementSetMessagingTimeout(…, messagingTimeout)` on each element, so a hung app can't stall a session. Every read becomes an `AXRead`: success → `.value`, `AXError.noValue` → `.noValue`, any other error or timeout → `.failed`; every write or action becomes an `AXStep`. Target frame and title: `CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID)` → `kCGWindowBounds`, `kCGWindowName` (missing → `nil`). Frontmost: system-wide element `kAXFocusedApplicationAttribute` → `AXUIElementGetPid`. Windows: `AXUIElementCreateApplication(pid)` → `kAXWindowsAttribute`, each `kAXPositionAttribute`/`kAXSizeAttribute` (`AXValueGetValue`) and `kAXTitleAttribute` → `WindowSummary`; if any window's frame can't be read, the whole windows read is `.failed`, so `raiseTarget`'s index stays aligned with the Accessibility elements. Focused: `kAXFocusedWindowAttribute`, its position, size and `kAXTitleAttribute` → `WindowSummary`. A title the app says has no value (`AXError.noValue`), or a window that doesn't support `kAXTitleAttribute` (`AXError.attributeUnsupported`), gives a `nil` title; any other failed title read (an error or a timeout) fails the read it belongs to (fail closed). `state` returns `WindowMatching.state(frontmost:targetPID:targetFrame:targetTitle:focused:)`, with `targetTitle` the `kCGWindowName` it already reads. `raise`: `WindowMatching.raiseTarget(frame:title:windows:)` (`nil` → `.notFound`), then `kAXFrontmostAttribute` = true on the app, `kAXRaiseAction` and `kAXMainAttribute` = true on that window, and returns `WindowMatching.raiseResult(frontmost:raise:main:)`.
- [ ] **Step 3: `SystemInputClock`** — `ContinuousClock.now`.
- [ ] **Step 4: Spec edit** — "Other rules": replace "Two exceptions: … and CasementCodeSign passes Security's out-parameters (…) with Swift's inout-to-pointer `&`, whose pointers live only for the call." with "Three exceptions: the capture adapter copies each frame out of its locked `CVPixelBuffer` with `Data(bytes:count:)`, and everything after that copy is tested; CasementCodeSign passes Security's out-parameters (`SecRequirementCreateWithString`, `SecCodeCopyGuestWithAttributes`, `SecCodeCopyStaticCode`, `SecCodeCopySigningInformation`) with Swift's inout-to-pointer `&`; and CasementMac passes Accessibility out-parameters (`AXUIElementCopyAttributeValue`, `AXValueGetValue`, `AXUIElementGetPid`) the same way and typed text to `CGEvent.keyboardSetUnicodeString` as a Swift array. Every such pointer lives only for the call."
- [ ] **Step 5: Verify** — `env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" LANG=en_US.UTF-8 swift build` (no warnings); `scripts/test.sh` green.
- [ ] **Step 6: Commit** — `feat: add CGEvent and Accessibility adapters`

### Task 9: Session input

**Files:**
- Modify: `Sources/CasementAppCore/AppSession.swift` (`SessionDependencies` + `input`; `.input` handled), `SessionState.swift` (`ActiveShare.input`; `injector(for:)`), `ShareController.swift`, `SessionReplies.swift`; `Sources/CasementApp/AppDelegate.swift`; `Tests/CasementTestSupport/FakeSettings.swift` (now a `final class` with `set(_:)`); `Tests/CasementAppCoreTests/SessionRig.swift`, `AppSessionTests*.swift`, `AppServerTests.swift` (it builds `SessionDependencies` too); `Tests/CasementEndToEndTests/EndToEndTests.swift` (rig dependencies)
- Create: `Tests/CasementAppCoreTests/AppSessionTests+Input.swift`
- Modify: the spec's Input section (three bullets, Step 5)

**Interfaces:**
- Consumes: Tasks 4–8.
- Produces:
  - `public` `SessionDependencies.input: InputDependencies` (last init parameter).
  - `internal`: `SessionReplies.accessibilityMissing = ErrorReply(code: .permissionMissing, message: "Casement.app doesn't have Accessibility permission, so keys and clicks are ignored. On the Mac, turn it on in System Settings › Privacy & Security › Accessibility.")` while setup isn't in; if setup's PR 2 (its `SessionReplies.permissionMissing` text) is on main, the contract text "Casement.app doesn't have Accessibility permission, so keys and clicks are ignored. Its setup window is waiting on the Mac's screen." instead. Tests compare with the constant, never the text; `ActiveShare.input: InputInjector` (created at share start with `FocusTarget(pid: window.appPID, windowID:)` and `ShareGeometry(displayOrigin: <the plan's display's frame origin>, config:)`; the private `SharePlan` carries that origin from the snapshot); `ActiveShare.stop` calls `await input.stop()` first; `SessionState.injector(for windowID: UInt32) -> InputInjector?`; `ShareController.input(_ event: InputEvent) async -> SessionEnd?`.
  - `ShareController.input`: no share of the event's window → `nil`, nothing sent. Remote viewing off → if `shouldReport()`, deliver `.error(SessionReplies.remoteViewingOff)`. Accessibility denied → if `shouldReport()`, record `.permissionMissing(.accessibility)` in the session log (inside that branch, so once per run of refusals) and deliver `.error(SessionReplies.accessibilityMissing)`. Refusals go out through the connection directly, never `AppSession.reply(_:)` (after setup's PR 1 it matches only the exact Screen Recording refusal constant; slice 2 records its own `.permissionMissing(.accessibility)` event). A refusal that can't be delivered returns `.ioError`; otherwise `inject` and return `nil`. `AppSession.handle` returns that end, as for `show` and `resize`. Successful `apply` calls `reconfigure`; each frame calls `noteFrame` before it is delivered. `launch`, `menuRequest`, `menuPress` stay `unsupported`.
  - `AppDelegate`: `input: InputDependencies(poster: CGEventPoster(), focus: AXWindowFocus(), sleeper: ClockSleeper(), clock: SystemInputClock())`.
  - `SessionRig` gains `poster: FakePoster`, `focus: FakeFocus` (default always focused), `permissions: FakePermissions`, `settings: FakeSettings`; the end-to-end rig gets the same defaults.

- [ ] **Step 1: Write the failing tests** (`AppSessionTests+Input`; the share is window 42 from `SessionRig`: `sourceRect (100, 100, 1340, 800)` on the main display, output 770 × 460)
  - `keysReachThePoster` — show, then `.input(.key(KeyEvent(windowID: 42, keyCode: 0, text: "a", modifiers: [], phase: .down)))` and its up → poster `[down(0, "a"), up(0, "")]`; no reply sent for either.
  - `clickMapsToScreen` — show, `.input(.mouse(MouseEvent(windowID: 42, x: 385, y: 230, button: .left, action: .down, scrollX: 0, scrollY: 0, modifiers: [])))` → `[move at (770, 500), down left at (770, 500), click count 1]`.
  - `frameSizeUsedForClicks` — show, deliver a 16 × 10 frame and wait until it is sent, then a down at `(8, 5)` → at `(770, 500)`.
  - `otherWindowDropped` — `.input` for window 7 → nothing posted, nothing sent; `noShareDropped` — `.input` before any show → same.
  - `accessibilityRefusedOnce` — `FakePermissions(accessibility: .denied)`: show, two key downs and a click → sent holds exactly one `.error(SessionReplies.accessibilityMissing)`; nothing posted; log holds `.permissionMissing(.accessibility)` once and no `.permissionMissing(.screenRecording)`; the capture is still running.
  - `grantRestoresInput` — denied: key → error 1 and event 1; `permissions.set(.accessibility, .granted)`; key → posted; `set(.accessibility, .denied)`; key → error 2 and event 2.
  - `viewingOffRefusesInput` — show, `settings.set(.disallowed)`, two keys → exactly one `.error(SessionReplies.remoteViewingOff)` sent; nothing posted.
  - `refusalSendFailureEnds` — denied, and the connection's sends fail → the session ends with `.ended(.ioError)`.
  - `hideReleasesInput` — key 0 down, then `.hide(windowID: 42)` → poster's last is `up(0)`; the capture stopped once.
  - `sessionEndReleasesInput` — key 0 down, the CLI hangs up → poster's last is `up(0)`.
  - `neverLogsInput` — keys with text `"hunter2"`, a click, a scroll, then hang up → `log.events == [.started, .sharing(windowID: 42), .stoppedSharing(windowID: 42), .ended(.peerClosed)]`.
  - Updated: `unsupportedRequest` arguments drop `input`.
- [ ] **Step 2: Run to verify failure** — focused run `--filter AppSessionTests`.
- [ ] **Step 3: Implement**, including `AppDelegate`, `SessionRig` and the end-to-end rig.
- [ ] **Step 4: Run to verify pass**, then `scripts/test.sh` and `python3 -I scripts/build_app.py`.
- [ ] **Step 5: Spec edit** — Input section, after "Focus": "**Without Accessibility** input is refused with a message naming it, and viewing goes on." / "**Never posted:** Ctrl-Cmd-Q, Shift-Cmd-Q and Opt-Shift-Cmd-Q (they lock the Mac or log out, and it can't be unlocked remotely) and Opt-Cmd-Esc, matched by US key position: on a Mac with another layout they sit on other keys." / "**Released on stop:** every key and button Casement pressed is released when sharing of that window stops."
- [ ] **Step 6: Commit and open PR 2** — `feat: route input from sessions to the window` (body: CAS-29, CAS-25 part; links the cross-branch contract and says whether this PR carries copies of setup's shared declarations). Before merging, rebase on main: if setup's PR 1 landed meanwhile, this PR merges second, so it deletes its own copies (Task 7's files and hunks, its Accessibility reader included) and keeps setup's; if setup's PR 2 landed, `SessionReplies.accessibilityMissing` takes the contract text.

---

## PR 3 — `feat/slice2-cli-input` (CAS-39, CAS-18)

Note for PR 3: the CLI's socket writes must never block its terminal loop. A stalled app or socket must not hold back reading the terminal, so prefix `q` always quits.

Shared fixtures (CLI tests): `kittyOK = "\u{1B}_Gi=31;OK\u{1B}\\\u{1B}[?31u\u{1B}[?1016;1$y\u{1B}[?62c"`; slice 1's `ok` answers for a legacy terminal; `kitty = InputModes(keyboard: .kitty, mouse: .pixels)`, `legacy = InputModes(keyboard: .legacy, mouse: .cells)`.

### Task 10: Probe and input modes

**Files:**
- Create: `Sources/CasementCore/Terminal/InputModes.swift`
- Modify: `Sources/CasementCore/Terminal/TerminalControl.swift`; `Sources/CasementCLI/KittyProbe.swift`, `ShowFlow.swift` (`ShowState.parser: TerminalInputParser`, `pendingInput: [TerminalInput]`, `modes: InputModes`), `ShowFlow+Detection.swift`, `ShowFlow+Cleanup.swift`, `ShowFlow+Loop.swift`
- Delete: `Sources/CasementCore/Terminal/TerminalReplyParser.swift`, `Tests/CasementCoreTests/Terminal/TerminalReplyParserTests.swift` (its cases live on in Tasks 1–2)
- Test: `TerminalControlTests.swift`, `KittyProbeTests.swift`, `ShowFlowEntryTests*.swift`, `ShowFlowLoopTests*.swift`, `ShowRig.swift`, `EndToEndTests.swift`

**Interfaces:**
- Produces in CasementCore (`public`, `Equatable, Sendable`): `enum KeyboardProtocol { case kitty, legacy }`; `enum MouseEncoding { case pixels, cells }`; `struct InputModes { let keyboard: KeyboardProtocol; let mouse: MouseEncoding; init(keyboard:mouse:) }`; `TerminalControl.kittyKeyboardFlags = 31`, `.keyboardQuery = "\u{1B}[?u"`, `.pixelMouseQuery = "\u{1B}[?1016$p"`, `static func enableInput(_ modes: InputModes) -> String`, `static func disableInput(_ modes: InputModes) -> String` (new `PrivateMode` cases are `private`, as the type's are).
- Produces in CasementCLI, in `KittyProbe.swift` (`public`, as `ProbeResult` is; `CellSize` is a CLI type): `struct TerminalFeatures: Equatable, Sendable { let cellSize: CellSize?; let modes: InputModes; init(cellSize:modes:) }`; `ProbeResult.supported(TerminalFeatures)`; `KittyProbe.handle(_ input: TerminalInput) -> ProbeResult?`.
- ShowFlow (`internal`): detection returns the cell size and the modes; the session write is `TerminalControl.enterSession + TerminalControl.enableInput(modes)` (one write, so the opening write count stays 3); cleanup's last write is `TerminalControl.disableInput(modes) + FrameDrawing.endSession`. Until Task 14, `q` (press or tap, no modifiers) or Ctrl-C quits.

- [ ] **Step 1: Write the failing tests**
  - `TerminalControlTests`: `enableInput(kitty) == "\u{1B}[>31u\u{1B}[?1000h\u{1B}[?1002h\u{1B}[?1006h\u{1B}[?1016h\u{1B}[?1004h\u{1B}[?2004h"`; `enableInput(legacy) == "\u{1B}[?1000h\u{1B}[?1002h\u{1B}[?1006h\u{1B}[?1004h\u{1B}[?2004h"`; `disableInput(kitty) == "\u{1B}[?2004l\u{1B}[?1004l\u{1B}[?1016l\u{1B}[?1006l\u{1B}[?1002l\u{1B}[?1000l\u{1B}[<u"`; `disableInput(legacy) == "\u{1B}[?2004l\u{1B}[?1004l\u{1B}[?1006l\u{1B}[?1002l\u{1B}[?1000l"`; the three constants.
  - `KittyProbeTests`: `.skip` query `== KittyGraphics.query + "\u{1B}[?u\u{1B}[?1016$p\u{1B}[c"`; `.ask` `== KittyGraphics.query + "\u{1B}[16t\u{1B}[?u\u{1B}[?1016$p\u{1B}[c"`; `[OK, da1]` → `.supported(TerminalFeatures(cellSize: nil, modes: legacy))`; `[OK, .keyboardFlags(31), .modeReport(mode: 1016, setting: .reset), da1]` → `kitty`; `pixelSettings` (arguments `.set`, `.reset`, `.permanentlySet` → pixels; `.notRecognized`, `.permanentlyReset` → cells); `otherModeIgnored` (`mode: 1006`) → cells; a `.key` → `nil`. Slice 1's result tests change only their expected values.
  - ShowFlow: `entersSessionAfterProbe` → writes `[KittyProbe(cellSize: .skip).query, TerminalControl.enterSession + TerminalControl.enableInput(legacy), titleRow]`; `kittyTerminalGetsKittyModes` (answer `kittyOK`) → second write `enterSession + enableInput(kitty)`, and after `"\u{1B}[113;;113u"` the last write is `disableInput(kitty) + FrameDrawing.endSession`, `.success`; `exitPaths`: every row's last write is `disableInput(legacy) + endSession` (`ShowRig.leave` and the end-to-end `leave` gain the prefix); `ctrlCDuringDetectionQuits` unchanged.
- [ ] **Step 2–4:** fail, implement (delete the old parser last), pass; `scripts/test.sh`.
- [ ] **Step 5: Commit** — `feat: turn on Kitty keys and pixel mouse`

### Task 11: Key translation

**Files:**
- Create: `Sources/CasementCLI/KeyTranslation.swift`; Test: `KeyTranslationTests.swift`

**Interfaces (all `internal`):**
- Consumes: CasementCore's `MacKeyCode`, `MacKey`, `ShiftLevel` (Task 4), `ControlCharacters` (Task 2), `WireLimits.clampedForWire(_:)`.
- `enum KeyTranslation { static func event(_ press: KeyPress, phase: KeyPhase, windowID: UInt32, adding extra: Modifiers = []) -> KeyEvent?; static func modifiers(_ modifiers: KeyModifiers) -> Modifiers; static func pasted(_ character: Character, windowID: UInt32) -> [KeyEvent] }`
  - Modifiers: shift → `.shift`, alt → `.option`, control → `.control`, superKey → `.command`; others dropped. A `.shifted` character adds `.shift`.
  - Text: the press's text through `ControlCharacters.removed(from:)` then `WireLimits.clampedForWire(_:)`, only for `.down`; dropped when `extra` holds `.command`. Pasted text is clamped the same way. Character keys without a US key get `keyCode: nil`; `nil` key code with empty text → `nil`. Named and function keys have empty text. `.modifier` and `.unmapped` → `nil`.
  - `pasted`: CR, LF, CRLF → Return down and up; tab → Tab; a character holding any control scalar → `[]`; otherwise its text, with the US key when it is one scalar that has one.

- [ ] **Step 1: Write the failing tests** — `KeyTranslationTests` (window 42): `kittyTextKey` (`press a "a"`, `.down` → `KeyEvent(windowID: 42, keyCode: 0, text: "a", modifiers: [], phase: .down)`); `shiftedLetter` (`a+shift "A"` → keyCode 0, `"A"`, `[.shift]`); `legacyUppercaseAddsShift` (`tap A "A"` → 0, `"A"`, `[.shift]`); `superBecomesCommand` (`c+super` → 8, `""`, `[.command]`); `altBecomesOption` (`e+alt` → 0x0E, `""`, `[.option]`); `locksDropped` (`[.capsLock, .numLock, .hyper, .meta]` → `[]`); `upHasNoText`; `namedKey` (enter → 0x24, `""`); `functionKey` (F5 → 0x60; F21 → `nil`); `textOnlyCharacter` (`tap é "é"` → `nil` key code, `"é"`); `nothingToType` (`é+ctrl` no text, `mod:shift`, `unmapped:57358` → `nil`); `controlTextStripped` (`"a\u{7}"` → `"a"`); `commandDropsText` (`press a "a"`, adding `[.command]` → 0, `""`, `[.command]`); `pastedCharacters` (`"a"` → down `(0, "a")`, up `(0, "")`; `"\r\n"` and `"\n"` → Return down/up; `"\t"` → Tab; `"\u{7}"` → `[]`; `"é"` → down `(nil, "é")`, up `(nil, "")`); `pastedClampedForWire` (`"e"` followed by 3 000 × U+0301, one grapheme of 6 001 bytes → its down's text is at most `WireLimits.maxStringBytes` bytes, and `Message.input` of it encodes).
- [ ] **Step 2–4:** fail, implement, pass.
- [ ] **Step 5: Commit** — `feat: translate keys to Mac key codes`

### Task 12: Pointer mapping

**Files:**
- Create: `Sources/CasementCLI/PointerMapping.swift`; Test: `PointerMappingTests.swift`

**Interfaces (all `internal`):** consumes CasementCore's `EdgeClamp` (Task 4); `struct PointerGeometry: Equatable, Sendable { let picture: Rect; let frameSize: Size; let encoding: MouseEncoding; let cell: CellSize; init?(placement: Placement, cell: CellSize, frameWidth: Int, frameHeight: Int, encoding: MouseEncoding) }` — `picture = (column × cell.width, row × cell.height, columns × cell.width, rows × cell.height)`; `nil` when the frame or cell has no pixels. `enum PointerMapping { static func terminalPixel(x: Int, y: Int, in geometry: PointerGeometry) -> Point; static func framePixel(x: Int, y: Int, in geometry: PointerGeometry, clamp: EdgeClamp) -> Point? }` — pixels as reported; cells 1-based to the cell's centre (`(max(x, 1) − 1 + 0.5) × cell.width`); `.inside` uses `CoordinateMapping.framePixel`; `.toEdge` first clamps to `[minX, maxX − 1] × [minY, maxY − 1]`.

- [ ] **Step 1: Write the failing tests** (`geometry` = placement `(3, 1, 74, 23)`, cell 10 × 20, frame 16 × 10, `.pixels` → picture `(30, 20, 740, 460)`): `pictureFromPlacement`; `noPixelsNoGeometry` (frame width 0; cell 0 × 20); `pixelsAsReported` (`(400, 250)` → `(400, 250)`); `cellsToCentre` (`.cells`, `(41, 13)` → `(405, 250)`; `(0, 0)` → `(5, 10)`); `insidePicture` (`(400, 250)` → `(8, 5)`); `outsideDropped` (`(10, 10)` title row, `(29, 250)` left bar, `(770, 250)` right edge) → `nil`; `clampedToEdge` (`(1000, 600)`, `.toEdge` → `Point(x: 739.0 / 740.0 * 16.0, y: 459.0 / 460.0 * 10.0)`; `(0, 0)` → `(0, 0)`).
- [ ] **Step 2–4:** fail, implement, pass.
- [ ] **Step 5: Commit** — `feat: map pointer reports to frame pixels`

### Task 13: Prefix keys and forwarding

**Files:**
- Create: `Sources/CasementCLI/PrefixKeys.swift`, `InputForwarder.swift`, `InputForwarder+Keys.swift`, `InputForwarder+Pointer.swift`; Test: `PrefixKeysTests.swift`, `InputForwarderTests.swift`, `InputForwarderPointerTests.swift`

**Interfaces (all `internal`):**
- `enum PrefixDecision: Equatable { case pass, swallow, quit, sendPrefix, sendWithCommand }`; `struct PrefixKeys { static let reserved: Set<Character> = ["|", "-", "o", "w", "m", "x", "?"]; private(set) var isArmed: Bool; init(); mutating func decide(_ press: KeyPress) -> PrefixDecision; mutating func disarm() }`
  - Idle: a press or tap of `]` + control (other modifiers ignored) arms → `.swallow`; anything else → `.pass`. Armed, staying armed: releases → `.pass`; repeats and `.modifier` keys → `.swallow`. Armed, then disarmed: the prefix → `.sendPrefix`; `q` (the typed character: text, else the key's character; no ctrl, alt or super) → `.quit`; a reserved character, or an arrow without modifiers → `.swallow`; anything else → `.sendWithCommand`.
- `enum ForwardAction: Equatable { case send(InputEvent); case quit; static func coalesced(_ actions: [ForwardAction]) -> [ForwardAction] }` — adjacent scrolls with the same window, position and modifiers summed, clamped to `Int16`.
- `struct InputForwarder { static let maxPasteCharacters = 4096; init(windowID: UInt32, keyboard: KeyboardProtocol); mutating func forward(_ input: TerminalInput, pointer: PointerGeometry?) -> [ForwardAction] }`
  - Keys: in Kitty mode every key event sets the held modifiers to its own. `.modifier` keys send nothing. The prefix decides presses, taps and repeats. In Kitty mode a tap is sent only when it is a mapped Ghostty keybind: `a+ctrl`, `e+ctrl`, `b+alt`, `f+alt` become Cmd-Left, Cmd-Right, Opt-Left, Opt-Right (a keybind added later joins this map). Every other Kitty-mode tap is dropped before the prefix decides: real keys arrive as CSI sequences, so such a tap is the tail of a stalled sequence, a timed-out ESC or ESC + introducer (`escape`, `[`, `O`, `P`, `_`, `]` + alt), or the plain bytes of a stalled paste's rest (an escape sequence in that rest is sent as a key: the known limit in Review Focus 4). In legacy mode every tap is sent. Down (and up at once for a tap, or any press in legacy mode); a release sends up only for a key sent down and not yet up (held keys kept in order). `.sendPrefix` → Ctrl-] down and up; `.sendWithCommand` → the key + `.command`, down and up.
  - Mouse (needs `pointer`): press inside → down, button held; release or drag of a held button → clamped up or drag; motion without a button → move, inside only; wheel inside → scroll (up/down `scrollY` ±1, left/right `scrollX` ±1); buttons map to `.left`, `.middle`, `.right`; modifiers from the report plus `.command` while super is held.
  - Focus lost → ups for held buttons (at their last position), then held keys; held modifiers cleared; prefix disarmed. Focus gained → nothing.
  - Paste: started → budget `maxPasteCharacters`; text → `KeyTranslation.pasted` per character while the budget lasts; never through the prefix.
  - Replies (`graphicsReply`, `deviceAttributes`, …) → nothing.

- [ ] **Step 1: Write the failing tests** (events from `TerminalInputParser` on the strings given; window 42; `Down(code, text, mods)`/`Up(code, mods)` stand for the matching `.send(.input(.key(KeyEvent(…))))`)
  - `PrefixKeysTests`: `prefixArms` (`press ]+ctrl` → `.swallow`, `isArmed`); `prefixThenQQuits`; `prefixTwiceSendsPrefix`; `prefixThenKeySendsCommand` (`press c` → `.sendWithCommand`); `modifierKeysKeepItArmed` (`press mod:shift+shift` → `.swallow`; then `press z+shift "Z"` → `.sendWithCommand`); `reservedKeysDoNothing` (arguments: legacy `tap | "|"`, Kitty `press \+shift "|"`, `-`, `o`, `w`, `m`, `x`, `?`, left, right, up, down) → `.swallow`, disarmed; `releasesPassWhileArmed`; `repeatsSwallowedWhileArmed`; `legacyTapArms` (`tap ]+ctrl`); `shiftQIsCommand` (`tap Q "Q"` → `.sendWithCommand`).
  - `InputForwarderTests` (Kitty unless stated): `pressThenRelease` (`"\u{1B}[97;;97u\u{1B}[97;1:3u"` → `[Down(0, "a", []), Up(0, [])]`); `releaseWithoutPressDropped` (`"\u{1B}[97;1:3u"` → `[]`); `legacyPressIsTapped` (legacy, `"\u{1B}[A"` → `[Down(0x7E), Up(0x7E)]`); `rawCtrlCIsTapped` (legacy, `"\u{3}"` → `[Down(8, "", [.control]), Up(8, [.control])]`); `repeatSendsDown` (`"\u{1B}[97;;97u\u{1B}[97;1:2u"` → two downs); `modifierKeysNotSent`; `cmdCForwarded` (`"\u{1B}[57444;9u\u{1B}[99;9u\u{1B}[57444;1:3u\u{1B}[99;1:3u"`, commented as ghostty-1.4.0-macos-kitty.tsv "cmd+c, cmd let go first" → `[Down(8, "", [.command]), Up(8, [])]`); `prefixQuits` (`"\u{1B}[93;5u\u{1B}[93;5:3u\u{1B}[57442;1:3u\u{1B}[113;;113u"` → `[.quit]`); `prefixThenTabFromCapture` (`"\u{1B}[93;5u\u{1B}[93;5:3u\u{1B}[57442;1:3u\u{1B}[9u\u{1B}[9;1:3u\u{1B}[113;;113u\u{1B}[32;;32u\u{1B}[113;1:3u\u{1B}[32;1:3u"`, commented as ghostty-1.4.0-macos-kitty.tsv "prefix ctrl+], then tab, q and space" → `[Down(0x30, "", [.command]), Up(0x30, [.command]), Down(0x0C, "q", []), Down(0x31, " ", []), Up(0x0C, []), Up(0x31, [])]`: the Tab after the prefix is Cmd-Tab, and its own release is dropped); `prefixCommandKey` (`"\u{1B}[93;5u\u{1B}[93;5:3u\u{1B}[97;;97u\u{1B}[97;1:3u"` → `[Down(0, "", [.command]), Up(0, [.command])]`); `prefixPrefixSendsCtrlBracket` (`"\u{1D}\u{1D}"`, legacy → `[Down(0x1E, "", [.control]), Up(0x1E, [.control])]`); `ghosttyKeybindsMapped` (arguments `"\u{1}"` → 0x7B `[.command]`, `"\u{5}"` → 0x7C `[.command]`, `"\u{1B}b"` → 0x7B `[.option]`, `"\u{1B}f"` → 0x7C `[.option]`); `keybindBytesStayInLegacy` (legacy `"\u{1}"` → 0x00 `[.control]`); `kittyStalledTailDropped` (Kitty, each stall being the parser's `flush()`: `"\u{1B}"` then `flush()`, and `"\u{1B}["` then `flush()` → `[]`; `"\u{1B}[<0;400;25"`, `flush()`, `"0M"` (taps `0`, `M`) → `[]`; `"\u{1B}[97;;9"`, `flush()`, `"7u"` (taps `7`, `u`) → `[]`; `"\u{1B}[200~ab"`, `flush()`, `"c\u{1B}[201~"` → only the pasted a and b, down and up, and no `c`; legacy: `"\u{1B}"` then `flush()` → `[Down(0x35, "", []), Up(0x35, [])]`); `kittyRawPrefixDropped` (Kitty: `"\u{1D}q"` → `[]`, no `.quit`: in Kitty mode the prefix arrives as `CSI 93;5u`, so a raw `0x1D` tap is dropped like any other); `focusLostReleasesEverything` (Task 12's `geometry`; key `a` down, left press at `(400, 250)`, then `"\u{1B}[O"` → `[mouse up left at (8, 5), Up(0, [])]`, and a following `release a` sends nothing); `pasteTypesText` (`"\u{1B}[200~a\u{1D}q\tb\r\u{1B}[201~"` → down/up of a, q, Tab, b, Return; no `.quit`); `pasteCapped` (4 097 × `"a"` pasted → 8 192 actions); `coalescesScrolls` (three wheel-down reports at one position, one wheel-up elsewhere → two scrolls, `scrollY` −3 and +1; 40 000 summed → −32 768).
  - `InputForwarderPointerTests` (Task 12 `geometry`): `clickInside` (`"\u{1B}[<0;400;250M\u{1B}[<0;400;250m"` → `MouseEvent(windowID: 42, x: 8, y: 5, button: .left, action: .down, scrollX: 0, scrollY: 0, modifiers: [])` then `.up`); `pressOutsideDropsRelease` (press at `(10, 10)`, release at `(400, 250)` → `[]`); `releaseOutsideClamped`; `dragNeedsHeldButton`; `wheelSigns` (up `scrollY` 1, down −1, left `scrollX` 1, right −1); `optionClick` (`<8;…` → `[.option]`); `cmdHeldClick` (`"\u{1B}[57444;9u\u{1B}[<0;400;250M"` → one down with `[.command]`; after `"\u{1B}[57444;1:3u"` the next click has `[]`); `noGeometryNoMouse` (`pointer: nil` → `[]`).
- [ ] **Step 2–4:** fail, implement, pass.
- [ ] **Step 5: Commit** — `feat: add prefix keys and input forwarding`

### Task 14: Forwarding while showing

**Files:**
- Create: `Sources/CasementCLI/ShowFlow+Input.swift`; Test: `Tests/CasementCLITests/ShowFlowInputTests.swift`
- Modify: `Sources/CasementCLI/ShowInbox.swift` (`ShowEvent.inputIdle(UInt64)`), `ShowFlow.swift` (`ShowState.forwarder`, `pointer`, `idleTimer`, `idleToken`, `notice`; `end(for:)`; link reader), `ShowFlow+Loop.swift`, `ShowFlow+Cleanup.swift` (cancel the idle timer); `Tests/CasementCLITests/ShowRig.swift`, `ShowFlow*Tests*.swift`, `Tests/CasementEndToEndTests/EndToEndTests.swift`
- Modify: the spec's Terminal UX (Step 5)

**Interfaces:**
- `public` `ShowEvent.inputIdle(UInt64)` — the parser's timeout for the read numbered so; not an end.
- `internal`: `ShowFlow.forward(_ inputs: [TerminalInput], _ state: inout ShowState) async throws(ShowEnd)`, `ShowFlow.handleIdle(_ token: UInt64, _ state: inout ShowState) async throws(ShowEnd)`.
- Rules: each `.input` feeds the parser, forwards the events, then, when `flushDelay` isn't `nil`, cancels the old idle timer and starts one that sleeps that long and posts `.inputIdle(idleToken)` (`idleToken` counts reads); an `.inputIdle` of another token is ignored. Actions are coalesced; `.send` actions are discarded until the first frame of the shown window has arrived, `.quit` throws `.quit`. Each frame drawn sets `pointer` from its placement, cell and size and `modes.mouse`. The link reader, after it has read a frame of the shown window, posts an `ErrorReply` with code `.permissionMissing` as `.server(.error(reply))` and keeps reading; the loop shows it as the title row, `TerminalControl.titleRow(reply.message, columns:)`, also after a resize. Any other error reply, and a `.permissionMissing` before a frame, ends the show as before.

- [ ] **Step 1: Write the failing tests** (`ShowRig` with `kittyOK` unless stated; a 16 × 10 frame drawn first, as in slice 1's loop tests; quit bytes depend on the mode, since Task 13 drops a Kitty-mode raw `0x1D` tap: `ShowRig.quitKeys(.kitty) = "\u{1B}[93;5u\u{1B}[113;;113u"`, `ShowRig.quitKeys(.legacy) = "\u{1D}q"`)
  - `keysForwarded` — `"\u{1B}[97;;97u\u{1B}[97;1:3u"` → link sent `.input(.key(KeyEvent(windowID: 42, keyCode: 0, text: "a", modifiers: [], phase: .down)))`, then the up.
  - `qIsForwarded` (legacy rig) — `"q"` → down and up for 0x0C; still running; `quitKeys(.legacy)` → `.success`.
  - `ctrlCIsForwarded` (legacy rig) — `"\u{3}"` → down and up for 0x08 `[.control]`; still running; `quitKeys(.legacy)` → `.success`.
  - `prefixQuitSendsNothing` — `"\u{1B}[93;5u\u{1B}[113;;113u"` → `.success`, no `.input` sent, last write `disableInput(kitty) + FrameDrawing.endSession`.
  - `inputWaitsForFirstFrame` — before any frame, `"\u{1B}[97;;97u"` → nothing sent; after the frame, `"\u{1B}[98;;98u"` → sent.
  - `clickForwarded` — `"\u{1B}[<0;400;250M"` → `.input(.mouse(MouseEvent(windowID: 42, x: 8, y: 5, button: .left, action: .down, scrollX: 0, scrollY: 0, modifiers: [])))`.
  - `scrollBurstCoalesced` — five `"\u{1B}[<65;400;250M"` in one read → one scroll, `scrollY: -5`.
  - `escapeSentAfterTimeout` (legacy rig, `FakeSleeper(.stepped)`) — `"\u{1B}"` → nothing; `advance()` → Escape (0x35) down and up.
  - `staleIdleIgnored` (legacy, `.stepped`) — `"\u{1B}"`, then `"[A"` before `advance()` → Up arrow down and up; `advance()` → nothing more.
  - `refusalKeepsShowing` — after the frame, the app sends `.error(ShowRig.refusal)` (a rig constant, `ErrorReply(code: .permissionMissing, message: "Input is off.")`: the CLI shows whatever text the app sends, so the test never repeats the app's) → next write `TerminalControl.titleRow(ShowRig.refusal.message, columns: 80)`; a later frame is still drawn; a resize redraws that title; `quitKeys(.kitty)` → `.success`.
  - `refusalBeforeFrameEnds` — the same reply before any frame → `.failure`, stderr `"casement: <message fitted to 200 cells>\n"`.
  - Updated: every slice 1 test that ends a show with `q` or Ctrl-C (legacy rigs, slice 1's `ok`) types `quitKeys(.legacy)`, and Task 10's `kittyTerminalGetsKittyModes` types `quitKeys(.kitty)` in place of `"\u{1B}[113;;113u"`; `exitPaths` rows `"q"` and `"\u{3}"` become `quitKeys(.legacy)`; `strayRepliesDoNotQuit` becomes `repliesNotForwarded` (`"\u{1B}_Gi=1;OK\u{1B}\\\u{1B}[?62c"` → no `.input` sent); end-to-end `showEndToEnd` (legacy answer) types `quitKeys(.legacy)`.
- [ ] **Step 2–4:** fail, implement, pass; `scripts/test.sh`.
- [ ] **Step 5: Spec edit** — Terminal UX, after the prefix bindings: "Every other key, Ctrl-C included, goes to the shown window. Until splits, the picker and the text menu exist, prefix followed by one of their keys does nothing."
- [ ] **Step 6: Commit and open PR 3** — `feat: forward keys and mouse while showing` (body: CAS-39, CAS-18 part). Before merging, rebase on main: if setup's PR 1 is on main, this PR lands last of the two, so it sets `InputSupport.current = .available` and renames `inputSwitchIsOff` to `inputSwitchIsOn` (expecting `.available`), test first, in a commit `feat: turn on input support`; if setup's PR 1 isn't on main, leave the switch: setup's Task 1 flips it when it lands.

---

## PR 4 — `feat/slice2-acceptance` (CAS-39, CAS-29; CAS-5 observed)

### Task 15: End-to-end input

**Files:**
- Create: `Tests/CasementEndToEndTests/InputEndToEndTests.swift`
- Modify: `Tests/CasementEndToEndTests/EndToEndTests.swift` (rig: probe answer chosen per test; far-end `FakePermissions` as a parameter, default all granted; exposes `poster`)

The CLI against an `AppSession` over a real socket pair, as in slice 1; the terminal types Ghostty bytes from Task 2's fixtures, written as string literals each commented with its row (file and label); the far end posts to `FakePoster` with `FakeFocus` always focused.

- [ ] **Step 1: Write the tests** (`.timeLimit(.minutes(1))`; answer `kittyOK` unless stated; the 16 × 10 frame delivered and drawn first)
  - `kittyKeyReachesTheMac` — `"\u{1B}[97;;97u\u{1B}[97;1:3u"` → poster `[.key(PostedKey(keyCode: 0, text: "a", flags: [], stroke: .down)), .key(PostedKey(keyCode: 0, text: "", flags: [], stroke: .up))]`.
  - `cmdCReachesTheMac` — `"\u{1B}[57444;9u\u{1B}[99;9u\u{1B}[57444;1:3u\u{1B}[99;1:3u"` (row "cmd+c, cmd let go first") → `[down(8, "", [.command]), up(8, "", [])]`.
  - `clickReachesTheMac` — `"\u{1B}[<0;400;250M\u{1B}[<0;400;250m"` → `[move at (770, 500), down left at (770, 500) count 1, up left at (770, 500) count 1]`.
  - `legacyTerminalTypes` (slice 1's `ok`) — `"q"` → `[down(0x0C, "q"), up(0x0C, "")]`; `"\u{1D}q"` → `.success`, nothing more posted.
  - `prefixQuitStopsSharing` — `"\u{1B}[93;5u\u{1B}[113;;113u"` → `.success`; capture stopped; registry empty; terminal's last write `disableInput(kitty) + FrameDrawing.endSession`.
  - `heldKeyReleasedOnDrop` — `"\u{1B}[97;;97u"` only, then `terminal.endInput()` → poster's last is `up(0)`.
  - `noAccessibilityKeepsShowing` — far end `FakePermissions(accessibility: .denied)`: `"\u{1B}[97;;97u"` → the next title row is `TerminalControl.titleRow(SessionReplies.accessibilityMissing.message, columns: 80)` (`@testable import CasementAppCore` for the constant, never its text); the far end's log holds `.permissionMissing(.accessibility)`; poster empty; a later frame is drawn; `"\u{1B}[93;5u\u{1B}[113;;113u"` (prefix and `q` in Kitty mode) → `.success`.
- [ ] **Step 2: Run** — focused run `--filter CasementEndToEndTests` → pass (a failure is a bug in Tasks 1–14: fix it there, test first).
- [ ] **Step 3: Commit** — `test: send input end to end`

### Task 16: Acceptance (owner, at the Mac and remote)

**Files:**
- Modify: `docs/spikes/input-bytes.md` — section "Live checks" (check | expected | result | who), and "Locked screen (E02-01, observed only)".

**Part A — controller, on the Mac**
- [ ] `python3 -I scripts/build_app.py --configuration release --install`; `codesign` checks as in slice 1 Task 23 Part A; no entitlements.
- [ ] Before the grant (`tccutil reset Accessibility org.vinnyt.casement` if it was granted), over `ssh localhost`, `casement show TextEdit`: the window draws; typing gives the title-row refusal, which names Accessibility; viewing continues. Where this build has the setup window, the refusal also brings it up at the Mac without taking focus, and the menu's permissions line shows `Input ✗`; without it, the menu shows no Accessibility mark yet. Then `Ctrl-] q` restores the terminal (afterwards clicking in it prints nothing, typing works, the cursor shows).

**Part B — owner**
1. At the Mac, grant Accessibility: through Casement's setup window if this build has it (its Accessibility step ticks off, and the menu's permissions line changes from `Input ✗` to `Input ✓`), otherwise in System Settings › Privacy & Security › Accessibility (add or turn on Casement). Over SSH, typing in a show now reaches the window without a reopen.
2. From a second Mac (Ghostty), `ssh` in and `casement show TextEdit` on a new document: type `hello`, Return, Backspace, arrows, Shift letters, Opt-E then E (é). Report the echo delay.
3. Click to place the cursor; double-click selects a word; drag selects; right-click shows the context menu in the pane; in Safari scroll a long page with the wheel or trackpad, both directions and sideways. Report scroll speed and direction.
4. Cmd-S (save sheet in the pane, Esc closes it), Cmd-B; `Ctrl-] a` selects all, `Ctrl-] z` undoes; `Ctrl-] Ctrl-]` reaches the app as Ctrl-]; Cmd-click a link in Safari opens it in a new tab.
5. Opt-Left / Opt-Right move by word; Cmd-Left / Cmd-Right to line start and end.
6. In a second SSH window `open -a Calculator` (it covers TextEdit), then type in the pane → TextEdit comes forward and gets the keys.
7. With two TextEdit windows, show one; `Ctrl-] n` opens a third; keep typing → the shown window gets the keys.
8. Set TextEdit to prefer tabs (System Settings › Desktop & Dock › Prefer tabs when opening documents: Always) and show a document; Cmd-N from the terminal (`Ctrl-] n`) opens a new tab in the same window frame; keep typing → the keys reach the shown document, never the new tab (it is raised back or the keys are dropped).
9. A Safari login page: type into the password field. Report whether the characters arrive (Secure Event Input).
10. Show Terminal.app running `sleep 100`; Ctrl-C in the pane stops it.
11. Hold a key, and separately hold a drag, then drop SSH (`~.`). Reconnect, show TextEdit: no key or button is stuck (typing is normal, no selection follows the pointer).
12. Text that doesn't come from a single key, in the client's Ghostty (Kitty mode): an input method (for example Japanese romaji), the emoji picker (Ctrl-Cmd-Space) and dictation. Report whether it reaches TextEdit. If it arrives as raw taps it is dropped (Task 13); note that, since the fix would be narrowing the drop rule to ASCII, Ctrl and Alt taps.
13. Shift-click in TextEdit extends the selection. Report whether Ghostty reports it at all (the captures had none).
14. Cmd-Backspace in TextEdit deletes to the start of the line. If Ghostty's default sends it as a `text:` keybind (Ctrl-U), the CLI drops it in Kitty mode: report what happens.
15. Optional, only if someone can unlock the Mac afterwards: lock it (Ctrl-Cmd-Q at the Mac), then type and click in a running show. Report what happens.
16. Set a harmless hot corner at the Mac (Quick Note or Desktop) and, in a show, drag from inside the pane out past each of its edges and corners: the hot corner never fires.
17. An app-modal dialog (an `NSAlert`) of the shown app: note whether keys and clicks reach it, and whether input to the window behind it is dropped or lost.
18. Arrows in Terminal.app (the shell's line editing and `vim`) and in an editor: note whether they move the cursor as typed at the Mac, or need the numeric-pad or function flags (deferred M-5).
19. A drag in a drawing app (Preview's markup or a paint app): note whether the stroke follows the pointer, or the app reads the mouse delta fields Casement doesn't set.
20. With a key held, revoke Accessibility at the Mac, then release the key and type: note whether the refusal-time ups reach the system (after re-granting, no key is stuck).
21. Hold A (a real A, key code 0) and type text with no key code at once (the emoji picker or an input method): note whether the system releases A early.
22. Send back: both macOS versions, the Mac's keyboard layout (the blocked lock and log-out shortcuts assume US key positions), Ghostty version, network, each check's result, screenshots of anything odd, and any shown window, in any check or app, whose keys or clicks were dropped while it was in front. Likely causes: its window-server name and its Accessibility title differ, or its title changes often (Terminal's, while a command runs), so the focus check's title match fails.

**Part C — controller**
- [ ] Record the results in `docs/spikes/input-bytes.md`; failures become follow-up issues (scroll speed or signs, origin of pixel coordinates, AX activation, Secure Event Input).
- [ ] **Commit and open PR 4** — `docs: record slice 2 acceptance`. The body references CAS-39 and CAS-29 (acceptance) and CAS-5 (observed only), and summarises each check.
