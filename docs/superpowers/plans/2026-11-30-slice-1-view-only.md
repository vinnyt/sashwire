# Slice 1: one window, view-only — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** From an SSH session on the Mac, `casement list` prints the on-screen windows and `casement show <app name | window id>` draws one live window in a Kitty-graphics terminal, view-only, until `q`, Ctrl-C or the session drops.

**Architecture:** A signed menu bar app (`Casement.app`) owns ScreenCaptureKit and a 0600 Unix socket. The two ends check each other: the app checks every peer (UID, CLI code signature, SSH ancestry) before answering, and the CLI checks that the listener is Casement.app (UID, app code signature). The app streams raw BGRA frames, newest only. The CLI (`Contents/Helpers/casement`) resolves the target, probes for Kitty graphics, then redraws each whole frame as one zlib-compressed Kitty image under a one-row title. Logic lives in gated modules (CasementCore, CasementCLI, CasementPOSIX, CasementCodeSign, CasementAppCore) tested against fakes or real kernel objects; CasementMac, CasementApp and `casement` only translate calls.

**Tech Stack:** Swift 6.2 tools, Swift 6 mode, Swift Testing; Foundation, Compression (`OutputFilter`/`InputFilter`), Darwin (sockets, termios, sysctl, libproc, libbsm), Security, ScreenCaptureKit, AppKit, os; Python 3 (`plistlib`, `unittest`) for `scripts/build_app.py`; `codesign`, `security`.

**Spec:** `docs/superpowers/specs/2026-11-30-casement-design.md` at commit `9ecb613` (branch `docs/iterm2-research`, which adds "Build order"; merge it first). Sections: Architecture, Casement.app, `casement` CLI, Protocol, Security, Engineering practices, Testing, Build order step 1. Builds on, and does not redefine: `docs/superpowers/plans/2026-11-30-e03-text-and-wire.md` (`TerminalText.fitted`, `Message`, `MessageType`, `WireEncoder`, `WireDecoder`, `WireError`, `WireLimits` incl. `clampedForWire(_:)`, `Hello`, `Frame` and `PixelRect` with public memberwise inits, `PaneSize`, `AppEntry`, `WindowEntry`, `ErrorReply`, `ErrorCode`, `Permission`, `RemoteViewing`) and `docs/superpowers/plans/2026-11-30-e03-layout-and-mapping.md` (`PaneLayout`, `PaneID`, `TerminalSize`, `PaneFrame`, `CellRect`, `PixelBox`, `PaneLimits`, `Point`, `Size`, `Rect`, `CoordinateMapping.letterbox`). Kitty graphics protocol: <https://sw.kovidgoyal.net/kitty/graphics-protocol/>.

**Depends on:** Task 0 needs only the existing `casement` target. Tasks 1–2 are independent of the wire-protocol branch (Task 2 needs `TerminalText`, E03-08) and start first. Tasks 3–23 need the wire-protocol branch (E03-01, Tasks 5–6 of the text-and-wire plan) merged; Task 5 and later also need E03-05 (pane layout) and E03-07 (coordinate mapping).

## Global Constraints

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
- Conventional Commits ≤ 50 characters, signed. Six pull requests, each green under `scripts/test.sh`: PR 0 `feat/app-shell` (Task 0), PR 1 `feat/slice1-encoding` (Tasks 1–2), PR 2 `feat/slice1-core-cli` (Tasks 3–6), PR 3 `feat/slice1-posix` (Tasks 7–11), PR 4 `feat/slice1-app` (Tasks 12–17), PR 5 `feat/slice1-cli` (Tasks 18–23).

## Review Focus

1. **A CLI disconnects while the app is writing a frame.** Default SIGPIPE would kill Casement.app and every other session. Expected: the write throws `EPIPE` and only that session ends (Task 7 and Task 9 `writeAfterPeerClosedThrowsEPIPE` for pair, accepted and connected sockets; Task 14 `sendFailureEndsOnlyThatSession`).
2. **The SSH connection drops mid-show** (SIGHUP, stdin EOF, terminal writes fail with EIO). Expected: the CLI exits without hanging, tries to restore the terminal exactly once, and the app stops capture as soon as the socket closes (Task 20 `exitPaths`, Task 21 `writeFailureOnFrame`, Task 14 `disconnectStopsCapture`).
3. **ScreenCaptureKit pixel buffers have padded rows** (`bytesPerRow > width × 4`) or extra trailing bytes. Expected: a straight image, never a shear (Task 1 `dropsRowPadding`, Task 13 `trimsExtraBytes`).
4. **The terminal sends bytes the CLI didn't ask for**: late graphics replies, arrow keys, Option-as-Alt `ESC _` / `ESC P` that open a sequence, an oversized APC containing `q`, a lone Esc. Expected: only `q` or Ctrl-C quits, Ctrl-C always gets through, nothing is echoed (Task 2 `ctrlCAbortsSequence`, `oversizeAPCDiscarded`; Task 21 `strayRepliesDoNotQuit`).
5. **The shared window is on a secondary display**, left of or above the main one (negative origin), or straddling two, or moves. Expected: the crop follows that window (Task 12 `configurationOnLeftDisplay`, `straddlingPicksLargerOverlap`; Task 13 tracking tests; Task 23 live check).

---

## Decisions (settled here)

