# Text sanitizer and wire protocol Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give CasementCore (1) a sanitizer that makes text from other apps safe to print in a terminal, and (2) the CLI↔app wire protocol: framing, every message type, version handshake, streaming decoder.

**Architecture:** Two independent folders in `Sources/CasementCore`: `Text/` (pure string functions) and `Wire/`. The wire format is binary framing (`UInt32` big-endian length, `UInt8` type) with a frozen binary `hello`, a binary `frame` whose pixels are handed over without copying, and JSON (`Codable`) bodies for all other control messages. A stateful `WireDecoder` accepts bytes in any chunking and enforces the handshake. Tickets: E03-08 (tasks 1–2), E03-01 (tasks 3–6).

**Tech Stack:** Swift 6.2 tools, Swift 6 language mode, Foundation only (`Data`, `JSONEncoder`/`JSONDecoder`), Swift Testing.

**Spec:** `docs/superpowers/specs/2026-11-30-casement-design.md` (sections "Protocol between CLI and app", "Security", "Engineering practices", "Testing"). Tickets: Vikunja CAS E03-01 (task 1409), E03-08 (task 1416).

## Global Constraints

- Swift 6 language mode, strict concurrency, `.treatAllWarnings(as: .error)`; macOS 15 minimum. No third-party dependencies.
- Swift Testing only (`@Suite`, `@Test("plain-English behaviour")`, `#expect`, `#require`); never XCTest.
- swift-format strict: line length 100, 4-space indent, no force unwrap / force try / implicitly unwrapped optionals, **every public declaration has a `///` doc comment**.
- SwiftLint strict: cyclomatic complexity ≤ 10, function body ≤ 50 lines.
- Coverage ≥ 95% lines for `CasementCore`. Full runs: `scripts/test.sh` (scrubs the environment). Focused runs: `env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" LANG=en_US.UTF-8 swift test --filter <Suite>` — never run SwiftPM with the full shell environment (it holds tokens, and SwiftPM prints and caches it). Never `--no-verify`.
- Named constants for every protocol value and limit; enums instead of boolean parameters; early returns; braces always.
- CasementCore has no GUI, capture or input APIs.
- Strings from other apps are never logged; frame contents and key events are never logged.
- Conventional Commits, signed commits, one PR per ticket: PR A = tasks 1–2 (`feat/e03-08-text-sanitizer`), PR B = tasks 3–6 (`feat/e03-01-wire-protocol`).

## Review Focus

1. A title containing a newline, tab, CR or U+2028/U+2029: expected to become a single space so the one-line title row never breaks (Task 1, `lineBreaksBecomeSpaces`).
2. Truncating inside a grapheme cluster (flag, ZWJ family, base + combining accent): expected never to split the cluster (Task 2, `neverSplitsClusters`).
3. A peer declaring a 60 MiB control message: expected to be rejected from the 5-byte header alone, before any body is buffered (Task 4, `oversizeControlRejectedEarly`).
4. Hostile counts inside the size limit (10 000 menu entries, list with 5 000 windows): expected `.malformed`, no crash, no unbounded work (Task 5, `countLimitsEnforced`).
5. Invalid UTF-8 in the binary `hello` release string or in a JSON body: expected `.malformed`, never a crash or replacement characters reaching the terminal (Task 4 `invalidUTF8Hello`, Task 5 `invalidUTF8Body`).

---

## File structure

```
Sources/CasementCore/
  Text/TextSanitizer.swift      sanitized(_:)            — strip controls/bidi
  Text/CellWidth.swift          CellWidth.of(_:), truncated(_:toCells:)
  Text/WideRanges.swift         generated Unicode 17 W+F table
  Text/TerminalText.swift       fitted(_:toCells:)       — sanitize, then truncate
  Wire/WireLimits.swift         every limit as a named constant
  Wire/WireError.swift          typed decode errors
  Wire/ByteReader.swift         bounds-checked big-endian reads
  Wire/ByteWriter.swift         big-endian writes
  Wire/MessageType.swift        UInt8 raw type codes
  Wire/Message.swift            Message enum + Hello
  Wire/ControlPayloads.swift    Codable payload structs + validation
  Wire/Frame.swift              Frame, PixelRect, binary layout
  Wire/WireEncoder.swift        encode(_:) -> [Data]
  Wire/WireDecoder.swift        streaming decoder with handshake state
Tests/CasementCoreTests/
  Text/TextSanitizerTests.swift, Text/CellWidthTests.swift,
  Text/TerminalTextTests.swift
  Wire/ByteReaderTests.swift, Wire/FramingTests.swift,
  Wire/ControlMessageTests.swift, Wire/FrameMessageTests.swift
```

## Wire format (decided here; Task 4 copies it into the spec)

```
every message:  length UInt32 BE  (bytes after this field; ≥ 1)
                type   UInt8      (MessageType)
                body   length-1 bytes
hello  (0x01, frozen forever): version UInt16 BE, releaseLength UInt16 BE, release UTF-8
frame  (0x07): windowID UInt32, sequence UInt64, width UInt32, height UInt32,
               bytesPerRow UInt32, rectCount UInt16, rects (x,y,w,h UInt32 each),
               pixels (height × bytesPerRow bytes, BGRA8)
others: body is JSON of the type's payload struct
```

Limits (`WireLimits`): `maxControlBytes = 1 << 20`, `maxFrameBytes = 64 << 20`, `maxFrameDimension = 8192`, `maxDirtyRects = 1024`, `maxStringBytes = 4096`, `maxListWindows = 4096`, `maxMenuEntries = 4096`, `maxMenuLevel = 16`, `headerBytes = 5`.

---

### Task 1: Text sanitizer

**Files:**
- Create: `Sources/CasementCore/Text/TextSanitizer.swift`
- Test: `Tests/CasementCoreTests/Text/TextSanitizerTests.swift`

**Interfaces:**
- Produces: `public enum TextSanitizer { public static func sanitized(_ text: String) -> String }`

- [ ] **Step 1: Write the failing tests** (hostile titles first)

```swift
@Suite("Text sanitizer")
struct TextSanitizerTests {
    @Test("plain text is unchanged")
    func plainUnchanged() { #expect(TextSanitizer.sanitized("Safari — GitHub") == "Safari — GitHub") }

    @Test("CSI escape sequence is made inert")
    func csiInert() {
        #expect(TextSanitizer.sanitized("a\u{1B}[2Jb") == "a[2Jb")
    }

    @Test("OSC 52 clipboard write is made inert")
    func osc52Inert() {
        let hostile = "x\u{1B}]52;c;ZXZpbA==\u{07}y"
        #expect(TextSanitizer.sanitized(hostile) == "x]52;c;ZXZpbA==y")
    }

    @Test("C1 controls including 8-bit CSI are removed")
    func c1Removed() {
        #expect(TextSanitizer.sanitized("a\u{9B}31mb\u{85}c\u{9D}d") == "a31mbcd")
    }

    @Test("NUL, BEL, BS and DEL are removed")
    func c0Removed() { #expect(TextSanitizer.sanitized("a\u{0}b\u{7}c\u{8}d\u{7F}e") == "abcde") }

    @Test("bidi overrides, isolates and marks are removed")
    func bidiRemoved() {
        let text = "a\u{202E}b\u{202A}\u{202B}\u{202C}\u{202D}c\u{2066}\u{2067}\u{2068}\u{2069}d\u{200E}\u{200F}\u{061C}e"
        #expect(TextSanitizer.sanitized(text) == "abcde")
    }

    @Test("line breaks and tabs become one space each")
    func lineBreaksBecomeSpaces() {
        #expect(TextSanitizer.sanitized("a\nb\rc\td\u{2028}e\u{2029}f") == "a b c d e f")
    }

    @Test("emoji, ZWJ sequences, flags and CJK survive")
    func wideTextSurvives() {
        let text = "家族 👨‍👩‍👧 🇯🇵 é 東京"
        #expect(TextSanitizer.sanitized(text) == text)
    }
}
```