- **Wire addition:** Task 3 adds `MessageType.clientInfo = 0x0F` with `ClientInfo { sshClient: String? }` (JSON body), sent by the CLI before `show`. Display label for the menu only, never a security check. No protocol-version bump: nothing has shipped.
- **Handshake order:** the app gathers peer facts, sends its `hello`, and if denied sends `.error(ErrorReply(code: .notAllowed, message: denial.message))` and closes without reading. The CLI verifies the listener before sending anything, then sends its `hello`; if a send fails it still reads what the app already sent, so a denial reason is never lost to `EPIPE`.
- **Socket claim:** on a live listener at the socket path, the app reads its credentials and signature: another Casement.app → this copy quits quietly; anything else → the app logs it, shows "Another program holds Casement's socket" in its menu, and doesn't serve.
- **Capture configuration:** one pure function, `CaptureGeometry.configuration`, picks the display with the largest overlap, crops to the visible part of the window, and scales the crop's pixels down (never up) to fit the pane, to 8192 per side, and to the 64 MiB frame limit allowing 64 bytes of row padding. It runs at start, on pane resize and on every tracking tick.
- **Window tracking:** a display capture filtered to an app doesn't stop when the window closes, so `CaptureTracker` (CasementAppCore) polls the window once a second: gone → "The window was closed."; on another display → share ends; moved or resized → reconfigure.
- **Placement:** single pane from `PaneLayout(pane: PaneID(1))`; picture = `CoordinateMapping.letterbox` of the frame in `contentPixels`; `columns = (width / cellWidth).rounded()`, `rows = (height / cellHeight).rounded()`, clamped to `1…content`; centred with integer division. Image id 1, placement id 1. A terminal too small for a usable pane at start is an error; shrinking later just pauses drawing.
- **Detection:** one write of the `a=q` query + (`CSI 16 t` only when `TIOCGWINSZ` reports 0 pixels) + DA1. Supported only if a graphics reply for id 31 with message `OK` (extra keys allowed) arrives before a DA1 answer (`CSI ? … c`; `CSI > … c` doesn't count). 2 s timeout counts as unsupported. Ctrl-C during detection quits.
- **Target:** one argument of 1–10 ASCII digits that fits `UInt32` is a window id; otherwise the arguments joined by single spaces are an app name, matched case-insensitively and exactly; its first window in catalog order is shown.
- **Catalog:** on-screen windows only, layer 0, finite sides ≥ 40 points, own bundle excluded, at most `WireLimits.maxListWindows` windows, strings clamped for the wire, apps sorted by name case-insensitively (ties by pid), windows in catalog order. `WindowEntry` width and height are points. `show` looks windows up through the same filter.
- **`casement list` output:** `<id>\t<app ≤ 40 cells>\t<title ≤ 80 cells>\n` per window, empty title `(untitled)`; no windows → no output, exit 0.
- **Exit codes:** `q` or Ctrl-C → 0; every other end of `show` and every failure → 1; bad usage → 64.
- **`.status` is not sent** in this slice; state reaches the CLI as `ErrorReply`. Requests this slice doesn't serve (`launch`, `input`, `menuRequest`, `menuPress`) get `ErrorReply(code: .unsupported, message: "This version of Casement.app can't do that yet.")` and the session continues; app-to-CLI message types sent by a CLI end the session as a protocol error.
- **Starting the app:** the CLI resolves its own symlinks; inside `…/Casement.app/Contents/Helpers/casement` it runs `/usr/bin/open <that Casement.app>` first, then `/usr/bin/open -b org.vinnyt.casement`; elsewhere only the latter. Then it retries for up to 5 s.
- **I/O shape:** every socket gets `SO_NOSIGPIPE`; reads and writes run on separate serial queues so a pending read never blocks a write; `close()` shuts the socket down at once and closes the descriptor only after both queues drain; queued work after close fails with `EBADF`.

## Controller rulings (2026-11-30)

1. **SSH ancestry by path and uid**, not name (Tasks 3, 8, 17, 23).
2. **`clientInfo = 0x0F`**, no version bump; `WireConstantsTests` changes deliberately in Task 3. Display label only.
3. **"Allow remote viewing" toggle waits for slice 2**; the `SharingSettings` seam stays with a constant `.allowed`. Quit in the menu is slice 1's stop control.
4. **Dev builds use `--timestamp=none`** (offline rebuilds must work); `--options runtime` stays. Release builds (E07-02) use `--timestamp`.
5. **Flicker fallback:** if Task 23 sees flicker, Task 21 Step 6 alternates two image ids.
6. **Deferred, confirmed:** login item, display-sleep assertion, Spaces/Dock handling, Sparkle, "Install Command-Line Tool…".
7. **`ErrorCode.unsupported`** added in Task 3.
8. **Review accepted in full:** C1, I1–I13 and M1–M27 as proposed, with their tests. I1: the CLI checks the server, and the app's bind probe fails loudly on a non-Casement listener; the shared Security wrapper is its own gated module, CasementCodeSign. M16: launch from the CLI's own bundle first. M22: the `CVPixelBuffer` copy is a documented exception in the spec.
9. **Task splits accepted;** tasks renumbered 0–23 in six PRs.
10. **Task 0** ships the bundle script and a minimal signed app first, so the owner can grant Screen Recording at the Mac today and test remotely later.
11. **Task 23** is run by the owner from a second Mac over a real network, after the controller's local checks.

## Kitty graphics keys used (quoted from the spec)

- Form: "`<ESC>_G<control data>;<payload><ESC>\`".
- `a=T` "transmit data and display image"; `a=q` "query terminal"; `a=d` "delete image". `a=p` is not used.
- `f=32` "indicates 32-bit RGBA data"; `s`, `v` give width and height in pixels.
- `o=z`: "only RFC 1950 ZLIB based deflate compression is supported, which is specified using `o=z`" — hence the 2-byte header and Adler-32 trailer around raw DEFLATE.
- `i`: "an arbitrary positive integer up to 4294967295 … it must not be zero"; `p`: placement id "between 1 and 4294967295". "When re-transmitting image data for a specific id, the existing image and all its placements must be deleted."
- `c`, `r`: "the number of columns and … rows" to display the image in. `C=1`: "not move the cursor at all when placing the image".
- `q`: "Set it to 1 to suppress OK responses and to 2 to suppress failure responses." Every command carries `q=2`; the parser still discards any reply that arrives.
- Chunking: "chunks no larger than 4096 bytes"; `m` "must have the value 1 for all but the last chunk, where it must be 0"; "Subsequent chunks must have only the m and optionally q keys."
- `d=I`: delete "all images with the specified id"; uppercase variants "delete the image data as well".
- Detection: "send the above query action followed by a request for the primary device attributes … If you get back a response to the device attributes query without a response to the graphics query, it does not." Query: `<ESC>_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA<ESC>\<ESC>[c`. Reply: `<ESC>_Gi=<id>;OK<ESC>\`.

## Not in this slice

Input injection, splits, picker, `launch`, resizing the real window, tile diffing and adaptive rate, `.status`, XTVERSION, config file, notarization, universal binaries, the persisted "Allow remote viewing" toggle, login item, display-sleep assertion, windows on other Spaces or in the Dock, Sparkle, "Install Command-Line Tool…". E02-06 checks that need clicking on the Mac (menus, sheets, popovers) wait for input (slice 2) or someone at the Mac.

## File structure

```
Package.swift                 + CasementApp (Task 0), CasementPOSIX, CasementCodeSign, CasementAppCore,
                                CasementMac, CasementTestSupport, CasementEndToEndTests (+ test targets)
scripts/build_app.py, test_build_app.py   build, sign, install Casement.app (Task 0)
scripts/test.sh, docs/TESTING.md, docs/RELEASING.md   ungated list, dev builds, contributors
docs/spikes/app-filtered-capture.md, ssh-launch.md     Task 23 results
Sources/CasementCore/   Kitty/ (Zlib, PixelConversion, KittyGraphics)  Terminal/ (TerminalControl,
                        TerminalReplyParser)  Security/ (CodeRequirements, PeerPolicy, ServerPolicy)
                        Wire/ClientInfo.swift (+ dispatch)
Sources/CasementCLI/    CLICommand, CLIRunner, CLIFailure, ListText, TargetResolver, ShowGeometry,
                        FrameDrawing, KittyProbe, ShowInbox, Seams, LaunchPlan, Connector, AppLink,
                        ListFlow, ShowFlow (+Detection, +Cleanup, +Loop)
Sources/CasementPOSIX/  SystemCall, FileDescriptorStream, UnixSocket, MessageSocket, PeerCredentials,
                        ProcessAncestry, SocketLocation, SocketDirectory, UnixListener, RawMode,
                        WindowSize, SignalWatcher
Sources/CasementCodeSign/CodeSignature.swift
Sources/CasementAppCore/ CatalogFilter, CaptureGeometry, CaptureErrors, MenuText, SessionEvent,
                        ShareRegistry, FrameAssembler, CaptureTracker, Seams, SessionReplies,
                        AppSession, AppServer
Sources/CasementMac/    ScreenCaptureCatalog, SCWindowReader, ScreenCaptureService,
                        ScreenRecordingPermission, MacPeerVerifier, SocketConnection, UnixSocketBinder,
                        OSLogSessionLog, FixedSharingSettings, ClockSleeper, StatusMenu
Sources/CasementApp/    main.swift, AppDelegate.swift
Sources/casement/       main.swift (modified), Adapters.swift
Tests/<Module>Tests/<Type>Tests.swift; Tests/CasementTestSupport/ (all fakes, PairTransport)
```

---

## PR 0 — `feat/app-shell`

### Task 0: App shell and bundle script

**Files:**
- Create: `scripts/build_app.py`, `scripts/test_build_app.py`, `Sources/CasementApp/main.swift`, `Sources/CasementApp/AppDelegate.swift`
- Modify: `Package.swift` — `.executableTarget(name: "CasementApp", swiftSettings: strictSettings, plugins: lintPlugins)`, product `.executable(name: "CasementApp", targets: ["CasementApp"])`; `scripts/test.sh` — `UNGATED_MODULES="casement CasementApp"` with the comment "Entry points and thin macOS adapters: no logic (docs/TESTING.md)."; `docs/TESTING.md` — replace "Only the thin `casement` entry point is exempt…" with "Exempt from the coverage gate: the entry points `casement` and `CasementApp`, and later `CasementMac`, which only translate calls to macOS APIs. They hold no logic: anything that decides lives in a gated module."; `docs/RELEASING.md` — new section "Dev builds": `scripts/build_app.py [--configuration debug|release] [--install]`, signed with the Developer ID identity but not timestamped, `--install` puts the app in `~/Applications`, the Screen Recording grant survives rebuilds; contributors sign with their own Developer ID and change `TEAM_ID` in `build_app.py` and `CodeRequirements.teamID` (Task 3), which a test keeps equal.

**Interfaces:**
- Produces: `scripts/build_app.py [--configuration debug|release] [--output DIR] [--install]` → `DIR/Casement.app` (defaults `debug`, `build`). Functions: `read_release(swift_source) -> str`; `bundle_version(release) -> str`; `info_plist(version) -> dict`; `find_identity(security_output) -> str` (SHA-1 hex); `clean_env(environ) -> dict`; `build(run, root, configuration) -> Path` (bin dir); `assemble(bin_dir, out_dir, version) -> Path`; `sign(run, app, identity) -> None`; `install(run, app, home) -> Path`; `main(argv, run=subprocess.run, environ=os.environ) -> int`. Constants: `APP_ID = "org.vinnyt.casement"`, `CLI_ID = "org.vinnyt.casement.cli"`, `TEAM_ID = "6M4Q9X8ZTT"`, `CLI_REQUIREMENT`, `APP_REQUIREMENT` (the two requirement strings in Global Constraints).
- `CasementApp` (ungated, wiring only): accessory app; status item titled "Casement"; menu: one disabled item "Screen Recording: allowed" or "Screen Recording: needs approval" (re-read from `CGPreflightScreenCaptureAccess()` each time the menu opens), separator, "Quit Casement" (⌘Q). On launch, if `CGPreflightScreenCaptureAccess()` is false, call `CGRequestScreenCaptureAccess()`. Nothing else.

- [ ] **Step 1: Write the failing tests** (`unittest`; `FakeRunner` records `(cmd, env)` and returns canned `CompletedProcess` per command; temp dirs)
- `test_read_release` — `'public static let release = "0.1.0-dev"'` → `"0.1.0-dev"`; `test_bundle_version` — `"0.1.0-dev"` → `"0.1.0"`, `"1.2.3"` → `"1.2.3"`.
- `test_info_plist_exact` — `{"CFBundleIdentifier": "org.vinnyt.casement", "CFBundleName": "Casement", "CFBundleExecutable": "Casement", "CFBundlePackageType": "APPL", "CFBundleInfoDictionaryVersion": "6.0", "CFBundleShortVersionString": "0.1.0", "CFBundleVersion": "0.1.0", "LSMinimumSystemVersion": "15.0", "LSUIElement": True}`.
- `test_find_identity` — lines `"Apple Development: Example (ABCDE12345)"` and `"Developer ID Application: Example (6M4Q9X8ZTT)"` → the second hash; none or two matches → `BuildError` naming `6M4Q9X8ZTT`.
- `test_build_commands` (debug and release) — `["swift", "build", "-c", C, "--product", "casement"]`, `[…, "--product", "CasementApp"]`, `["swift", "build", "-c", C, "--show-bin-path"]`.
- `test_subprocess_env_is_scrubbed` — environ with `GITHUB_TOKEN` → every recorded env's keys ⊆ `{"HOME", "PATH", "TMPDIR", "LANG", "DEVELOPER_DIR"}`.
- `test_bundle_layout` — `Contents/MacOS/Casement` (from `CasementApp`) and `Contents/Helpers/casement`, both executable; `Contents/Info.plist` loads to `info_plist(...)`; `test_rebuild_removes_stale_files`.
- `test_sign_commands_exact` — in order: `["codesign", "--force", "--options", "runtime", "--timestamp=none", "--identifier", "org.vinnyt.casement.cli", "--sign", H, "<app>/Contents/Helpers/casement"]`; `["codesign", "--force", "--options", "runtime", "--timestamp=none", "--sign", H, "<app>"]`; `["codesign", "--verify", "--strict", "--verbose=2", "<app>"]`; `["codesign", "--verify", "--strict", f"-R={CLI_REQUIREMENT}", "<app>/Contents/Helpers/casement"]`; `["codesign", "--verify", "--strict", f"-R={APP_REQUIREMENT}", "<app>"]`.
- `test_dev_signing_flags` — debug and release: every signing command contains `--timestamp=none`; none contains a bare `--timestamp`, `--entitlements`, `--preserve-metadata` or `--deep`.
- `test_install_commands` — `["pkill", "-x", "Casement"]` (non-zero exit tolerated), old `<home>/Applications/Casement.app` removed, `["ditto", "<app>", "<home>/Applications/Casement.app"]`, `["codesign", "--verify", "--strict", "<home>/Applications/Casement.app"]`, `["open", "<home>/Applications/Casement.app"]`; returns that path.
- `test_main_fails_cleanly` — `CalledProcessError` on `codesign` → `main` returns 1 and writes one line naming the step to stderr.

- [ ] **Step 2: Run to verify failure** — `python3 -I -m unittest discover -s scripts -p test_build_app.py` → `ModuleNotFoundError: No module named 'build_app'`.
- [ ] **Step 3: Implement** the script (every `run` call: `env=clean_env(environ)`, `check=True` except `pkill`, `capture_output=True`, `text=True`, a timeout; identity from `security find-identity -v -p codesigning`; `plistlib.dump(..., fmt=FMT_XML)`; host architecture only) and the app shell.
- [ ] **Step 4: Run to verify pass** — the Step 2 command, then `swift build` and `scripts/test.sh` → green.
- [ ] **Step 5: Verify the bundle** — `python3 -I scripts/build_app.py`; `codesign -dv --verbose=4 build/Casement.app` shows `Identifier=org.vinnyt.casement`, `TeamIdentifier=6M4Q9X8ZTT`, `flags=0x10000(runtime)`; the helper shows `Identifier=org.vinnyt.casement.cli`; `codesign -d --entitlements - build/Casement.app` and the same for `Contents/Helpers/casement` print no entitlements.
- [ ] **Step 6: [owner at the Mac, today] Grant Screen Recording** — `python3 -I scripts/build_app.py --install` → "Casement" appears in the menu bar and macOS asks for Screen Recording; allow it in System Settings › Privacy & Security › Screen & System Audio Recording; `open ~/Applications/Casement.app` again; the menu shows "Screen Recording: allowed".
- [ ] **Step 7: Commit and open PR 0** — `feat: add app shell and bundle script`.

---

## PR 1 — `feat/slice1-encoding`

### Task 1: Kitty image encoding

**Files:**
- Create: `Sources/CasementCore/Kitty/Zlib.swift`, `PixelConversion.swift`, `KittyGraphics.swift`
- Test: `Tests/CasementCoreTests/Kitty/ZlibTests.swift`, `PixelConversionTests.swift`, `KittyGraphicsTests.swift`

**Interfaces:**
- Consumes: nothing outside this plan.
- Produces (`public`, documented):
  - `enum Zlib { static let header: [UInt8] /* [0x78, 0x9C] */; static func compress(_ data: Data) throws(KittyEncodingError) -> Data; static func adler32(_ data: Data) -> UInt32 }`; `enum KittyEncodingError: Error, Equatable, Sendable { case compressionFailed }`
  - `enum PixelConversion { static func rgba(fromBGRA pixels: Data, width: Int, height: Int, bytesPerRow: Int) -> Data? }` — tightly packed RGBA; `nil` if `width` or `height` ≤ 0, `bytesPerRow < width × 4`, or `pixels.count < height × bytesPerRow`.
  - `struct KittyImage: Equatable, Sendable { imageID: UInt32; placementID: UInt32; pixelWidth: Int; pixelHeight: Int; columns: Int; rows: Int; payload: Data /* zlib RGBA */ }` + public memberwise init
  - `enum KittyGraphics { static let chunkSize = 4096; static let probeImageID: UInt32 = 31; static let query: String; static func transmitAndPlace(_ image: KittyImage) -> Data; static func delete(imageID: UInt32) -> String }`

- [ ] **Step 1: Write the failing tests**

```swift
@Test("Adler-32 matches reference values", arguments: [
    ("", 0x0000_0001), ("a", 0x0062_0062), ("abc", 0x024D_0127), ("Wikipedia", 0x11E6_0398),
] as [(String, UInt32)])
func adler32Vectors(text: String, expected: UInt32) {
    #expect(Zlib.adler32(Data(text.utf8)) == expected)
}

@Test("output is RFC 1950: header, DEFLATE, big-endian Adler-32")
func wrapsDeflate() throws {
    let out = try Zlib.compress(Data("Wikipedia".utf8))
    #expect(Array(out.prefix(2)) == [0x78, 0x9C])
    #expect(Array(out.suffix(4)) == [0x11, 0xE6, 0x03, 0x98])
}
```
- `adler32LongInput` — 1 MiB of `0xFF` → `0x8E88_EF11`; `headerIsValid` — `(0x78 << 8 | 0x9C) % 31 == 0`.
- `roundTrips` (empty, `"Wikipedia"`, 1 MiB of `UInt8(i % 251)`) — helper `inflateZlib(_:)` drops 2 header and 4 trailer bytes and inflates with `InputFilter(.decompress, using: .zlib)`; equals input; trailer equals `adler32(input)` big-endian.
- `helperInflatesReferenceStream` — `inflateZlib` of hex `789c0bcfccce2c484dc94c040011e60398` (Python `zlib.compress(b"Wikipedia", 6)`) is `"Wikipedia"`.
- `swapsRedAndBlue` — `rgba(fromBGRA: Data([1, 2, 3, 4]), width: 1, height: 1, bytesPerRow: 4)` → `[3, 2, 1, 4]`.
- `dropsRowPadding` — width 2, height 2, bytesPerRow 12, rows `[1,2,3,4, 5,6,7,8, 0xEE×4]`, `[9,10,11,12, 13,14,15,16, 0xEE×4]` → `[3,2,1,4, 7,6,5,8, 11,10,9,12, 15,14,13,16]`.
- `rejectsInconsistentBuffers` (arguments): width 0; width −1; height 0; bytesPerRow 7 for width 2; one byte short → `nil`.
- `singleChunk` — `KittyImage(imageID: 1, placementID: 1, pixelWidth: 2, pixelHeight: 1, columns: 74, rows: 23, payload: Data(count: 3))` → `"\u{1B}_Ga=T,f=32,o=z,s=2,v=1,i=1,p=1,c=74,r=23,C=1,q=2,m=0;AAAA\u{1B}\\"`.
- `exactly4096IsOneChunk` (payload 3 072 bytes → one command, `m=0`); `splitsAt4096` (3 075 bytes → second command exactly `"\u{1B}_Gm=0,q=2;AAAA\u{1B}\\"`); `middleChunksCarryOnlyMAndQ` (6 147 bytes → second command `"\u{1B}_Gm=1,q=2;"` + 4 096 × `A` + `"\u{1B}\\"`).
- `deleteFreesData` — `"\u{1B}_Ga=d,d=I,i=1,q=2\u{1B}\\"`; `queryMatchesSpec` — `"\u{1B}_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA\u{1B}\\"`.

- [ ] **Step 2: Run to verify failure** — focused run `--filter "ZlibTests|PixelConversionTests|KittyGraphicsTests"` → "cannot find 'Zlib' in scope".
- [ ] **Step 3: Implement** — `compress`: `OutputFilter(.compress, using: .zlib)` (raw DEFLATE) between `header` and big-endian `adler32`. `adler32`: modulo 65 521, reduced every 5 552 bytes, no unsafe API. `transmitAndPlace`: base64 once, 4 096-character chunks; first chunk keys `a,f,o,s,v,i,p,c,r,C,q,m`, later chunks `m,q`.
- [ ] **Step 4: Run to verify pass.**
- [ ] **Step 5: Commit** — `feat: encode frames as Kitty images`

### Task 2: Terminal control and replies

**Files:**
- Create: `Sources/CasementCore/Terminal/TerminalControl.swift`, `TerminalReplyParser.swift`
- Test: `Tests/CasementCoreTests/Terminal/TerminalControlTests.swift`, `TerminalReplyParserTests.swift`

**Interfaces:**
- Consumes: `KittyGraphics.delete(imageID:)` (Task 1), `TerminalText.fitted(_:toCells:)`.
- Produces (`public`):
  - `enum TerminalControl { static let enterSession: String; static func leaveSession(imageID: UInt32) -> String; static func moveCursor(row: Int, column: Int) -> String /* 0-based in, CUP out, negatives → 0 */; static let clearScreen: String; static func titleRow(_ untrusted: String, columns: Int) -> String; static let deviceAttributesQuery: String; static let cellSizeQuery: String }`
  - `enum TerminalEvent: Equatable, Sendable { case byte(UInt8); case graphicsReply(imageID: UInt32, message: String); case deviceAttributes; case cellSize(width: Int, height: Int) }`
  - `struct TerminalReplyParser: Sendable { static let maxSequenceBytes = 256; init(); mutating func feed(_ bytes: Data) -> [TerminalEvent] }`; internal `pendingByteCount`.

- [ ] **Step 1: Write the failing tests**
- `TerminalControlTests`: `enterExact` — `"\u{1B}[?1049h\u{1B}[?25l\u{1B}[?7l"`; `leaveExact` — `leaveSession(imageID: 1) == "\u{1B}_Ga=d,d=I,i=1,q=2\u{1B}\\\u{1B}[?25h\u{1B}[?7h\u{1B}[?1049l"`; `moveCursorOneBased` — `(1, 3)` → `"\u{1B}[2;4H"`, `(-1, -5)` → `"\u{1B}[1;1H"`; `constants` — `"\u{1B}[2J"`, `"\u{1B}[c"`, `"\u{1B}[16t"`; `titleRowExact` — `titleRow("Safari — GitHub", columns: 80) == "\u{1B}[1;1H\u{1B}[2KSafari — GitHub"`; `hostileTitleInert` — `titleRow("x\u{1B}]52;c;ZXZpbA==\u{07}y\u{1B}[2J", columns: 80) == "\u{1B}[1;1H\u{1B}[2Kx]52;c;ZXZpbA==y[2J"`; `titleTruncated` — `("Groceries", 5)` → `"\u{1B}[1;1H\u{1B}[2KGroc…"`, `columns: 0` → `"\u{1B}[1;1H\u{1B}[2K"`.
- `TerminalReplyParserTests` (feed `Data(string.utf8)`):
  - `graphicsOK` — `"\u{1B}_Gi=31;OK\u{1B}\\"` → `[.graphicsReply(imageID: 31, message: "OK")]`; `graphicsReplyWithExtraKeys` — `"\u{1B}_Gi=31,p=1;OK\u{1B}\\"` and `"\u{1B}_Gp=1,i=31;OK\u{1B}\\"` → same event.
  - `graphicsError` — message `"ENOENT:no such image"`; `replyMessageKeepsPrintableASCII` — `"…;O\u{7}K…"` → `"OK"`; `badImageIDDiscarded` (`i=abc`, `i=0`, `i=99999999999`, no `i`) → `[]`.
  - `deviceAttributes` — `"\u{1B}[?62;22;52c"` → `[.deviceAttributes]`; `secondaryAttributesIgnored` — `"\u{1B}[>1;10;0c"` and `"\u{1B}[c"` → `[]`.
  - `cellSize` — `"\u{1B}[6;20;10t"` → `[.cellSize(width: 10, height: 20)]`; 0 or 5000 → `[]`.
  - `plainBytes` — `"q\u{3}"` → `[.byte(0x71), .byte(0x03)]`; `escThenLetter` — `"\u{1B}q"` → `[.byte(0x1B), .byte(0x71)]`.
  - `unknownCSIDiscarded` — `"\u{1B}[A\u{1B}[200~"` → `[]`; `oscAndDCSDiscarded` — `"\u{1B}]11;rgb:0/0/0\u{07}\u{1B}Pxyz\u{1B}\\x"` → `[.byte(0x78)]`; `oversizeAPCDiscarded` — `"\u{1B}_G" + 300 × "q" + "\u{1B}\\x"` → `[.byte(0x78)]`.
  - `ctrlCAbortsSequence` (arguments: `"\u{1B}_\u{3}"`, `"\u{1B}P" + 300 × "x" + "\u{3}"`, `"\u{1B}[12\u{3}"`, `"\u{1B}]0;t\u{3}"`) → `[.byte(0x03)]`; `canAndSubAbortSilently` — `"\u{1B}_Gi=31\u{18}q"` and `"\u{1B}[1\u{1A}q"` → `[.byte(0x71)]`.
  - `splitAnywhere` (every split of `"\u{1B}_Gi=31;OK\u{1B}\\\u{1B}[6;20;10t\u{1B}[?62c"`) → same as one feed; `randomBytesNeverOverflow` — seed `0xCA5E` (printed on failure), 64 KiB in chunks of 1–97: `pendingByteCount <= 256` after every feed.

- [ ] **Step 2: Run to verify failure** — focused run `--filter "TerminalControlTests|TerminalReplyParserTests"`.
- [ ] **Step 3: Implement** — `titleRow` = `moveCursor(row: 0, column: 0) + "\u{1B}[2K" + TerminalText.fitted(untrusted, toCells: max(columns, 0))`. Parser states: ground, escape, CSI, APC, string (OSC until BEL or ST; DCS until ST), discard-until-terminator past `maxSequenceBytes`. `0x03`, `0x18`, `0x1A` abort any open sequence; `0x03` is then emitted. DA1 needs the `?` private marker.
- [ ] **Step 4: Run to verify pass.**
- [ ] **Step 5: Commit and open PR 1** — `feat: add terminal control and reply parsing`

---

## PR 2 — `feat/slice1-core-cli`

### Task 3: Peer and server policies, wire additions, spec

**Files:**
- Create: `Sources/CasementCore/Security/CodeRequirements.swift`, `PeerPolicy.swift`, `ServerPolicy.swift`; `Sources/CasementCore/Wire/ClientInfo.swift`
- Modify: `Wire/MessageType.swift` (+ `clientInfo = 0x0F`), `Message.swift` (+ `.clientInfo(ClientInfo)`), `ControlPayloads.swift` (`ErrorCode` + `case unsupported`; `notAllowed` doc becomes "Refused: the connection failed Casement's checks, or remote viewing is off."), encoder/decoder dispatch and validation; `Tests/CasementCoreTests/Wire/WireConstantsTests.swift` (deliberate protocol change); `scripts/test_build_app.py` (+ `test_requirements_match_swift`); the spec, five edits:
  1. Wire-format block: add `0x0F clientInfo`.
  2. Security table, "Another program running as the owner…": replace "(2) it must be running inside an SSH session, i.e. descended from `sshd`'s session process. Release builds enforce both; debug builds accept the development identity and can skip the SSH check." with "(2) it must be running inside an SSH session: an ancestor process runs `/usr/libexec/sshd-session` or `/usr/sbin/sshd` as root, matched by executable path, never by name. Every build enforces both; there is no bypass (dev builds are signed with the release identity)."
  3. Security table, "Socket path hijack…": append "The CLI talks only to a listener with the owner's UID that satisfies Casement.app's code requirement; if another program holds the socket, the app says so in its menu and doesn't serve."
  4. "Remaining risk" paragraph, replaced with: "**Remaining risk (documented in SECURITY.md):** a program running as the owner can give itself SSH access without a password, by adding a key to `~/.ssh/authorized_keys` or a command to `~/.zshrc` or `~/.ssh/rc`, and then run `ssh localhost …/casement show <app>` under its own pty. Both checks pass: the CLI really is signed and really runs in an SSH session. The visible signs are the menu bar entry, which marks loopback sessions as `ssh 127.0.0.1 (this Mac)`, and macOS's screen-recording indicator. The `ssh …` label comes from `SSH_CONNECTION` as reported by the CLI; it is a display label, never a security check."
  5. "Other rules": after "Unsafe pointer code … stays inside small, separately tested modules." add "One exception: the capture adapter copies each frame out of its locked `CVPixelBuffer` with `Data(bytes:count:)`; everything after that copy is tested."
- Test: `Tests/CasementCoreTests/Security/PeerPolicyTests.swift`, `ServerPolicyTests.swift`, `Tests/CasementCoreTests/Wire/ClientInfoTests.swift`

**Interfaces:**
- Produces (`public`, `Equatable, Sendable`, documented):
  - `enum CodeRequirements { static let teamID = "6M4Q9X8ZTT"; static let appIdentifier = "org.vinnyt.casement"; static let cliIdentifier = "org.vinnyt.casement.cli"; static let cli: String; static let app: String /* each one raw-string literal #"…"# */ }`
  - `enum PeerSignature { case unsigned; case failsRequirement(teamID: String?, identifier: String?); case satisfiesRequirement }`
  - `struct PeerAncestor { path: String?; uid: UInt32 /* real uid */ }`; `struct PeerFacts { uid: UInt32; signature: PeerSignature; ancestors: [PeerAncestor] /* parent first */ }`
  - `enum PeerDenial { case otherUser(uid: UInt32), unsigned, wrongTeam(String?), wrongIdentifier(String?), invalidSignature, notInSSHSession, unverifiable; var message: String }`; `enum PeerVerdict { case allow, deny(PeerDenial) }`
  - `struct PeerPolicy { static let sshExecutablePaths: Set<String> = ["/usr/libexec/sshd-session", "/usr/sbin/sshd"]; static let sshUID: UInt32 = 0; let ownerUID: UInt32; init(ownerUID: UInt32); func evaluate(_ facts: PeerFacts) -> PeerVerdict }` — uid, then signature (against `CodeRequirements.cli`), then ancestry. `.unverifiable` is never returned by `evaluate`.
  - `struct ServerFacts { uid: UInt32; signature: PeerSignature /* against CodeRequirements.app */ }`; `enum ServerDenial { case otherUser(uid: UInt32), notCasement }`; `enum ServerVerdict { case trusted, untrusted(ServerDenial) }`; `struct ServerPolicy { let ownerUID: UInt32; init(ownerUID: UInt32); func evaluate(_ facts: ServerFacts?) -> ServerVerdict }`
  - `struct ClientInfo: Codable { sshClient: String?; init(sshClient: String?); init(sshConnection: String?) }` — first field of `SSH_CONNECTION`, kept if 1–64 characters from `[0-9A-Za-z.:%]`; display label only.
  - `ErrorCode.unsupported` (raw `"unsupported"`).

- [ ] **Step 1: Write the failing tests** — helper `ancestor(_ path: String?, _ uid: UInt32)`; `ssh = [ancestor("/bin/zsh", 501), ancestor("/usr/libexec/sshd-session", 501), ancestor("/usr/libexec/sshd-session", 0), ancestor("/usr/sbin/sshd", 0), ancestor("/sbin/launchd", 0)]`; `policy = PeerPolicy(ownerUID: 501)`.
- `allowsSignedCLIInSSH` → `.allow`; `allowsOlderSSHD` — `[ancestor("/bin/bash", 501), ancestor("/usr/sbin/sshd", 0), ancestor("/sbin/launchd", 0)]` → `.allow`.
- `deniesOtherUser` — uid 502 → `.deny(.otherUser(uid: 502))`; `uidCheckedFirst` — uid 502, `.unsigned`, `[]` → same.
- `deniesUnsigned`; `deniesWrongTeam` — `.failsRequirement(teamID: "ABCDE12345", identifier: "org.vinnyt.casement.cli")` → `.wrongTeam("ABCDE12345")`, ad hoc `(nil, "casement")` → `.wrongTeam(nil)`; `deniesWrongIdentifier` — `("6M4Q9X8ZTT", "org.vinnyt.casement")` → `.wrongIdentifier("org.vinnyt.casement")`; `deniesBrokenSignature` — right names, `.failsRequirement` → `.invalidSignature`.
- `deniesOutsideSSH` (arguments): login/Ghostty chain, tmux chain, `[]` → `.deny(.notInSSHSession)`.
- `deniesFakeSSHAncestor` (arguments; the only candidate between `ancestor("/bin/zsh", 501)` and `ancestor("/sbin/launchd", 0)`): `("/tmp/sshd-session", 501)`, `("/usr/libexec/sshd-session", 501)`, `("/usr/sbin/sshd", 501)`, `("/usr/local/sbin/sshd", 0)`, `("/usr/libexec/sshd-session/", 0)`, `(nil, 0)` → `.deny(.notInSSHSession)`.
- `requirementsExact` — `cli == #"anchor apple generic and certificate leaf[subject.OU] = "6M4Q9X8ZTT" and identifier "org.vinnyt.casement.cli""#`, `app == #"anchor apple generic and certificate leaf[subject.OU] = "6M4Q9X8ZTT" and identifier "org.vinnyt.casement""#`.
- `denialMessages` (arguments): `.otherUser` → `"Casement.app only accepts connections from its own user."`; signature denials → `"Casement.app only accepts the casement tool signed by its developer. Run Casement.app/Contents/Helpers/casement."`; `.notInSSHSession` → `"casement must run inside an SSH session to this Mac (not inside tmux or screen)."`; `.unverifiable` → `"Casement.app couldn't verify this connection. Try again."`
- `ServerPolicyTests`: `(501, .satisfiesRequirement)` → `.trusted`; uid 0 → `.untrusted(.otherUser(uid: 0))`; `.failsRequirement(…)`, `.unsigned`, `nil` → `.untrusted(.notCasement)`.
- `clientFromSSHConnection`: `"10.0.0.12 52144 10.0.0.2 22"` → `"10.0.0.12"`; `"::1 50000 ::1 22"` → `"::1"`; `"fe80::1%en0 1 2 3"` → `"fe80::1%en0"`; `nil`, `""`, `"\u{1B}[2J 1 2 3"`, 65 × `"1"` → `nil`.
- `clientInfoRoundTrips`; `oversizeClientRejected` (4 097 bytes → `.malformed(.clientInfo)` on encode and decode); `unsupportedRoundTrips`.
- `WireConstantsTests`: row `(.clientInfo, 0x0F)` in `typeCodes`; new `errorCodesAreFixed` — the eight raw strings `versionMismatch`, `notAllowed`, `permissionMissing`, `noSuchWindow`, `noSuchApp`, `malformed`, `internal`, `unsupported`.
- `test_requirements_match_swift` — `CLI_REQUIREMENT` and `APP_REQUIREMENT` in `build_app.py` appear verbatim in `CodeRequirements.swift`, and `TEAM_ID` equals its `teamID`.

- [ ] **Step 2: Run to verify failure** — focused run `--filter "PeerPolicyTests|ServerPolicyTests|ClientInfoTests|WireConstantsTests"`.
- [ ] **Step 3: Implement**; route `clientInfo` through the JSON payload path and validation.
- [ ] **Step 4: Run to verify pass**, then `scripts/test.sh`.
- [ ] **Step 5: Make the five spec edits and commit** — `feat: add peer and server policies` (body names the two protocol changes).

### Task 4: CLI commands, failures and list text

**Files:**
- Modify: `Sources/CasementCLI/CLICommand.swift`, `CLIRunner.swift`
- Create: `Sources/CasementCLI/CLIFailure.swift`, `ListText.swift`, `TargetResolver.swift`
- Test: matching `Tests/CasementCLITests/*Tests.swift`

**Interfaces:**
- Produces (`public`):
  - `CLICommand` + `case list`, `case show(ShowTarget)`, `case missingTarget`; `enum ShowTarget: Equatable, Sendable { case windowID(UInt32); case appName(String) }`
  - `enum CLIFailure: Error, Equatable, Sendable { case appNotRunning, launchFailed, untrustedServer, versionMismatch(ours: UInt16, peer: UInt16), server(ErrorReply), serverClosed, connectionLost, unexpectedReply, noTerminal, terminalTooSmall, noKittyGraphics, noCellSize, terminalLost, noSuchWindow(UInt32), noSuchApp(String); var message: String }` — printed `"casement: \(message)\n"`, exit `.failure`.
  - `enum ListText { static let appCells = 40; static let titleCells = 80; static let untitled = "(untitled)"; static func render(_ apps: [AppEntry]) -> String }`
  - `struct ResolvedWindow: Equatable, Sendable { app: AppEntry; window: WindowEntry; var title: String /* "App — Title", unsanitised */ }`; `enum TargetResolver { static func resolve(_ target: ShowTarget, in apps: [AppEntry]) -> Result<ResolvedWindow, CLIFailure> }`

- [ ] **Step 1: Write the failing tests** (`safari = AppEntry(pid: 100, bundleID: "com.apple.Safari", name: "Safari", windows: [WindowEntry(id: 42, title: "GitHub", width: 1440, height: 900)])`)
- `CLICommandTests`: `["list"]` → `.list`; `["show", "42"]` → `.show(.windowID(42))`; `["show", "Google", "Chrome"]` → `.show(.appName("Google Chrome"))`; `["show", "4294967296"]` → `.appName`; `["show"]` → `.missingTarget`; `["list", "x"]` → `.unknown("x")`.
- `CLIRunnerTests.showWithoutTargetIsUsage` → `.usage`, stderr `"casement: usage: casement show <app name | window id>\n"`. Until Tasks 19–20, `list` and `show` print `"casement: '<word>' isn't built yet\n"` with `.failure` (tested, then replaced).
- `CLIFailureTests.messages` (arguments), exact:
  - `.appNotRunning` → `"Casement.app isn't running and didn't start within 5 seconds. Open it on the Mac, then try again."`; `.launchFailed` → `"couldn't start Casement.app. Is it installed? Open it on the Mac, then try again."`
  - `.untrustedServer` → `"the program listening on Casement's socket isn't Casement.app. Quit it, then open Casement.app."`
  - `.versionMismatch(ours: 1, peer: 0)` → `"Casement.app is older than this casement (protocol 0 vs 1). Quit Casement.app and open it again."`; `(1, 2)` → `"this casement is older than Casement.app (protocol 1 vs 2). Use Casement.app/Contents/Helpers/casement or reinstall the command-line tool."`
  - `.server(ErrorReply(code: .notAllowed, message: "a\u{1B}[2Jb"))` → `"a[2Jb"` (fitted to 200 cells)
  - `.serverClosed` → `"Casement.app closed the connection."`; `.connectionLost` → `"lost the connection to Casement.app."`; `.unexpectedReply` → `"Casement.app sent an unexpected reply."`
  - `.noTerminal` → `"casement show needs a terminal."`; `.terminalTooSmall` → `"the terminal is too small. Make it at least 10 columns by 3 rows."`; `.noKittyGraphics` → `"this terminal doesn't support the Kitty graphics protocol. Use Ghostty, Kitty, WezTerm or iTerm2 3.7.9 or later."`; `.noCellSize` → `"couldn't read the terminal's cell size in pixels."`; `.terminalLost` → `"lost the terminal."`
  - `.noSuchWindow(99)` → `"no window with id 99 is on screen. Run 'casement list'."`; `.noSuchApp("No\u{1B}pe")` → `"no app named 'Nope' has a window on screen. Run 'casement list'."`
- `ListTextTests`: `[safari, notes(7, "Groceries")]` → `"42\tSafari\tGitHub\n7\tNotes\tGroceries\n"`; `[]` → `""`; empty title → `(untitled)`; `hostileTitles` — `"\u{1B}[2J\tx"` → `"42\tSafari\t[2J x\n"`; 100-character title → 79 characters + `"…"`.
- `TargetResolverTests`: `.windowID(42)` and `.appName("safari")` → Safari/42; `.windowID(99)` → `.failure(.noSuchWindow(99))`; `.appName("Nope")` → `.failure(.noSuchApp("Nope"))`; `title == "Safari — GitHub"`.

- [ ] **Step 2: Run to verify failure** — focused run `--filter "CLICommandTests|CLIRunnerTests|CLIFailureTests|ListTextTests|TargetResolverTests"`.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run to verify pass.**
- [ ] **Step 5: Commit** — `feat: add CLI commands, failures and list text`

### Task 5: Show geometry, drawing and probe

**Files:**
- Create: `Sources/CasementCLI/ShowGeometry.swift`, `FrameDrawing.swift`, `KittyProbe.swift`
- Test: matching tests

**Interfaces:**
- Consumes: Tasks 1–2; `PaneLayout`, `TerminalSize`, `PaneLimits`, `CoordinateMapping.letterbox`, `PaneSize`, `Frame`.
- Produces (`public`):
  - `struct CellSize: Equatable, Sendable { width: Int; height: Int }`; `struct Placement: Equatable, Sendable { column: Int; row: Int; columns: Int; rows: Int }` (0-based)
  - `enum ShowGeometry { static func cellSize(columns: Int, rows: Int, pixelWidth: Int, pixelHeight: Int) -> CellSize?; static func paneSize(windowID: UInt32, terminal: TerminalSize) -> PaneSize?; static func placement(frameWidth: Int, frameHeight: Int, terminal: TerminalSize) -> Placement? }`
  - `enum FrameDrawing { static let imageID: UInt32 = 1; static let placementID: UInt32 = 1; static func bytes(for frame: Frame, at placement: Placement) -> Data? }`
  - `enum CellSizeQuery: Sendable { case ask, skip }`; `enum ProbeResult: Equatable, Sendable { case supported(CellSize?); case unsupported }`; `struct KittyProbe: Sendable { static let timeout: Duration = .seconds(2); init(cellSize: CellSizeQuery); var query: String /* one write */; mutating func handle(_ event: TerminalEvent) -> ProbeResult? }`

- [ ] **Step 1: Write the failing tests** (`term = TerminalSize(columns: 80, rows: 24, cellWidth: 10, cellHeight: 20)`)
- `cellSize(80, 24, 800, 480) == CellSize(width: 10, height: 20)`; `(80, 24, 805, 487)` → same; `(80, 24, 0, 0)` and `(0, 24, 800, 480)` → `nil`.
- `paneSizeExcludesTitleRow` — `PaneSize(windowID: 42, pixelWidth: 800, pixelHeight: 460)`.
- `placementWide` — 16×10 → `Placement(column: 3, row: 1, columns: 74, rows: 23)`; `placementTall` — 500×1000 → `(28, 1, 23, 23)`; `placementExact` — 800×460 → `(0, 1, 80, 23)`; `placementNeverZero` — 10000×1 → `(0, 12, 80, 1)`.
- `unusableTerminal` — 8×2 → `paneSize` and `placement` `nil`; `degenerateFrame` (arguments: width 0, height 0, width −1) → `nil`.
- `drawsAtPlacement` — 16×10 frame (bytesPerRow 64) at `(3, 1, 74, 23)` → `Data("\u{1B}[2;4H".utf8) + KittyGraphics.transmitAndPlace(KittyImage(imageID: 1, placementID: 1, pixelWidth: 16, pixelHeight: 10, columns: 74, rows: 23, payload: try Zlib.compress(rgba)))` with `rgba = try #require(PixelConversion.rgba(fromBGRA: frame.pixels, width: 16, height: 10, bytesPerRow: 64))`; `badFrame` (bytesPerRow 3) → `nil`.
- `KittyProbe`: `query` for `.skip` == `KittyGraphics.query + "\u{1B}[c"`, for `.ask` == `KittyGraphics.query + "\u{1B}[16t\u{1B}[c"`; `[.graphicsReply(31, "OK"), .deviceAttributes]` → `.supported(nil)`; `[.deviceAttributes]` → `.unsupported`; error reply then DA1 → `.unsupported`; id 7 ignored; `[OK, .cellSize(10, 20), DA1]` → `.supported(CellSize(width: 10, height: 20))`; `.byte` → `nil`.

- [ ] **Step 2: Run to verify failure.**
- [ ] **Step 3: Implement** — `placement`: first frame of `PaneLayout(pane: PaneID(1)).frames(in:)`; `nil` unless `isUsable` and the frame is positive; letterbox, round, clamp, centre.
- [ ] **Step 4: Run to verify pass.**
- [ ] **Step 5: Commit** — `feat: add show geometry, drawing and probe`

### Task 6: Show inbox

**Files:**
- Create: `Sources/CasementCLI/ShowInbox.swift`; Test: `ShowInboxTests.swift`

**Interfaces:**
- Produces (`public`): `enum TerminalSignal: Equatable, Sendable { case terminate, resize }`; `enum ShowEvent: Equatable, Sendable { case input(Data), signal(TerminalSignal), frame(Frame), server(Message), serverClosed, linkFailed(CLIFailure), inputClosed, timeout }`; `actor ShowInbox { init(); func post(_ event: ShowEvent); func next() async -> ShowEvent?; func close(); private(set) var droppedFrames: Int }` — `.frame` replaces any pending frame; other events queue FIFO before the pending frame; one consumer; after `close()`, `next()` returns `nil`.

- [ ] **Step 1: Write the failing tests** (`.timeLimit(.minutes(1))`): `controlEventsFirst` — frame 1, frame 2, `.input("q")` → `.input`, then `.frame(2)`, `droppedFrames == 1`; `linkFailedIsControl` — frame, `.linkFailed(.connectionLost)` → `.linkFailed` first; `nextWaits`; `closeEndsWait`; `closeDiscardsPending`.
- [ ] **Step 2: Run to verify failure.**
- [ ] **Step 3: Implement** (`queue`, `pendingFrame`, one continuation).
- [ ] **Step 4: Run to verify pass**, then `scripts/test.sh`.
- [ ] **Step 5: Commit and open PR 2** — `feat: add show event inbox`

---

## PR 3 — `feat/slice1-posix`

### Task 7: Descriptor streams and message sockets

**Files:**
- Modify: `Package.swift` — `.target(name: "CasementPOSIX", dependencies: ["CasementCore"], swiftSettings: strictSettings, linkerSettings: [.linkedLibrary("bsm")], plugins: lintPlugins)`, `.testTarget(name: "CasementPOSIXTests", dependencies: ["CasementPOSIX", "CasementCore"], …)`
- Create: `Sources/CasementPOSIX/SystemCall.swift`, `FileDescriptorStream.swift`, `UnixSocket.swift`, `MessageSocket.swift`
- Test: matching tests (suite `.timeLimit(.minutes(1))`)

**Interfaces:**
- Produces (`public` unless noted):
  - `struct SystemError: Error, Equatable, Sendable { call: String; code: Int32 }`; internal `enum SystemCall { static func check(_ result: Int32, _ call: StaticString) throws(SystemError) -> Int32; static func retrying(_ call: StaticString, _ body: () -> Int) throws(SystemError) -> Int /* repeats while errno == EINTR */ }` — every syscall goes through these, and typed-error conversions live beside them.
  - `enum DescriptorOwnership: Sendable { case owned, borrowed }`; `final class FileDescriptorStream: Sendable { init(fileDescriptor: Int32, ownership: DescriptorOwnership); func read(upTo count: Int) async throws(SystemError) -> Data /* empty at EOF */; func write(_ segments: [Data]) async throws(SystemError) /* all segments in one write-queue block */; func chunks(maxLength: Int = 4096) -> AsyncThrowingStream<Data, any Error> /* finishes throwing a read that fails */; func close() }` — separate read and write queues; `close()` marks closed and shuts sockets down at once, then closes the descriptor after both queues drain.
  - `final class UnixSocket: Sendable { static func pair() throws(SystemError) -> (UnixSocket, UnixSocket); func read(upTo: Int) async throws(SystemError) -> Data; func write(_ segments: [Data]) async throws(SystemError); func close() }` — `SO_NOSIGPIPE` on every socket.
  - `actor MessageSocket { init(_ socket: UnixSocket, expecting version: UInt16 = CasementVersion.protocolVersion); func send(_ message: Message) async throws; func receive() async throws -> Message? /* one reader; nil at clean EOF */; func close() }`

- [ ] **Step 1: Write the failing tests**
- `retriesEINTR` — body returns −1 with `errno = EINTR` twice, then 5 → 5 after 3 calls; `checkThrowsWithErrno` — `(-1, errno EBADF)` → `SystemError(call: "x", code: EBADF)`.
- `roundTrip`; `largeWrite` (8 MiB intact); `writeWhileReadPending` — a read is pending on A; `A.write` of 1 KiB completes and B receives it; `writeAfterPeerClosedThrowsEPIPE` (pair) — 1 MiB write → `SystemError(call: "write", code: EPIPE)`, process alive; `closeUnblocksRead`; `noIOAfterClose` — after `close()`, `read` and `write` throw `code: EBADF`; a pipe opened right after (likely reusing the number) receives nothing from the stale stream; `chunksEndAtEOF`.
- `MessageSocket` (over `pair()`): `helloBothWays`; `cleanEOFIsNil`; `truncatedEOFThrows` (`WireError.truncated(bytes: 3)`); `versionMismatchSurfaces` (`.versionMismatch(peer: 2)`); `largeFrame` (1920×1080); `concurrentSendsDoNotInterleave` (50 mixed sends → 50 valid messages); `sendWhileReceivePending` — `receive()` pending on A; `A.send(.hello(.current))` completes and B receives it.
- [ ] **Step 2: Run to verify failure.** - [ ] **Step 3: Implement.** - [ ] **Step 4: Run to verify pass.**
- [ ] **Step 5: Commit** — `feat: add descriptor streams and message sockets`

### Task 8: Peer credentials and ancestry

**Files:**
- Create: `Sources/CasementPOSIX/PeerCredentials.swift`, `ProcessAncestry.swift`; Modify: `UnixSocket.swift` (+ `peerCredentials()`)
- Test: `PeerCredentialsTests.swift`, `ProcessAncestryTests.swift`

**Interfaces:**
- Produces (`public`): `struct AuditToken: Equatable, Sendable { bytes: Data /* 32 */ }`; `struct PeerCredentials: Equatable, Sendable { uid: UInt32; pid: Int32; auditToken: AuditToken }`; `UnixSocket.peerCredentials() throws(SystemError) -> PeerCredentials` (`getpeereid`, `LOCAL_PEERTOKEN`, `audit_token_to_pid`); `struct ProcessEntry: Equatable, Sendable { pid: Int32; parentPID: Int32; name: String /* diagnostics only */; path: String?; uid: UInt32 /* real */ }`; `enum ProcessAncestry { static let maxDepth = 64; static func walk(from pid: Int32, lookup: (Int32) throws(SystemError) -> ProcessEntry) throws(SystemError) -> [ProcessEntry]; static func lookup(_ pid: Int32) throws(SystemError) -> ProcessEntry /* sysctl KERN_PROC_PID + proc_pidpath; size 0 → ESRCH */; static func ancestors(of pid: Int32) throws(SystemError) -> [ProcessEntry] }`

- [ ] **Step 1: Write the failing tests**
- `peerCredentialsAreOurs` (pair) — `uid == getuid()`, `pid == getpid()`, 32-byte token.
- `walk` over a dictionary lookup: `walkStopsAfterLaunchd` (300 → 200 → 1 → 0: returns entries 200 and 1); `walkStopsOnCycle` (5 → 6 → 5: returns `[6]`); `walkCapsDepth` (chain of 100: returns 64); `walkPropagatesLookupError`.
- `ancestorsOfSelf` (real) — first `pid == getppid()`, `uid == getuid()`; last `pid == 1`, `path == "/sbin/launchd"`, `uid == 0`; `unknownPIDThrows` — `lookup(Int32.max)` → `SystemError(call: "sysctl", code: ESRCH)`.
- [ ] **Step 2–4:** fail, implement, pass.
- [ ] **Step 5: Commit** — `feat: read peer credentials and ancestry`

### Task 9: Socket files and listener

**Files:**
- Create: `Sources/CasementPOSIX/SocketLocation.swift`, `SocketDirectory.swift`, `UnixListener.swift`; Modify: `UnixSocket.swift` (+ `connect(to:)`)
- Test: matching tests, `Tests/CasementPOSIXTests/Support/TempDirectory.swift` (`$TMPDIR/cs-<8 hex>`), `Support/StaleSocket.swift` (binds a socket file and closes it without unlinking)

**Interfaces:**
- Produces (`public`):
  - `enum SocketLocation { static let directoryName = "Casement"; static let socketName = "casement.sock"; static let maxPathBytes = 103; static func directory(home: String) -> String; static func socket(home: String) -> String; static func userHome() throws(SystemError) -> String }`
  - `enum SocketSetupError: Error, Equatable, Sendable { case pathTooLong(bytes: Int), directoryIsSymlink, notADirectory, directoryWrongOwner(uid: UInt32), socketIsSymlink, notASocket, socketWrongOwner(uid: UInt32), liveListener(PeerCredentials?), system(SystemError) }`; `enum ConnectError: Error, Equatable, Sendable { case notListening, pathTooLong(bytes: Int), system(SystemError) }`
  - `enum SocketDirectory { static func prepare(_ path: String) throws(SocketSetupError) }` — missing → `mkdir` 0700; `open(O_NOFOLLOW | O_DIRECTORY)` (`ELOOP` → symlink, `ENOTDIR` → not a directory), `fstat` owner, `fchmod` 0700.
  - `final class UnixListener: Sendable { static func bind(at path: String) throws(SocketSetupError) -> UnixListener; func accept() async throws(SystemError) -> UnixSocket; func close() /* unblocks accept, unlinks its file */ }` — existing path: symlink, non-socket, foreign owner → refuse; a listener that accepts the probe → `.liveListener(probe.peerCredentials())`; refused → stale, unlink. Then `bind`, `chmod` 0600, `listen`.
  - `UnixSocket.connect(to:) throws(ConnectError) -> UnixSocket` (`ENOENT`, `ECONNREFUSED` → `.notListening`)

- [ ] **Step 1: Write the failing tests**
- Directory: `createsWith0700`; `tightensLooseMode`; `refusesSymlinkDirectory` (target unchanged); `refusesFile`; `refusesForeignOwner` (`/usr` → `.directoryWrongOwner(uid: 0)`).
- Listener: `socketIs0600`; `refusesSymlinkSocket`; `refusesRegularFile`; `refusesForeignSocket` (`/var/run/mDNSResponder` → `.socketWrongOwner(uid: 0)`, enabled if it exists); `removesStaleSocket` (`StaleSocket` fixture); `reportsLiveListener` — second bind → `.liveListener(credentials)` with `uid == getuid()`, `pid == getpid()`; first still accepts; `closeRemovesFile`; `closeUnblocksAccept`; `pathTooLong` (104 bytes, bind and connect).
- Socket: `connectMissingIsNotListening`; `connectStaleIsNotListening`; `clientSeesListenerCredentials` — on the connected socket, `peerCredentials()` has `uid == getuid()`, `pid == getpid()`, 32-byte token; `writeAfterPeerClosedThrowsEPIPE` (arguments: accepted side, connected side).
- Location: `socket(home: "/Users/a") == "/Users/a/Library/Application Support/Casement/casement.sock"`; `userHome()` equals `FileManager.default.homeDirectoryForCurrentUser.path`.
- [ ] **Step 2–4:** fail, implement, pass.
- [ ] **Step 5: Commit** — `feat: add socket directory, listener and connect`

### Task 10: Terminal system calls

**Files:**
- Create: `Sources/CasementPOSIX/RawMode.swift`, `WindowSize.swift`, `SignalWatcher.swift`; Test: matching (with `openpty`)

**Interfaces:**
- Produces (`public`): `final class RawMode: Sendable { static func enter(fileDescriptor: Int32) throws(SystemError) -> RawMode /* cfmakeraw, VMIN 1, VTIME 0 */; func restore() /* TCSANOW, idempotent */ }`; `struct WindowSize: Equatable, Sendable { rows; columns; pixelWidth; pixelHeight: Int; static func read(fileDescriptor: Int32) throws(SystemError) -> WindowSize }`; `enum SignalEvent: Equatable, Sendable { case terminate(Int32), windowChanged; init?(signal: Int32) }`; `final class SignalWatcher: Sendable { static let defaultSignals: [Int32]; static func start(_ signals: [Int32] = defaultSignals) -> SignalWatcher; var events: AsyncStream<SignalEvent>; func stop() }`

- [ ] **Step 1: Write the failing tests** — `rawModeClearsLineDiscipline` (`ICANON, ECHO, ISIG, IEXTEN`, `ICRNL, IXON`, `OPOST` cleared; `VMIN 1`, `VTIME 0`); `restoreIsExact`; `restoreTwiceIsHarmless`; `restoreKeepsPendingInput` (bytes written to the master before `restore()` are still readable after it, i.e. `TCSANOW`, not a flush); `rawModeNeedsTTY` (pipe → `ENOTTY`); `readsWindowSize` (24×80, 800×480); `zeroPixelsReported`; `windowSizeNeedsTTY`; `signalMapping` (arguments); `deliversWindowChange` and `stopRestoresDisposition` (suite `.serialized`, only `SIGWINCH` raised).
- [ ] **Step 2–4:** fail, implement, pass.
- [ ] **Step 5: Commit** — `feat: add terminal raw mode and signal watching`

### Task 11: Code-signature checks

**Files:**
- Modify: `Package.swift` — `.target(name: "CasementCodeSign", dependencies: ["CasementCore"], …)` (imports Security and CasementCore only), `.testTarget(name: "CasementCodeSignTests", dependencies: ["CasementCodeSign", "CasementPOSIX", "CasementCore"], …)`
- Create: `Sources/CasementCodeSign/CodeSignature.swift`; Test: `Tests/CasementCodeSignTests/CodeSignatureTests.swift`

**Interfaces:**
- Produces (`public`): `enum CodeSignError: Error, Equatable, Sendable { case processGone, badRequirement }`; `struct SigningIdentity: Equatable, Sendable { teamID: String?; identifier: String? }`; `enum CodeSignature { static func check(auditToken: Data, requirement: String) throws(CodeSignError) -> PeerSignature; static func identity(auditToken: Data) throws(CodeSignError) -> SigningIdentity }` — `SecCodeCopyGuestWithAttributes` failure → `.processGone`; `SecRequirementCreateWithString` failure → `.badRequirement`; `SecCodeCheckValidity` success → `.satisfiesRequirement`, `errSecCSUnsigned` → `.unsigned`, otherwise `.failsRequirement(identity)`.

- [ ] **Step 1: Write the failing tests** (own token from `UnixSocket.pair()` → `peerCredentials().auditToken.bytes`; arm64 linkers ad hoc sign test binaries)
- `ownIdentityIsAdHoc` — `identity(own)` has `teamID == nil` and a non-empty `identifier`.
- `ownProcessFailsCLIRequirement` — `check(own, CodeRequirements.cli) == .failsRequirement(teamID: nil, identifier: identity.identifier)`; same for `CodeRequirements.app`.
- `ownProcessSatisfiesOwnIdentifier` — requirement `"identifier \"\(identifier)\""` → `.satisfiesRequirement`.
- `stalePidVersionIsProcessGone` — own token with word 7 (pidversion) incremented → throws `.processGone`.
- `badRequirementThrows` — `"not a requirement (("` → `.badRequirement`.
- [ ] **Step 2–4:** fail, implement, pass; `scripts/test.sh` (new module gated automatically).
- [ ] **Step 5: Commit and open PR 3** — `feat: check code signatures by audit token`

---

## PR 4 — `feat/slice1-app`

### Task 12: App catalog, geometry and menu rules

**Files:**
- Modify: `Package.swift` — `.target(name: "CasementAppCore", dependencies: ["CasementCore"], …)`, `.testTarget(name: "CasementAppCoreTests", dependencies: ["CasementAppCore", "CasementCore"], …)`
- Create: `Sources/CasementAppCore/CatalogFilter.swift`, `CaptureGeometry.swift`, `CaptureErrors.swift`, `MenuText.swift`, `SessionEvent.swift`, `ShareRegistry.swift`; Test: matching

**Interfaces:**
- Produces (`public`, `Equatable, Sendable`):
  - `struct CatalogWindow { id: UInt32; layer: Int; appPID: Int32; bundleID: String; appName: String; title: String?; frame: Rect /* global points */; isOnScreen: Bool }`; `enum CatalogFilter { static let minimumSide = 40.0; static func apps(from: [CatalogWindow], excludingBundleID: String) -> [AppEntry]; static func window(_ id: UInt32, in: [CatalogWindow], excludingBundleID: String) -> CatalogWindow? }`
  - `struct PixelSize { width: Int; height: Int }`; `struct DisplayInfo { id: UInt32; frame: Rect; scale: Double }`; `struct WindowSnapshot { frame: Rect; displays: [DisplayInfo] }`; `struct CaptureConfig { displayID: UInt32; sourceRect: Rect /* display-local points */; outputSize: PixelSize }`
  - `enum CaptureGeometry { static let rowPaddingAllowance = 64; static let frameOverheadBytes = 27 /* type byte + 26-byte frame header */; static let rectBytes = 16; static let maxPixelBytes: Int /* maxFrameBytes − overhead − rectBytes × maxDirtyRects = 67_092_453 */; static func configuration(window: Rect, displays: [DisplayInfo], pane: PixelSize) -> CaptureConfig?; static func outputSize(sourcePixels: PixelSize, fitting pane: PixelSize) -> PixelSize?; static func dirtyRects(_ rects: [Rect], frameWidth: UInt32, frameHeight: UInt32) -> [PixelRect] }`
  - `enum CatalogError: Error { case permissionMissing, failed; static let userDeclinedCode = -3801; init(streamErrorCode: Int) }`; `enum CaptureError: Error { case permissionMissing, noSuchWindow, failed }`
  - `enum MenuText { static let socketHeldLine = "Another program holds Casement's socket"; static let socketFailedLine = "Casement couldn't open its socket"; static func statusLines(shareCount: Int, screenRecording: Permission) -> [String]; static func shareLine(_ share: Share) -> String; static func symbolName(shareCount: Int) -> String }`
  - `enum SessionEnd { case peerClosed, versionMismatch(peer: UInt16), protocolError, ioError }`; `enum SessionEvent: CustomStringConvertible { case started, denied(PeerDenial), sharing(windowID: UInt32), stoppedSharing(windowID: UInt32), ended(SessionEnd), socketHeldByOtherProgram, socketSetupFailed, acceptFailed }`
  - `struct Share { id: UInt64; appName: String; windowTitle: String; sshClient: String? /* display label only */ }`; `actor ShareRegistry { init(onChange: @escaping @Sendable ([Share]) -> Void); func add(appName:windowTitle:sshClient:) -> UInt64; func remove(_ id: UInt64); func current() -> [Share] }`

- [ ] **Step 1: Write the failing tests** (`w42 = CatalogWindow(id: 42, layer: 0, appPID: 100, bundleID: "com.apple.Safari", appName: "Safari", title: "GitHub", frame: Rect(x 100, y 100, 1440×900), isOnScreen: true)`; `main = DisplayInfo(id: 1, frame: (0,0,1440,900), scale: 2)`, `right = DisplayInfo(id: 2, frame: (1440,0,1920,1080), scale: 1)`, `left = DisplayInfo(id: 2, frame: (-1920,-180,1920,1080), scale: 1)`)
- `CatalogFilterTests`: `[w42]` → `[AppEntry(pid: 100, bundleID: "com.apple.Safari", name: "Safari", windows: [WindowEntry(id: 42, title: "GitHub", width: 1440, height: 900)])]`; layer 25, off-screen, width 39, own bundle → `[]`; 40×40 kept; `"Safari"`/`"notes"` → `["notes", "Safari"]`; nil title → `""`; `longTitleClamped` — 5 000-byte title, app name and bundle id each come out at `WireLimits.maxStringBytes` bytes or less; `windowCountCapped` — 5 000 windows → 4 096 total; `nonFiniteSizeDropped` (width `.nan`, `.infinity`, `1e12`, −50) → `[]`; `windowLookupUsesSameRules` — `window(42…)` finds w42, `window(50…)` for a layer-25 window → `nil`.
- `CaptureGeometryTests`:
  - `configurationOnLeftDisplay` — window (-1000,0,800,600), `[main, left]`, pane 800×460 → `CaptureConfig(displayID: 2, sourceRect: (920,180,800,600), outputSize: 613×460)`.
  - `straddlingPicksLargerOverlap` — window (1200,0,800,600), `[main, right]`, pane 800×460 → `(displayID: 2, sourceRect: (0,0,560,600), outputSize: 429×460)`.
  - `scaleApplied` — w42 on `[main]`, pane 2000×2000 → source (100,100,1340,800) at scale 2 = 2680×1600 → `outputSize 2000×1194`.
  - `offAllDisplays` → `nil`; pane 0×460 → `nil`.
  - `outputSize`: (2880×1800, 800×460) → 736×460; (1000×500, 2000×2000) → 1000×500; (10000×100, 20000×20000) → 8192×81; `frameBudgetCapsSize` (6016×3384, 20000×20000) → 5452×3067; source 0×0 → `nil`.
  - `dirtyRects`: (10.4,20.6,100.2,50) in 200×100 → `[PixelRect(x: 10, y: 20, width: 101, height: 51)]`; clamped; empty dropped; NaN, ±infinity and 1e300 components dropped; 1 025 rects → `[PixelRect(x: 0, y: 0, width: 200, height: 100)]`.
- `CaptureErrorsTests`: `CatalogError(streamErrorCode: -3801) == .permissionMissing`; `-3802` → `.failed`.
- `MenuTextTests`: `statusLines(0, .granted) == ["Not sharing"]`; `(1, …) == ["Sharing 1 window"]`; `(2, …) == ["Sharing 2 windows"]`; `(0, .denied) == ["Not sharing", "Screen Recording not granted"]`; `shareLine(Share(id: 1, appName: "Safari", windowTitle: "GitHub", sshClient: "10.0.0.12")) == "Safari — \"GitHub\"   ssh 10.0.0.12"`; `sshClient: nil` → `"…   ssh unknown"`; `loopbackMarked` (`"127.0.0.1"`, `"::1"`) → `"…   ssh 127.0.0.1 (this Mac)"`; empty title → `"Safari — \"(untitled)\"   ssh 10.0.0.12"`; `"Sa\u{202E}fari"` → `"Safari — …"`; widths: app 30, title 40, client 45 cells (longer values end in `…`); `symbolName(0) == "circle"`, `1` → `"circle.inset.filled"`.
- `SessionEventTests.descriptions`: `.started` → `"session started"`; `.denied(.wrongTeam("X\u{1B}"))` → `"session denied: wrongTeam"`; `.sharing(windowID: 42)` → `"sharing window 42"`; `.stoppedSharing(windowID: 42)` → `"stopped sharing window 42"`; `.ended(.versionMismatch(peer: 2))` → `"session ended: versionMismatch 2"`; `.socketHeldByOtherProgram` → `"socket held by another program"`; `.socketSetupFailed` → `"socket setup failed"`; `.acceptFailed` → `"accept failed"`.
- `ShareRegistryTests`: add → `onChange([share])`; remove → `[]`; ids unique.
- [ ] **Step 2: Run to verify failure.**
- [ ] **Step 3: Implement** — `outputSize` in integer arithmetic: no upscale; fit pane (`ww × ph ≤ wh × pw` → `(ww × ph / wh, ph)`, else `(pw, wh × pw / ww)`); same against 8192×8192; then while `(width × 4 + rowPaddingAllowance) × height > maxPixelBytes`, lower `height` by 1 and set `width = ww × height / wh`; sides ≥ 1. `configuration`: largest overlap, ties to the lower index; crop to the display; `sourcePixels = crop size × scale` (floored).
- [ ] **Step 4: Run to verify pass.**
- [ ] **Step 5: Commit** — `feat: add app catalog, geometry and menu rules`

### Task 13: Frame assembly and window tracking

**Files:**
- Create: `Sources/CasementAppCore/FrameAssembler.swift`, `CaptureTracker.swift`, `Seams.swift` (first part); Test: matching

**Interfaces:**
- Produces (`public`):
  - `enum SampleStatus: Sendable { case complete, idle, blank, suspended, started, stopped }`; `struct CapturedSample: Sendable { status: SampleStatus; width: Int; height: Int; bytesPerRow: Int; pixels: Data; dirtyRects: [Rect] }`; `struct FrameAssembler: Sendable { init(windowID: UInt32); mutating func frame(from sample: CapturedSample) -> Frame? }` — only `.complete`; sides 1…8192; `bytesPerRow ≥ width × 4`; `pixels.count ≥ bytesPerRow × height` (extra bytes trimmed); `bytesPerRow × height ≤ CaptureGeometry.maxPixelBytes`; sequence from 1, consumed only by emitted frames.
  - `enum CaptureEnd: Equatable, Sendable { case windowClosed, leftDisplay, failed }`; `enum CaptureEvent: Equatable, Sendable { case frame(Frame), ended(CaptureEnd) }`; `struct FrameSink: Sendable { static func make() -> (FrameSink, AsyncStream<CaptureEvent>) /* .bufferingNewest(1) */; func deliver(_ frame: Frame); func end(_ reason: CaptureEnd) /* yields, then finishes the stream */ }`
  - `protocol WindowFrameReading: Sendable { func snapshot(windowID: UInt32) async throws(CatalogError) -> WindowSnapshot? }`; `protocol PollSleeper: Sendable { func sleep(for duration: Duration) async throws }`
  - `enum TrackingAction: Equatable, Sendable { case unchanged, reconfigure(CaptureConfig), closed, leftDisplay }`; `enum CaptureTracking { static func action(current: CaptureConfig, snapshot: WindowSnapshot?, pane: PixelSize) -> TrackingAction }`; `struct CaptureTracker: Sendable { static let interval: Duration = .seconds(1); init(windowID: UInt32, reader: any WindowFrameReading, sleeper: any PollSleeper); func run(from config: CaptureConfig, pane: @escaping @Sendable () async -> PixelSize, apply: @escaping @Sendable (CaptureConfig) async -> Void, sink: FrameSink) async }` — each tick: sleep → snapshot → action; reader error → `sink.end(.failed)`; cancelled sleep → return.

- [ ] **Step 1: Write the failing tests** (`FakeReader`, `FakePollSleeper` in `CasementTestSupport`; the support target is created here, `path: "Tests/CasementTestSupport"`, depending on `CasementAppCore` and `CasementCore`, both lint plugins)
- `FrameAssemblerTests`: `idleSkipped` (`.idle` → `nil`, next complete frame has sequence 1); `sequencesIncrease` (1, 2); `overBudgetSkipped` (bytesPerRow × height > `maxPixelBytes`); `shortBufferSkipped`; `trimsExtraBytes` (pixels 10 bytes longer → `frame.pixels.count == bytesPerRow × height`); `badDimensionsSkipped` (width 0, 8193); `dirtyRectsConverted` (equal to `CaptureGeometry.dirtyRects`).
- `FrameSinkTests`: `keepsNewestFrame` (deliver 1, 2, then iterate → 2); `endThenDeliverStillEnds` — `end(.windowClosed)`, `deliver(frame)` → stream yields `.ended(.windowClosed)`, then finishes.
- `CaptureTrackingTests` (`current` = configuration of w42 on `[main]`, pane 800×460): same snapshot → `.unchanged`; `nil` → `.closed`; window moved to (200,100,1440,900) → `.reconfigure(configuration(moved…))` (source 1240×800 points); moved to (1500,100,1440,900), now mostly on `right` → `.leftDisplay`; pane 1000×580 → `.reconfigure` with the new output size.
- `CaptureTrackerTests` (`.timeLimit`): reader script `[same, moved, nil]` → `apply` called once with the moved config, sink ends `.windowClosed`, sleeper recorded `[1 s, 1 s, 1 s]`; reader throws → `.ended(.failed)`; cancelling the task returns without ending the sink.
- [ ] **Step 2–4:** fail, implement, pass.
- [ ] **Step 5: Commit** — `feat: assemble frames and track shared windows`

### Task 14: App session

**Files:**
- Modify: `Sources/CasementAppCore/Seams.swift`; Create: `SessionReplies.swift`, `AppSession.swift`; Test: `AppSessionTests.swift`; fakes in `Tests/CasementTestSupport/` (`FakeConnection`, `FakeVerifier`, `FakeCatalog`, `FakeCapture`, `FakePermissions`, `FakeSettings`, `RecordingLog`)

**Interfaces:**
- Produces (`public`):
  - Seams: `protocol Connection: Sendable { func send(_ message: Message) async throws; func receive() async throws -> Message?; func close() async }`; `protocol PeerVerifier: Sendable { func facts() async throws -> PeerFacts }`; `protocol WindowCatalog: Sendable { func windows() async throws(CatalogError) -> [CatalogWindow] }`; `protocol CaptureService: Sendable { func start(windowID: UInt32, config: CaptureConfig, sink: FrameSink) async throws(CaptureError) -> any CaptureStream }`; `protocol CaptureStream: Sendable { func apply(_ config: CaptureConfig) async throws(CaptureError); func stop() async }`; `protocol PermissionReading: Sendable { func screenRecording() -> Permission }`; `protocol SharingSettings: Sendable { func remoteViewing() -> RemoteViewing }`; `protocol SessionLog: Sendable { func record(_ event: SessionEvent) }`.
  - `struct SessionDependencies: Sendable { catalog; reader: any WindowFrameReading; capture; permissions; settings; registry: ShareRegistry; log; policy: PeerPolicy; ownBundleID: String; sleeper: any PollSleeper }` (memberwise public init); `final class AppSession: Sendable { init(connection: any Connection, verifier: any PeerVerifier, dependencies: SessionDependencies); func run() async }`

`show`: `CatalogFilter.window` → `reader.snapshot` → `CaptureGeometry.configuration` (`nil` → no such window) → `capture.start` → registry add → frame task and `CaptureTracker` task. `resize`: new configuration for the new pane → `apply`. Every path stops capture, cancels tasks, removes the share and closes the connection once.

- [ ] **Step 1: Write the failing tests** (`.timeLimit(.minutes(1))`; allowed facts `PeerFacts(uid: 501, signature: .satisfiesRequirement, ancestors: [ancestor("/bin/zsh", 501), ancestor("/usr/libexec/sshd-session", 0), ancestor("/sbin/launchd", 0)])`; reader returns w42's frame on `[main]`; `FakePollSleeper(.never)`)
- `sendsHelloFirst`; `deniedPeerGetsReason` (zsh → launchd only → `sent == [.hello(.current), .error(ErrorReply(code: .notAllowed, message: PeerDenial.notInSSHSession.message))]`, closed, log `.denied(.notInSSHSession)`, catalog never called); `unverifiablePeerDenied`.
- `listReplies` (`.listReply(CatalogFilter.apps(from: [w42], excludingBundleID: "org.vinnyt.casement"))`); `listNeedsPermission` → `.error(ErrorReply(code: .permissionMissing, message: "Casement.app doesn't have Screen Recording permission. On the Mac, turn it on in System Settings › Privacy & Security › Screen & System Audio Recording."))`.
- `showStartsCapture` — `[hello, .clientInfo(ClientInfo(sshClient: "10.0.0.12")), .show(PaneSize(windowID: 42, pixelWidth: 800, pixelHeight: 460))]` → started with `(42, CaptureGeometry.configuration(window: w42.frame, displays: [main], pane: 800×460))`; one share `("Safari", "GitHub", "10.0.0.12")`; log `.sharing(windowID: 42)`.
- `framesForwarded`; `dropsStaleFrames` (gate; deliver 1; await send start; deliver 2, 3; release → sequences `[1, 3]`).
- `remoteViewingOff` → `.error(ErrorReply(code: .notAllowed, message: "Remote viewing is turned off in Casement's menu on the Mac."))`; `showNeedsPermission`; `showUnknownWindow` → `.error(ErrorReply(code: .noSuchWindow, message: "No window with id 99 is on screen."))`; `showFilteredWindowRefused` (layer-25 window 50 → same reply for 50); `showZeroPane` → `.error(ErrorReply(code: .malformed, message: "The pane has no pixels."))`.
- `secondShowReplacesFirst`; `resizeReconfigures` (`.resize(PaneSize(42, 1000, 580))` → `apply(configuration(… pane 1000×580))`); `hideStops`.
- `windowClosedEndsShare` — `sink.end(.windowClosed)` → `.error(ErrorReply(code: .noSuchWindow, message: "The window was closed."))`, registry empty; `.leftDisplay` → `.error(ErrorReply(code: .internal, message: "The window moved to another display. Run casement show again."))`; `.failed` → `ErrorReply(code: .internal, message: "Capture stopped unexpectedly.")`; `endThenDeliverStillEnds` — `end(.windowClosed)` then `deliver` → the share still ends and no frame follows the error.
- `disconnectStopsCapture`; `sendFailureEndsOnlyThatSession`; `unsupportedRequest` (arguments: `launch`, `input`, `menuRequest`, `menuPress`) → `.error(ErrorReply(code: .unsupported, message: "This version of Casement.app can't do that yet."))`, then `listRequest` still answered; `serverOnlyMessageEndsSession` (arguments: `listReply`, `frame`, `status`, `menuReply`, `error`) → log `.ended(.protocolError)`, closed; `versionMismatchCloses`; `neverLogsTitles`.
- [ ] **Step 2–4:** fail, implement, pass.
- [ ] **Step 5: Commit** — `feat: add app session with peer checks`

### Task 15: App server and socket claim

**Files:**
- Modify: `Sources/CasementAppCore/Seams.swift`; Create: `AppServer.swift`; Test: `AppServerTests.swift`; `FakeListener`, `FakeBinder` in support

**Interfaces:**
- Produces (`public`): `protocol Listener: Sendable { func next() async throws(ListenerError) -> IncomingPeer; func close() async }`; `enum ListenerError: Error, Equatable, Sendable { case closed, transient }`; `struct IncomingPeer: Sendable { connection: any Connection; verifier: (any PeerVerifier)? /* nil: credentials unreadable */ }`; `enum SocketBindError: Error, Equatable, Sendable { case liveListener(ServerFacts?), setupFailed }`; `protocol SocketBinder: Sendable { func bind() async throws(SocketBindError) -> any Listener }`; `enum SocketClaim { case claimed(any Listener), anotherCasementRunning, heldByOtherProgram, setupFailed }`; `final class AppServer: Sendable { init(dependencies: SessionDependencies, serverPolicy: ServerPolicy); func claim(using binder: any SocketBinder) async -> SocketClaim; func serve(_ listener: any Listener) async }`

- [ ] **Step 1: Write the failing tests** — `claimsFreeSocket` → `.claimed`; `anotherCasementRunning` (`liveListener(ServerFacts(uid: 501, signature: .satisfiesRequirement))`); `impostorDetected` (arguments: `.failsRequirement(…)`, `nil` facts, uid 0) → `.heldByOtherProgram`, log `.socketHeldByOtherProgram`; `setupFailure` → `.setupFailed`, log `.socketSetupFailed`; `serveRunsSessionsConcurrently` (two open peers both get `.hello`); `credentialFailureClosesOnlyThatConnection` (nil verifier → closed, log `.denied(.unverifiable)`, next peer served); `transientErrorContinues` (log `.acceptFailed`); `closedListenerEndsServe`.
- [ ] **Step 2–4:** fail, implement, pass.
- [ ] **Step 5: Commit** — `feat: add app server and socket claim`

### Task 16: Capture adapters

**Files:**
- Modify: `Package.swift` — `.target(name: "CasementMac", dependencies: ["CasementAppCore", "CasementCore"], …)`; `scripts/test.sh` — `UNGATED_MODULES="casement CasementApp CasementMac"`
- Create: `Sources/CasementMac/ScreenCaptureCatalog.swift`, `SCWindowReader.swift`, `ScreenCaptureService.swift`, `ScreenRecordingPermission.swift`

**Interfaces:**
- Produces: `ScreenCaptureCatalog: WindowCatalog`; `SCWindowReader: WindowFrameReading`; `ScreenCaptureService: CaptureService`; `ScreenRecordingPermission: PermissionReading` (+ `static func requestIfNeeded()`).

No unit tests (ungated). Each method translates; the rules come from CasementAppCore.

- [ ] **Step 1: Catalog and reader** — `@preconcurrency import ScreenCaptureKit`; `SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)` → `CatalogWindow`s; errors → `CatalogError(streamErrorCode:)`. Reader: the window's frame and each `SCDisplay` as `DisplayInfo(id: displayID, frame:, scale:)`, scale from the `NSScreen` whose `NSScreenNumber` matches (displays without one are left out).
- [ ] **Step 2: Capture** — `start`: fresh content; window and display by id (missing → `.noSuchWindow`); `SCContentFilter(display:including: [window.owningApplication], exceptingWindows: [])`; configuration from `CaptureConfig` (`sourceRect`, `width`, `height`), `pixelFormat = kCVPixelFormatType_32BGRA`, `minimumFrameInterval = CMTime(value: 1, timescale: 10)`, `showsCursor = true`. Output handler on a private serial queue builds a `CapturedSample` (status by direct case translation; the documented `Data(bytes:count:)` copy from the locked buffer; dirty rects as `Rect`) and passes `FrameAssembler.frame(from:)` results to `sink.deliver`. `didStopWithError` → `sink.end(.failed)`. `apply` → `updateConfiguration`; `stop` → `stopCapture`.
- [ ] **Step 3: Verify** — `swift build` (no warnings); `scripts/test.sh` green.
- [ ] **Step 4: Commit** — `feat: add ScreenCaptureKit adapters`

### Task 17: App wiring

**Files:**
- Modify: `Package.swift` — CasementMac dependencies `["CasementAppCore", "CasementPOSIX", "CasementCodeSign", "CasementCore"]`; CasementApp dependencies `["CasementMac", "CasementAppCore", "CasementPOSIX", "CasementCore"]`; `Sources/CasementApp/AppDelegate.swift` (grows Task 0's shell)
- Create: `Sources/CasementMac/MacPeerVerifier.swift`, `SocketConnection.swift`, `UnixSocketBinder.swift` (binder and listener), `OSLogSessionLog.swift`, `FixedSharingSettings.swift`, `ClockSleeper.swift`, `StatusMenu.swift`

**Interfaces:**
- Produces: `MacPeerVerifier: PeerVerifier` (`init(credentials: PeerCredentials)`: ancestors by path and uid from `ProcessAncestry.ancestors`, then `CodeSignature.check(auditToken:requirement: CodeRequirements.cli)`; `.processGone` → throw); `SocketConnection: Connection` (wraps `MessageSocket`); `UnixSocketBinder: SocketBinder` (`SocketDirectory.prepare` + `UnixListener.bind`; `.liveListener(creds)` → `ServerFacts(uid:, signature: CodeSignature.check(…, CodeRequirements.app))`, or `nil` if unreadable; other errors → `.setupFailed`); `UnixSocketListener: Listener` (accept → `IncomingPeer`, verifier `nil` if `peerCredentials()` throws; error after close → `.closed`, otherwise `.transient`); `OSLogSessionLog` (`Logger(subsystem: "org.vinnyt.casement", category: "session")`, `event.description` as `.public`); `FixedSharingSettings` (always `.allowed`); `ClockSleeper: PollSleeper`; `@MainActor StatusMenu` (status item symbol from `MenuText.symbolName`; disabled lines from `MenuText`; "Quit Casement").
- `AppDelegate`: `ScreenRecordingPermission.requestIfNeeded()`; `PeerPolicy(ownerUID: getuid())`, `ServerPolicy(ownerUID: getuid())`; `AppServer.claim(using: UnixSocketBinder(...))`: `.claimed` → `serve` in a task; `.anotherCasementRunning` → terminate; `.heldByOtherProgram` → menu line `MenuText.socketHeldLine`, no serving; `.setupFailed` → `MenuText.socketFailedLine`. Quit closes the listener.

- [ ] **Step 1: Implement** the adapters and wiring.
- [ ] **Step 2: Verify** — `swift build`; `scripts/test.sh`; `python3 -I scripts/build_app.py --install`; `codesign -d --entitlements -` on the app and the helper print nothing; the menu shows "Not sharing" with no permission line (Task 0's grant kept).
- [ ] **Step 3: Local smoke test (controller)** — `stat -f '%Lp %u' "$HOME/Library/Application Support/Casement" "$HOME/Library/Application Support/Casement/casement.sock"` → `700 <uid>`, `600 <uid>`. An unsigned client, `python3 -I -c 'import socket,os; s=socket.socket(socket.AF_UNIX); s.connect(os.path.expanduser("~/Library/Application Support/Casement/casement.sock")); print(b"".join(iter(lambda: s.recv(65536), b"")))'`, prints a hello (`0x01`), then an error (`0x0E`) with `notAllowed` and "signed by its developer", then EOF. Impostor: quit Casement, hold the socket path with a Python `AF_UNIX` listener, reopen the app → its menu shows "Another program holds Casement's socket" and `log show --last 5m --predicate 'subsystem == "org.vinnyt.casement"'` has "socket held by another program"; stop the Python listener, reopen → normal.
- [ ] **Step 4: Commit and open PR 4** — `feat: wire Casement.app to the socket`

---

## PR 5 — `feat/slice1-cli`

### Task 18: Connect and verify the server

**Files:**
- Create: `Sources/CasementCLI/Seams.swift`, `LaunchPlan.swift`, `Connector.swift`, `AppLink.swift`; Test: matching; support target gains `CasementCLI` and `CasementPOSIX` dependencies and `FakeLink`, `FakeTransport`, `FakeRunner`, `FakeSleeper` (`.immediate` / `.never`), `FakeTerminal`

**Interfaces:**
- Produces (`public`):
  - `protocol ServerLink: Sendable { func send(_ message: Message) async throws; func receive() async throws -> Message?; func close() async }`; `struct ConnectedServer: Sendable { link: any ServerLink; facts: ServerFacts? }`; `enum ConnectFailure: Error, Equatable, Sendable { case notRunning, failed }`; `protocol Transport: Sendable { func connect() async throws(ConnectFailure) -> ConnectedServer }`
  - `protocol CommandRunner: Sendable { func run(_ command: [String]) async -> Int32 }`; `enum LaunchResult: Equatable, Sendable { case started, failed }`; `enum LaunchPlan { static let helperSuffix = "/Contents/Helpers/casement"; static func commands(resolvedExecutable: String?) -> [[String]] }`; `struct AppStarter: Sendable { init(runner: any CommandRunner); func start(resolvedExecutable: String?) async -> LaunchResult }`
  - `protocol Sleeper: Sendable { func sleep(for duration: Duration) async throws }`; `struct TerminalWindowSize: Equatable, Sendable { rows; columns; pixelWidth; pixelHeight: Int }`; `protocol TerminalIO: Sendable { func windowSize() throws -> TerminalWindowSize; func enterRawMode() throws; func restoreMode(); func write(_ bytes: Data) async throws; func input() -> AsyncThrowingStream<Data, any Error>; func signals() -> AsyncStream<TerminalSignal> }`
  - `struct CLIEnvironment: Sendable { transport; runner: any CommandRunner; sleeper; terminal; sshConnection: String?; resolvedExecutable: String?; userID: UInt32 }` (memberwise public init)
  - `struct Connector: Sendable { static let launchWait: Duration = .seconds(5); static let retryInterval: Duration = .milliseconds(250); init(environment: CLIEnvironment); func connect() async throws(CLIFailure) -> any ServerLink }` — on `.notRunning`: `AppStarter.start` once, then up to 20 rounds of sleep-then-connect; each connection is checked with `ServerPolicy(ownerUID: environment.userID)`; untrusted → close it, throw `.untrustedServer`.
  - internal `actor AppLink { init(_ link: any ServerLink); func handshake() async throws(CLIFailure); func send(_ message: Message) async; func reply() async throws(CLIFailure) -> Message; func close() async }` — failed sends are held; `reply()` still reads; `.error(r)` → `.server(r)`; `WireError.versionMismatch(peer:)` → `.versionMismatch(ours: CasementVersion.protocolVersion, peer:)`; `nil` → held failure ? `.connectionLost` : `.serverClosed`; other errors → `.connectionLost`; first reply not `.hello` → `.unexpectedReply`.

- [ ] **Step 1: Write the failing tests**
- `LaunchPlanTests`: `"/Users/v/Applications/Casement.app/Contents/Helpers/casement"` → `[["/usr/bin/open", "/Users/v/Applications/Casement.app"], ["/usr/bin/open", "-b", "org.vinnyt.casement"]]`; `"/Users/v/dev/casement/.build/debug/casement"` and `nil` → `[["/usr/bin/open", "-b", "org.vinnyt.casement"]]`.
- `AppStarterTests`: first exits 0 → one run, `.started`; first 1, second 0 → two runs; all non-zero → `.failed`.
- `ConnectorTests` (trusted facts unless stated): `firstTryConnects`; `launchesThenRetries` (`[.notRunning, .notRunning, ok]` → one start, sleeps `[250 ms, 250 ms]`); `givesUpAfterFiveSeconds` (21 attempts, 20 sleeps, `.appNotRunning`); `launchFailure` (`.launchFailed`, no sleeps); `otherFailureNotRetried` (`.connectionLost`); `untrustedServerRefused` (arguments: `.failsRequirement(…)`, uid 0, `nil` facts) → `.untrustedServer`, link closed, nothing sent.
- `AppLinkTests`: `errorReplyBecomesServer`; `versionMismatchMapped`; `otherErrorIsConnectionLost`; `heldSendFailureThenEOFIsConnectionLost`; `eofIsServerClosed`; `handshakeNeedsHello`.
- [ ] **Step 2–4:** fail, implement, pass.
- [ ] **Step 5: Commit** — `feat: connect to Casement.app and verify it`

### Task 19: List and CLI wiring

**Files:**
- Modify: `Package.swift` (`casement` depends on `["CasementCLI", "CasementPOSIX", "CasementCodeSign", "CasementCore"]`), `Sources/CasementCLI/CLIRunner.swift`, `Sources/casement/main.swift`
- Create: `Sources/CasementCLI/ListFlow.swift`, `Sources/casement/Adapters.swift`; Test: `ListFlowTests.swift`, `CLIRunnerTests.swift` (async)

**Interfaces:**
- Produces: `CLIRunner.run(_ arguments: [String], environment: CLIEnvironment) async -> CLIOutcome`. Adapters (ungated, one delegating call per method): `SocketTransport` (`UnixSocket.connect` → `MessageSocket`; facts from `peerCredentials()` + `CodeSignature.check(…, CodeRequirements.app)`, `nil` on any error; `ConnectError.notListening` → `.notRunning`), `SocketLink`, `ProcessRunner` (`ChildProcess.run` in CasementPOSIX: `posix_spawn` with `POSIX_SPAWN_CLOEXEC_DEFAULT`, `POSIX_SPAWN_SETSIGDEF` for every signal and an empty `POSIX_SPAWN_SETSIGMASK`, not `Process`; returns the exit status), `ClockSleeper`, `StandardTerminal` (`RawTerminal.enter(input: STDIN_FILENO, output: STDOUT_FILENO)`: raw mode on stdin, and `O_NONBLOCK` cleared on stdout when it is a separate open file; `WindowSize.read(fileDescriptor: STDOUT_FILENO)`, borrowed `FileDescriptorStream`s, `SignalStream` → `TerminalSignal`). The outcome is printed with `FinalOutput.write(_:to:)`, never `FileHandle.write`, which aborts on a dead terminal. `main.swift`: `resolvedExecutable = Bundle.main.executableURL?.resolvingSymlinksInPath().path`, `userID = getuid()`, reads only `SSH_CONNECTION` from the environment.

- [ ] **Step 1: Write the failing tests** — `printsWindows` (`"42\tSafari\tGitHub\n7\tNotes\tGroceries\n"`, sent `[.hello(.current), .listRequest]`, closed); `deniedPrintsReason` (`"casement: casement must run inside an SSH session to this Mac (not inside tmux or screen).\n"`); `reasonSurvivesSendFailure`; `newerApp` / `olderApp` (the two version lines); `serverClosedEarly`; `unexpectedReply` (`.status` for the list request); `notRunning`; `untrustedServer` (`"casement: the program listening on Casement's socket isn't Casement.app. Quit it, then open Casement.app.\n"`); `versionUnchanged` (`--version` never connects).
- [ ] **Step 2–4:** fail, implement, pass.
- [ ] **Step 5: Commit** — `feat: list windows through Casement.app`

### Task 20: Show — detection, entry and exits

**Files:**
- Create: `Sources/CasementCLI/ShowFlow.swift`, `ShowFlow+Detection.swift`, `ShowFlow+Cleanup.swift`; Modify: `CLIRunner.swift` (`.show`); Test: `ShowFlowEntryTests.swift`

**Interfaces:**
- Produces: internal `struct ShowFlow { init(link: AppLink, terminal: any TerminalIO, sleeper: any Sleeper); func run(window: ResolvedWindow, client: ClientInfo) async -> CLIOutcome }`.

Order: `windowSize()` and `enterRawMode()` (either throws → `.noTerminal`) → input, signal and link tasks post into one `ShowInbox` (link errors → `.linkFailed(AppLink mapping)`, EOF → `.serverClosed`) → one write of `KittyProbe.query` → detection on inbox events with a timeout task posting `.timeout`, cancelled once detection ends (`0x03` quits with success; `.terminate`, `.inputClosed` end the run) → `paneSize` (`nil` → `.terminalTooSmall`) → `enterSession` + `titleRow` → send `.clientInfo`, `.show` → main loop (Task 21; this task handles its quit and end events). Cleanup once on every path: cancel tasks; if `show` was sent, send `.hide(windowID:)`; close the link; if the session was entered, write `leaveSession(imageID: 1)` (errors ignored); if raw mode was entered, `restoreMode()`.

- [ ] **Step 1: Write the failing tests** (list reply `[safari]`; terminal 24×80, 800×480; `sshConnection: "10.0.0.12 52144 10.0.0.2 22"`; `ok = "\u{1B}_Gi=31;OK\u{1B}\\\u{1B}[?62c"`; `FakeSleeper(.never)`)
- `entersSessionAfterProbe` — writes `[KittyProbe(cellSize: .skip).query, TerminalControl.enterSession, TerminalControl.titleRow("Safari — GitHub", columns: 80)]`; sent `[.hello(.current), .listRequest, .clientInfo(ClientInfo(sshClient: "10.0.0.12")), .show(PaneSize(windowID: 42, pixelWidth: 800, pixelHeight: 460))]`.
- `exitPaths` (trigger → exit, stderr): `"q"` → `.success`, `""`; `"\u{3}"` → `.success`, `""`; `.terminate` → `.failure`, `""`; input ends → `.failure`, `""`; `.error(ErrorReply(code: .noSuchWindow, message: "The window was closed."))` → `"casement: The window was closed.\n"`; `receive` → `nil` → `"casement: Casement.app closed the connection.\n"`; `receive` throws → `"casement: lost the connection to Casement.app.\n"`. Every row: last write `leaveSession(imageID: 1)`, `restoreCount == 1`; where the link is open, `sent.last == .hide(windowID: 42)` and closed.
- `ctrlCDuringDetectionQuits` (`"\u{3}"` before DA1 → `.success`, no session, no `.show`, restored); `noKittyGraphics`; `detectionTimeout` (`.immediate` → same message, sleeper `[2 s]`); `timeoutCancelledAfterDetection` (the `.never` sleep is cancelled once); `cellSizeQueriedWhenPixelsZero` (first write `KittyProbe(cellSize: .ask).query`); `cellSizeMissing`; `notATerminal` (`enterRawMode` never called); `rawModeFailure` (`enterRawMode` throws → `.noTerminal`, `restoreMode` not called); `terminalTooSmallAtStart` (8×2, 80×40 → `"casement: the terminal is too small. Make it at least 10 columns by 3 rows.\n"`, no `.show`, restored); `hostileTitleInert` (title write `"\u{1B}[1;1H\u{1B}[2KSafari — ]52;c;ZXZpbA=="`); `unknownApp` (no raw mode); `windowIDTarget`.
- [ ] **Step 2–4:** fail, implement, pass.
- [ ] **Step 5: Commit** — `feat: start and end a show session`

### Task 21: Show — main loop

**Files:**
- Create: `Sources/CasementCLI/ShowFlow+Loop.swift`; Test: `ShowFlowLoopTests.swift`

**Interfaces:**
- Consumes: Task 20's `ShowFlow`. Loop rules: `.frame` → `ShowGeometry.placement` + `FrameDrawing.bytes` (either `nil` → skipped); `.signal(.resize)` → re-read the size (keep the probed cell size when pixels are 0), only when the size changed: write `KittyGraphics.delete` of both image ids (Step 6) `+ clearScreen + titleRow`, send `.resize(paneSize)` only when usable and different from the last pane known (reset while unusable, so growing back sends it again), then redraw the last frame received at the new placement (the app sends nothing while the window is unchanged); frames of any window other than the shown one are dropped as they are read; `.timeout` and other server messages ignored; a write failure ends the run with `.terminalLost`.

- [ ] **Step 1: Write the failing tests** (Task 20 fixture, after `ok`)
- `drawsFrames` — a 16×10 frame writes exactly `FrameDrawing.bytes(for: frame, at: Placement(column: 3, row: 1, columns: 74, rows: 23))`; `unplaceableFrameSkipped` (bytesPerRow 3 → nothing written, run continues).
- `latestFrameWins` — gate the first frame write; deliver 1; await `frameWriteStarted`; deliver 2 and 3; await `link.receiveCalls(4)`; release; await the second write; `"q"` → frames drawn `[1, 3]`.
- `strayRepliesDoNotQuit` — `"\u{1B}_Gi=1;OK\u{1B}\\\u{1B}[A\u{1B}"` then a frame → drawn, running; `"q"` → `.success`.
- `resizeRedrawsAndTellsApp` — size 30×100, 1000×600 → next write `KittyGraphics.delete(imageID: 1) + TerminalControl.clearScreen + TerminalControl.titleRow("Safari — GitHub", columns: 100)`; sent `.resize(PaneSize(windowID: 42, pixelWidth: 1000, pixelHeight: 580))`.
- `resizeToUnusableSendsNothing` — size 2×8 → redraw written with `columns: 8`, no `.resize` sent, later frames not drawn; growing back to 24×80 sends `.resize` again.
- `lateTimeoutIgnored`; `otherServerMessagesIgnored` (`.status`, `.listReply`); `writeFailureOnFrame` (`EIO` → `"casement: lost the terminal.\n"`, `restoreCount == 1`).
- [ ] **Step 2–4:** fail, implement, pass; `scripts/test.sh`.
- [ ] **Step 5: Commit** — `feat: draw live frames in the terminal`
- [ ] **Step 6: Flicker fallback (only if Task 23 reports flicker; same PR, before merge)** — frame *n* uses `FrameDrawing.imageIDs[n % 2]` (`[1, 2]`), placed first, then the previous id is deleted; exit writes `KittyGraphics.delete(imageID: 2) + TerminalControl.leaveSession(imageID: 1)`; resize deletes both. Test first: `alternatesImageIDs` (frames drawn with `i=1`, `i=2`, `i=1`; frames 2 and 3 end with `"\u{1B}_Ga=d,d=I,i=1,q=2\u{1B}\\"` and `"\u{1B}_Ga=d,d=I,i=2,q=2\u{1B}\\"`); update `exitPaths`. Commit `fix: alternate image ids to avoid flicker`; repeat Task 23 Part B check 2.

### Task 22: End-to-end test

**Files:**
- Modify: `Package.swift` — `.testTarget(name: "CasementEndToEndTests", dependencies: ["CasementCLI", "CasementAppCore", "CasementMac", "CasementPOSIX", "CasementCore", "CasementTestSupport"], …)`
- Create: `Tests/CasementTestSupport/PairTransport.swift` (`Transport` that makes `UnixSocket.pair()`, wraps one end as a CLI `ServerLink` and the other as an AppCore `Connection` through an `appEnd` closure, so PairTransport doesn't depend on CasementMac and the end-to-end target injects the production `SocketConnection`, runs `AppSession` with fakes on the far end, reports trusted `ServerFacts`); `Tests/CasementEndToEndTests/EndToEndTests.swift`

- [ ] **Step 1: Write the tests** (`.timeLimit(.minutes(1))`; real `MessageSocket`s, fake capture and verifier)
- `listEndToEnd` — `CLIRunner.run(["list"], …)` → `"42\tSafari\tGitHub\n"`.
- `showEndToEnd` — FakeTerminal feeds `ok`; FakeCapture delivers a 16×10 frame once started; the terminal receives that frame's drawing bytes; `"q"` → `.success`; far end: capture stopped, registry empty. (Fails on a half-duplex socket: the CLI is reading while it sends `.show`.)
- `deniedEndToEnd` — facts outside SSH → stderr is the SSH-session message.
- `windowClosedEndToEnd` — far end `sink.end(.windowClosed)` → `"casement: The window was closed.\n"`, terminal restored.
- [ ] **Step 2: Run** — focused run `--filter CasementEndToEndTests` → pass (a failure here is a bug in Tasks 7–21; fix it there with a test first).
- [ ] **Step 3: Commit** — `test: run CLI and app session end to end`

### Task 23: Acceptance (owner, remote)

**Files:**
- Create: `docs/spikes/app-filtered-capture.md` (E02-06), `docs/spikes/ssh-launch.md` (E02-05): Question, Setup (date, macOS on both Macs, terminal and version, network), Checks (check | expected | result | who), Findings, Consequences.

**Part A — controller, on the Mac, before handing over**
- [ ] `python3 -I scripts/build_app.py --configuration release --install`.
- [ ] `codesign -dv --verbose=4 ~/Applications/Casement.app` → `Identifier=org.vinnyt.casement`, `TeamIdentifier=6M4Q9X8ZTT`, `flags=0x10000(runtime)`; helper `Identifier=org.vinnyt.casement.cli`; `codesign -d --entitlements -` prints none for both; `codesign --verify --strict -R='<CLI requirement>' …/Contents/Helpers/casement` and `-R='<app requirement>' ~/Applications/Casement.app` → valid.
- [ ] The menu shows "Not sharing" and no "Screen Recording not granted" (the Task 0 grant survived).
- [ ] Refusals: in a local terminal, `~/Applications/Casement.app/Contents/Helpers/casement list` → the SSH-session message; `cp /bin/zsh /tmp/sshd-session && /tmp/sshd-session -c '~/Applications/Casement.app/Contents/Helpers/casement list'` → the SSH-session message; over `ssh localhost`, `.build/release/casement list` → the "signed by its developer" message.
- [ ] E02-05: quit Casement; `ssh localhost '~/Applications/Casement.app/Contents/Helpers/casement list'` → the app starts from its bundle path and the list prints within 5 s.
- [ ] If a Kitty-graphics terminal is available locally: `ssh localhost`, `casement show Safari` → live view; the menu shows `Safari — "…"   ssh 127.0.0.1 (this Mac)`; `q` → terminal restored, and the screen-recording indicator goes away.

**Part B — owner, from a second Mac (Ghostty, or iTerm2 3.7.9 or later)**

Run `ssh <you>@<the Mac>`, then `alias casement=~/Applications/Casement.app/Contents/Helpers/casement`. For each check, report what you saw.
1. `casement list` → one line per window with its id. Report the count and anything odd in the text.
2. `casement show Safari` (or any app with a window that changes on its own: a clock, a video, a loading page) → a title row and the window within 2 s, updating. Report how smooth it feels, and any flicker.
3. Press `q` → prompt back, cursor visible; type a long line → it wraps. Repeat with Ctrl-C. Report anything left on screen.
4. During a show, type `~.` to drop SSH; reconnect; `casement list` still works.
5. Two SSH windows, each running `casement show` on a different app → both live; quitting one leaves the other running.
6. In Terminal.app: `ssh` in, `casement show Safari` → the "doesn't support the Kitty graphics protocol" message, and the prompt works normally afterwards.
7. While showing Safari, in a second SSH window run `open -a TextEdit` (its window may cover Safari) → TextEdit doesn't appear in the pane. If a second display is attached, show a window that's on it → the right picture.
8. Show a TextEdit window, then in the second SSH window run `killall TextEdit` → the CLI prints "The window was closed." and restores the terminal.
9. Send back: both macOS versions, terminal and version, network (Wi-Fi or Ethernet, `ping` time), each check's result, and a screenshot of anything that looked wrong.

**Part C — controller**
- [ ] Record the results in the two spike docs; mark the E02-06 checks that need clicking on the Mac (menus, sheets, popovers, the recording indicator if Part A couldn't check it) as waiting for slice 2 or someone at the Mac. Apply Task 21 Step 6 if check 2 reported flicker.
- [ ] **Commit and open PR 5** — `docs: record slice 1 acceptance`. The PR body summarises each check and lists failures as follow-up issues.