- [ ] **Step 2: Run to verify failure** — `swift test --filter TextSanitizerTests` → compile error "cannot find 'TextSanitizer' in scope".

- [ ] **Step 3: Implement `TextSanitizer.sanitized(_:)`** — walk `unicodeScalars`; map U+0009, U+000A, U+000D, U+2028, U+2029 to U+0020; drop U+0000–U+001F, U+007F, U+0080–U+009F, U+200E, U+200F, U+061C, U+202A–U+202E, U+2066–U+2069; keep everything else (including U+200D ZWJ). Each range is a named constant.

- [ ] **Step 4: Run to verify pass** — `swift test --filter TextSanitizerTests` → all pass.

- [ ] **Step 5: Commit** — `feat: sanitize text from other apps before display`

### Task 2: Cell width and truncation

**Files:**
- Create: `Sources/CasementCore/Text/CellWidth.swift`
- Test: `Tests/CasementCoreTests/Text/CellWidthTests.swift`

**Interfaces:**
- Produces: `public enum CellWidth { public static func of(_ character: Character) -> Int; public static func of(_ text: String) -> Int; public static func truncated(_ text: String, toCells limit: Int) -> String }` — the ellipsis is `CellWidth.ellipsis = "…"` (1 cell).

- [ ] **Step 1: Write the failing tests**

```swift
@Suite("Cell width")
struct CellWidthTests {
    @Test("ASCII is one cell") func ascii() { #expect(CellWidth.of("abc") == 3) }
    @Test("CJK and Hangul are two cells") func cjk() { #expect(CellWidth.of("東京한") == 6) }
    @Test("emoji presentation is two cells") func emoji() { #expect(CellWidth.of("👍") == 2) }
    @Test("ZWJ family is one two-cell cluster") func zwj() { #expect(CellWidth.of("👨‍👩‍👧") == 2) }
    @Test("flag is two cells") func flag() { #expect(CellWidth.of("🇯🇵") == 2) }
    @Test("text + VS16 is two cells") func vs16() { #expect(CellWidth.of("❤\u{FE0F}") == 2) }
    @Test("combining accent adds nothing") func combining() { #expect(CellWidth.of("e\u{301}") == 1) }
    @Test("fullwidth forms are two cells") func fullwidth() { #expect(CellWidth.of("Ａ") == 2) }

    @Test("text that fits is unchanged")
    func fits() { #expect(CellWidth.truncated("Notes", toCells: 5) == "Notes") }

    @Test("long text ends with an ellipsis within the limit")
    func ellipsis() { #expect(CellWidth.truncated("Groceries", toCells: 5) == "Groc…") }

    @Test("a wide character that would cross the limit is dropped whole")
    func wideAtEdge() { #expect(CellWidth.truncated("ab東京", toCells: 4) == "ab…") }

    @Test("never splits clusters")
    func neverSplitsClusters() {
        #expect(CellWidth.truncated("a👨‍👩‍👧b", toCells: 3) == "a…")
        #expect(CellWidth.truncated("e\u{301}e\u{301}e\u{301}", toCells: 2) == "e\u{301}…")
    }

    @Test("zero or negative limit gives empty text")
    func zeroLimit() {
        #expect(CellWidth.truncated("abc", toCells: 0) == "")
        #expect(CellWidth.truncated("abc", toCells: -1) == "")
    }

    @Test("limit of one gives just the ellipsis") func one() { #expect(CellWidth.truncated("abc", toCells: 1) == "…") }
}
```

- [ ] **Step 2: Run to verify failure** — `swift test --filter CellWidthTests` → "cannot find 'CellWidth' in scope".

- [ ] **Step 3: Implement** — per `Character`: 2 if any scalar is U+FE0F, or the first scalar has `properties.isEmojiPresentation`, or is a regional indicator, or falls in the East Asian Wide/Fullwidth ranges (generated table, Unicode 17 W+F (see WideRanges.swift)); 0 if the first scalar's general category is nonspacing/enclosing mark or format; else 1. `truncated` keeps whole `Character`s while width + next ≤ limit − 1, then appends the ellipsis.

- [ ] **Step 4: Run to verify pass**, then `scripts/test.sh` (whole suite + coverage gate) → green.

- [ ] **Step 5: Commit, open PR A** — `feat: measure and truncate text by terminal cells`. PR body links E03-08; on merge mark CAS E03-08 done.

### Task 3: Bounds-checked byte reader and writer

**Files:**
- Create: `Sources/CasementCore/Wire/ByteReader.swift`, `Sources/CasementCore/Wire/ByteWriter.swift`, `Sources/CasementCore/Wire/WireError.swift`, `Sources/CasementCore/Wire/WireLimits.swift`, `Sources/CasementCore/Wire/MessageType.swift` (the full `MessageType` enum listed in Task 4's Interfaces; `WireError` needs it)
- Test: `Tests/CasementCoreTests/Wire/ByteReaderTests.swift`

**Interfaces:**
- Produces:
  - `struct ByteWriter { var data: Data; mutating func uint8(_:), uint16(_:), uint32(_:), uint64(_:), bytes(_ data: Data) }` (big-endian, internal)
  - `struct ByteReader { init(_ data: Data); var remaining: Int; mutating func uint8() throws(WireError) -> UInt8; uint16, uint32, uint64; mutating func bytes(_ count: Int) throws(WireError) -> Data /* slice, no copy */ }` (internal)
  - `public enum WireError: Error, Equatable, Sendable { case emptyMessage; case messageTooLarge(type: UInt8, length: Int); case unknownType(UInt8); case handshakeRequired; case unexpectedHandshake; case versionMismatch(peer: UInt16); case malformed(MessageType); case truncated(bytes: Int) }` — reader overruns throw `.truncated(bytes: neededMinusAvailable)`; callers map that to `.malformed(type)`.
  - `public enum WireLimits` with the constants listed under "Wire format".

- [ ] **Step 1: Write the failing tests** — `writesBigEndian` (`uint16(0x0102)` → `[1, 2]`; `uint32(0x01020304)` → `[1,2,3,4]`; `uint64(1)` → seven zeros then 1); `readsWhatWasWritten` (round trip of all four widths); `readPastEndThrows` (`ByteReader(Data([1])).uint16()` throws `WireError.truncated(bytes: 1)`); `bytesIsASliceNotACopy` (reading 3 bytes from a 10-byte buffer returns `Data` whose `startIndex` is the offset within the original, i.e. not 0 — a slice); `negativeCountThrows` (`bytes(-1)` throws `.truncated(bytes: 0)`... implementer picks `.truncated(bytes: 0)`; the test pins it).

- [ ] **Step 2: Run to verify failure** — `swift test --filter ByteReaderTests` → missing types.

- [ ] **Step 3: Implement** — typed throws (`throws(WireError)`); assemble integers byte by byte (no unaligned `load`), no `unsafe` pointers.

- [ ] **Step 4: Run to verify pass.**

- [ ] **Step 5: Commit** — `feat: add bounds-checked big-endian byte reader`

### Task 4: Framing, hello and the handshake (malformed cases first)

**Files:**
- Create: `Sources/CasementCore/Wire/Message.swift`, `Sources/CasementCore/Wire/WireEncoder.swift`, `Sources/CasementCore/Wire/WireDecoder.swift`
- Modify: `docs/superpowers/specs/2026-11-30-casement-design.md` — add the "Wire format" block above under "Protocol between CLI and app"
- Test: `Tests/CasementCoreTests/Wire/FramingTests.swift`

**Interfaces:**
- Consumes: Task 3.
- Produces:
  - (created in Task 3) `public enum MessageType: UInt8, Sendable { case hello = 0x01, listRequest = 0x02, listReply = 0x03, launch = 0x04, show = 0x05, hide = 0x06, frame = 0x07, input = 0x08, resize = 0x09, menuRequest = 0x0A, menuReply = 0x0B, menuPress = 0x0C, status = 0x0D, error = 0x0E }`
  - `public struct Hello: Equatable, Sendable { public let version: UInt16; public let release: String; public static let current: Hello /* CasementVersion values */ }`
  - `public enum Message: Equatable, Sendable { case hello(Hello) … }` — this task adds only `.hello`; tasks 5–6 add the rest. `var type: MessageType`.
  - `public enum WireEncoder { public static func encode(_ message: Message) throws(WireError) -> [Data] }` — returns segments to write in order (one segment except frames).
  - `public struct WireDecoder { public init(expecting version: UInt16 = CasementVersion.protocolVersion); public mutating func append(_ bytes: Data); public mutating func next() throws(WireError) -> Message?; public func finish() throws(WireError) }` — `next()` returns `nil` until a whole message is buffered; `finish()` throws `.truncated(bytes:)` if bytes are left over when the stream ends. After a thrown error the decoder is poisoned: every later `next()` rethrows the same error.

- [ ] **Step 1: Write the failing malformed-input tests first**

```swift
@Suite("Wire framing")
struct FramingTests {
    // helper: header(length: UInt32, type: UInt8) -> Data, helloBytes(version:release:) -> Data

    @Test("zero length is rejected") func zeroLength() { /* append header(length: 0…) → next() throws .emptyMessage */ }
    @Test("unknown type is rejected") func unknownType() { /* type 0xFF → .unknownType(0xFF) */ }

    @Test("oversize control message is rejected from the header alone")
    func oversizeControlRejectedEarly() {
        var decoder = WireDecoder()
        decoder.append(header(length: 60 << 20, type: MessageType.listReply.rawValue))
        #expect(throws: WireError.messageTooLarge(type: 0x03, length: 60 << 20)) { try decoder.next() }
    }

    @Test("frame larger than the frame limit is rejected") func oversizeFrame() { /* length maxFrameBytes + 1, type 0x07 */ }
    @Test("first message must be hello") func handshakeRequired() { /* listRequest first → .handshakeRequired */ }
    @Test("wrong version is reported with the peer's version") func versionMismatch() { /* hello v2 → .versionMismatch(peer: 2) */ }
    @Test("second hello is rejected") func unexpectedHandshake() { /* hello, hello → .unexpectedHandshake */ }
    @Test("hello with a short body is malformed") func shortHello() { /* body [0x00] → .malformed(.hello) */ }
    @Test("hello with invalid UTF-8 is malformed") func invalidUTF8Hello() { /* release bytes [0xC3, 0x28] → .malformed(.hello) */ }
    @Test("hello with trailing bytes is malformed") func trailingBytes() { /* valid hello + 1 extra body byte */ }
    @Test("leftover bytes at end of stream are truncation") func finishTruncated() { /* append 3 bytes, finish() throws .truncated(bytes: 3) */ }
    @Test("after an error the decoder stays failed") func poisoned() { /* unknown type, then valid hello: next() still throws .unknownType */ }
}
```

- [ ] **Step 2: Run to verify failure** — `swift test --filter FramingTests` → missing types.

- [ ] **Step 3: Add the happy-path tests**

```swift
    @Test("hello round-trips") func helloRoundTrip() {
        var decoder = WireDecoder()
        for segment in try WireEncoder.encode(.hello(.current)) { decoder.append(segment) }
        #expect(try decoder.next() == .hello(.current))
        #expect(try decoder.next() == nil)
    }
    @Test("a message split into single bytes decodes") func byteByByte() { /* append encoded hello one byte at a time; next() is nil until the last byte */ }
    @Test("bytes after a whole message stay buffered") func remainderStaysBuffered() { /* hello + the first 3 bytes of another header in one append: next() == .hello(.current), then next() == nil */ }
    @Test("current hello carries the build's versions") func currentHello() { #expect(Hello.current == Hello(version: 1, release: "0.1.0-dev")) }
```

- [ ] **Step 4: Implement** — decoder keeps `buffer: Data` and `state` (`awaitingHello`, `ready`, `failed(WireError)`). Read the 5-byte header first; check per-type limit (`maxFrameBytes` for `.frame`, `maxControlBytes` otherwise) before waiting for the body. When the message ends exactly at the buffer end, move the buffer out instead of slicing (no copy for large frames); otherwise take a slice and drop the consumed prefix. Encoder rejects a `release` over `maxStringBytes` with `.malformed(.hello)`.

- [ ] **Step 5: Run to verify pass** — `swift test --filter FramingTests`.

- [ ] **Step 6: Copy the "Wire format" block into the spec** under "Protocol between CLI and app" and remove "Wire format" from "Left to the builder".

- [ ] **Step 7: Commit** — `feat: frame wire messages and enforce the version handshake`

### Task 5: Control messages (JSON payloads)

**Files:**
- Create: `Sources/CasementCore/Wire/ControlPayloads.swift`
- Modify: `Sources/CasementCore/Wire/Message.swift`, `WireEncoder.swift`, `WireDecoder.swift`
- Test: `Tests/CasementCoreTests/Wire/ControlMessageTests.swift`

**Interfaces:**
- Consumes: Tasks 3–4.
- Produces (all `public`, `Codable, Equatable, Sendable`, documented):
  - `AppEntry { pid: Int32; bundleID: String; name: String; windows: [WindowEntry] }`, `WindowEntry { id: UInt32; title: String; width: UInt32; height: UInt32 }`
  - `PaneSize { windowID: UInt32; pixelWidth: UInt32; pixelHeight: UInt32 }` (used by `show` and `resize`)
  - `InputEvent` enum: `.key(KeyEvent)`, `.mouse(MouseEvent)`; `KeyEvent { windowID: UInt32; keyCode: UInt16?; text: String; modifiers: Modifiers; phase: KeyPhase }`; `Modifiers: OptionSet, Codable { rawValue: UInt8; shift, control, option, command }`; `KeyPhase: String { down, up }`; `MouseEvent { windowID: UInt32; x: Double; y: Double; button: MouseButton; action: MouseAction; scrollX: Int16; scrollY: Int16; modifiers: Modifiers }`; `MouseButton { none, left, right, middle }`; `MouseAction { move, down, up, drag, scroll }`
  - `MenuEntry { level: UInt8; title: String; isEnabled: Bool }` (flat pre-order list); `MenuReply { windowID: UInt32; entries: [MenuEntry] }`; `MenuPress { windowID: UInt32; index: UInt32 }`
  - `Status { remoteViewing: RemoteViewing; screenRecording: Permission; accessibility: Permission }`, `RemoteViewing { allowed, disallowed }`, `Permission { granted, denied }`
  - `ErrorReply { code: ErrorCode; message: String }`, `ErrorCode: String { versionMismatch, notAllowed, permissionMissing, noSuchWindow, noSuchApp, malformed, internal }`
  - `Message` gains: `.listRequest`, `.listReply([AppEntry])`, `.launch(name: String)`, `.show(PaneSize)`, `.hide(windowID: UInt32)`, `.input(InputEvent)`, `.resize(PaneSize)`, `.menuRequest(windowID: UInt32)`, `.menuReply(MenuReply)`, `.menuPress(MenuPress)`, `.status(Status)`, `.error(ErrorReply)`. Body-less types (`listRequest`) have an empty body (length 1).
  - Validation (`validate() throws(WireError)` per payload, run after decode **and** before encode): every string ≤ `maxStringBytes` UTF-8 bytes; total windows ≤ `maxListWindows`; menu entries ≤ `maxMenuEntries`, `level` ≤ `maxMenuLevel`, first entry level 0, each level ≤ previous + 1; `x`, `y` finite.

- [ ] **Step 1: Write the failing tests** — one parameterised round-trip test over a sample of every new case (`@Test(arguments: [Message])`, each encoded then decoded after a hello, expected equal); malformed: `invalidJSON` (body `{`), `wrongShape` (valid JSON of another payload), `invalidUTF8Body` (bytes `[0xFF]`), `countLimitsEnforced` (menu with 4 097 entries; list with 5 000 windows → `.malformed(.menuReply)` / `.malformed(.listReply)`), `menuLevelsValidated` (first level 1; jump 0→2; level 17), `longStringRejected` (title of 4 097 bytes), `nonFiniteMouseRejected` (`x: .nan`), `encoderValidatesToo` (encoding an over-limit menu throws `.malformed(.menuReply)`), `bodyForBodylessType` (`listRequest` with a 1-byte body → `.malformed(.listRequest)`), `manyInOneRead` (hello + listRequest + status in one `append` → three messages in order).

- [ ] **Step 2: Run to verify failure.**

- [ ] **Step 3: Implement** — one `JSONEncoder`/`JSONDecoder` per call (no shared mutable state); map any `DecodingError` to `.malformed(type)`. Keep `switch` dispatch small by routing per type through a table or helper functions so each function stays under complexity 10.

- [ ] **Step 4: Run to verify pass**, then `scripts/test.sh`.

- [ ] **Step 5: Commit** — `feat: encode and decode control messages`

### Task 6: Frame messages

**Files:**
- Create: `Sources/CasementCore/Wire/Frame.swift`
- Modify: `Message.swift`, `WireEncoder.swift`, `WireDecoder.swift`
- Test: `Tests/CasementCoreTests/Wire/FrameMessageTests.swift`

**Interfaces:**
- Consumes: Tasks 3–4.
- Produces: `public struct PixelRect: Equatable, Sendable { x, y, width, height: UInt32 }`; `public struct Frame: Equatable, Sendable { windowID: UInt32; sequence: UInt64; width: UInt32; height: UInt32; bytesPerRow: UInt32; dirtyRects: [PixelRect]; pixels: Data }` (BGRA8, documented); `Message.frame(Frame)`. `WireEncoder.encode(.frame)` returns `[headerAndMeta, pixels]` so the pixel buffer is never copied by the encoder.

- [ ] **Step 1: Write the failing tests** — `frameRoundTrip` (4×2 frame, bytesPerRow 16, one dirty rect, distinct pixel bytes); `encoderDoesNotCopyPixels` (second segment `==` the input pixels and has the same count; first segment length = 5 + 26 + 16 × rects); malformed, each `.malformed(.frame)`: `zeroWidth`, `overMaxDimension` (8193), `rowTooShort` (bytesPerRow < width × 4), `pixelCountMismatch` (one byte short and one byte long), `rectOutsideFrame` (x + width > frame width, and overflow-shaped `x = UInt32.max`), `tooManyRects` (1 025); `largeFrameByChunks` (a 1920×1080 frame appended in 64 KiB chunks decodes and equals the original).

- [ ] **Step 2: Run to verify failure.**

- [ ] **Step 3: Implement** — validate width/height ≤ `maxFrameDimension` before any multiplication; compute sizes in `Int` (64-bit, no overflow after that check); rect bounds with `x <= width && rect.width <= width - x` (no addition overflow). Pixels are `reader.bytes(count)` (a slice).

- [ ] **Step 4: Run to verify pass**, then `scripts/test.sh` → green, coverage ≥ 95%.

- [ ] **Step 5: Commit, open PR B** — `feat: send window frames over the wire`. PR body links E03-01; on merge mark CAS E03-01 done and note E03-10 and E06-02 are unblocked.
