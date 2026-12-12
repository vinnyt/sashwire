# Splits, increment 2: protocol 2 and several shares — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task, with a fresh Opus implementer and a fresh Opus reviewer for each task and a whole-branch review at the end of each pull request. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Protocol 2 on the wire (request ids, keyed errors, `raise`), the
CLI matching the app's answers by id and key with nothing held behind a
launch, and an app session that shares several windows at once and
raises a shared window on request. A one-pane run looks as it does in
1.1.

**Architecture:** Two pull requests from one plan. **2a** (Tasks 1–5)
changes every byte: `RequestID` and `ErrorKey` in SashwireCore, ids in
the request and reply messages, `raise` decoded (and ignored by the
app), protocol version 2; the app echoes ids and keys its errors; the
CLI numbers its requests in `AppLink`, routes every server message
through one entry point by id and key, and stops holding sends while a
launch waits. **2b** (Tasks 6–7) is app only: `SessionState` keeps its
shares by window id, and `raise` runs the injector's focus steps for a
shared window.

**Tech Stack:** Swift 6, Swift Testing, SwiftPM; JSON bodies through
`JSONEncoder` with sorted keys.

**Spec:** `docs/superpowers/specs/2026-12-11-splits-design.md`:
Increments, item 2; Protocol 2 (On the wire, Versions, The app, and The
CLI's Requests and errors); Window fitting with splits; Security;
Constraints. The main design's Protocol section
(`docs/superpowers/specs/2026-11-30-casement-design.md`, "Protocol
between CLI and app") changes with this increment.

## Global Constraints

- AGENTS.md and `docs/TESTING.md`: TDD, with each test seen failing first
  (a compile error for a missing symbol counts); Swift Testing only
  (`@Test`, `#expect`, `#require`); no warnings and none silenced; no
  force unwraps, `try!` or implicitly unwrapped optionals; original code
  only; `scripts/test.sh` must pass with ≥ 95% line coverage per module.
- SwiftLint `strict: true`: files ≤ 400 lines, type bodies ≤ 250,
  function bodies ≤ 50, complexity ≤ 10, test files included. At the
  limit: `ShareController.swift` 400 and `InputInjector.swift` 400
  (Tasks 3 and 7 make room first); near it: `ShowFlow+Switch.swift` 371,
  `AppSession.swift` 369, `ShowFlow.swift` 361.
- Security: request ids are only echoed by the app; `raise` acts only
  for a window the session shares, under input's gates, posting no
  event. Never log keystrokes or window contents; logs hold only
  `SessionEvent`s. Strings from another app still reach the terminal
  only through `TerminalText.fitted(_:toCells:)`.
- Spec wire values, verbatim: hello version 2, layout unchanged;
  `listRequest` and `appsRequest` `{"requestID": n}`; `launch`,
  `menuRequest` payload + `requestID`; `listReply`, `appsReply`,
  `launchReply`, `menuReply` `{"requestID": n, …}`; `error` + `requestID`
  when it refuses a request, + `windowID` when it is about a window;
  `raise` new, `0x13`, `{"windowID": w}`; `show`, `resize`, `hide`,
  `input`, `frame`, `status`, `clientInfo` unchanged.
- Version messages, verbatim (already in `CLIFailure.versionMessage`):
  "Sashwire.app is older than this sashwire (protocol 1 vs 2). Quit
  Sashwire.app and open it again." and "this sashwire is older than
  Sashwire.app (protocol 1 vs 2). Use
  Sashwire.app/Contents/Helpers/sashwire or reinstall the command-line
  tool."
- `main` stays releasable after each pull request. Splits stay off; no
  key changes. A one-pane run's terminal output stays 1.1's except for
  the owner-confirm defaults below: `OnePaneOutputTests`' expected bytes
  never change (the messages it pushes and expects gain ids).
- 1.1's behaviour tests keep their names and assertions, except: ids
  added to messages (mechanical), errors gaining their key (mechanical),
  and the tests each task lists by name as replaced or changed, with the
  reason.
- "Run `<Suite>`" means
  `env -i HOME="$HOME" PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin LANG=en_US.UTF-8 TMPDIR="$(getconf DARWIN_USER_TEMP_DIR)" swift test --filter <Suite>`.
  A pass prints `Test run with … passed`. Never print the environment.
  Long output goes to a file under `.superpowers/`; read its tail.
- Tracked files and commit messages contain no `#` followed by a digit
  (write "issue 15"), no issue or pull URLs of this repository, and no
  local user names, host names or home paths
  (`scripts/test_public_tree.py`; before each commit, the staged diff
  is checked with the command in `.superpowers/agent-rules.md`).
- Commits: Conventional Commits, subject ≤ 50 characters, imperative,
  body wrapped at 72, signed, never `--no-verify`. One commit per task.
  Every message ends, after a blank line, with exactly:
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` and
  `Claude-Session: https://claude.ai/code/session_01QdLAKTVyeoSjbkpUKLzShJ`.
- Line numbers in this plan may be stale; find code by symbol name.

## Decisions (made in this plan; open to change)

- **Two pull requests, one file.** 2a = Tasks 1–5, 2b = Tasks 6–7. 2a
  carries every byte of protocol 2 and the version bump, so `main` can
  ship after it with no half-protocol; 2b changes no byte and no CLI
  code, so it needs no version and a 2a CLI works with a 2b app. The
  spec allows 2a (ids, keyed errors) and 2b (several shares, `raise`);
  `raise`'s bytes move into 2a for that reason. Reviewers get a wire and
  CLI diff, then an app-concurrency diff. One file, as both share these
  constraints, decisions and Review Focus.
- **Request ids.** `RequestID` wraps a `UInt32` and is a bare JSON
  number. Any `UInt32` decodes, 0 included, and the app echoes it; a
  negative, fractional, too large, string or null `requestID` is
  `.malformed(type)`. The CLI's ids start at 1 per run and use wrapping
  addition, so they never trap.
- **Bodies.** A request or reply body is its payload's JSON object with
  `requestID` added beside the payload's keys (one generic
  `Requested<Payload>` that encodes the payload, then adds its key to the
  same keyed container; it decodes both from one object). `listRequest`
  and `appsRequest` are `Requested<NoFields>`. An empty body, as protocol
  1 sent, is malformed.
- **Keyed errors.** `ErrorReply` gains `key: ErrorKey?`, written as
  `requestID` or `windowID` and left out when nil, so an unkeyed error is
  protocol 1's bytes. An error with both is malformed, and so is a key
  whose value is `null`: a key present must hold a `UInt32`. The app keys
  at the send site: `SessionReplies` constants stay unkeyed. A
  `menuRequest` is refused under its request id; a `menuPress` under its
  window id.
- **One-shot commands** (`list`, `launch`, the lookup `show` starts
  with) check that the reply names their request; any other id is
  `.unexpectedReply`. An error of any key still throws `.server`: nothing
  else is out.
- **Routing in the CLI.** Task 4's table. An unkeyed error after the
  handshake ends the run with its message, as the spec says. A reply
  whose type doesn't match the request its id names answers that request
  and is dropped. A list refused after the shown window's first frame
  with a code other than `.permissionMissing` is handled as `.internal`
  is (1.1 sends no other code for a list), except while the session
  waits for the app's new window: then the list was the wait's, and the
  picker opens with the closed notice (`pickAfterClose`).
- **Shares by window id.** `SessionState` keeps `[UInt32: ActiveShare]`.
  `install` of a window the session already shares is refused and the
  share comes back for the caller to stop, as once the session is ending
  (defensive: `show` routes such a window to `resize` first). The
  teardown stops every share in one task group, then logs the end and
  closes the connection.
- **`raise`.** `InputInjector.raise()` takes a press's focus steps
  (check, raise, then up to 10 × (pause 20 ms, check)) within
  `focusBudget` (300 ms) and posts nothing; it returns `nil` once
  focused, or the `DropReason`. The session discards that: `raise` gets
  no reply, reports no refusal and wakes no tracker.
- **Left to the builder, touched here:**
  - `show` stays on the app's request loop (builder's call: nothing is
    measured yet, and on the loop a `show` of a window can't race its own
    start).
  - The new message's name is `raise` (builder's call: the spec's table
    names it so).
- **Owner to confirm:**
  - A refused hint list still takes the shown window to the picker, as in
    1.1: `.internal` opens it with Esc going back, `.permissionMissing`
    with Esc quitting (default; owner to confirm).
  - The window list refreshes on its ticker while a launch waits; 1.1
    froze it until the launch's answer, up to 20 s (default; owner to
    confirm).
  - A launch of another app chosen while one starts goes out at once,
    and the app's refusal, "Sashwire.app is already starting an app.",
    shows in the launch list's header; 1.1 held it until the first was
    answered (default; owner to confirm). The same app chosen again
    while it starts isn't launched again: the list goes on starting it,
    and the first launch's answer shows its window, as in 1.1.

## Review Focus

1. Hostile ids: an error with both `requestID` and `windowID`; a request
   or reply with no `requestID`; an id that is negative, fractional,
   over `UInt32.max`, a string or null; protocol 1's empty `listRequest`
   body. Each is malformed; id 0 decodes and is echoed (Tasks 1, 2).
2. Late answers after the pane moved on: a share's end for a window
   already left, arriving in the picker or over another window, changes
   nothing. A late list reply or list refusal answers the one list
   request out, whoever asked: over another window a reply counts that
   window's app's new windows for the hint, which is harmless and as in
   1.1, and a refusal goes to `listRefused`, as the routing table says
   (Task 4).
3. An app error with neither id after the handshake, from a broken or
   hostile app, ends the run with its message; it is never taken as some
   window's (Task 4).
4. The largest id still fits: a window list or apps list cut to one
   control message still encodes with `requestID` 4294967295 (Task 2).
5. A teardown while a second share is still starting, and Stop all
   sharing with two shares: every capture stopped once, every window put
   back, one keyed error per share, the connection closed once (Task 6).

## File map

| File | Responsibility | Task |
|---|---|---|
| `Sources/SashwireCore/Wire/RequestKeys.swift` (new) | `RequestID`, `ErrorKey`, `ErrorReply`'s keyed coding; `Requested`, `NoFields` | 1, 2 |
| `Sources/SashwireCore/Wire/ControlPayloads.swift` | `ErrorReply.key` | 1 |
| `Sources/SashwireCore/Wire/Message.swift`, `MessageType.swift`, `WireDecoder.swift` | `raise`; ids in cases and bodies | 1, 2 |
| `Sources/SashwireCore/SashwireVersion.swift` | `protocolVersion = 2` | 2 |
| `Tests/SashwireCoreTests/Wire/RequestIDMessageTests.swift` (new) | Protocol 2 bytes and hostile bodies | 1, 2 |
| `Sources/SashwireAppCore/AppSession.swift` | Echo ids; key refusals; route `raise` | 1, 2, 3, 6, 7 |
| `Sources/SashwireAppCore/LaunchRunner.swift` | Answers under the launch's id | 2, 3 |
| `Sources/SashwireAppCore/ListReplyBudget.swift`, `InstalledAppList.swift` | Fit with the largest id | 2 |
| `Sources/SashwireAppCore/SharePlanner.swift` (new) | Checks and placement before a share starts | 3 |
| `Sources/SashwireAppCore/ShareController.swift` | Keyed ends and refusals; several shares; `raise` | 3, 6, 7 |
| `Sources/SashwireAppCore/SessionState.swift` | Shares by window id; teardown of all | 6 |
| `Sources/SashwireAppCore/FocusCheck.swift`, `InputInjector.swift` | `FocusStep` moved; `raise()` | 7 |
| `Sources/SashwireCLI/AppLink.swift` | `nextRequestID()`; one-shots check ids | 2 |
| `Sources/SashwireCLI/PickerRequests.swift` | Requests by id; then no hold | 2, 4, 5 |
| `Sources/SashwireCLI/ShowFlow+Replies.swift` (new) | `handleServerMessage`: replies and errors by id and key | 4 |
| `Sources/SashwireCLI/ShowFlow+Switch.swift`, `+Picker.swift`, `+Launch.swift`, `+Loop.swift`, `+Cleanup.swift` | Call sites; `listRefused`; tick rule; cleanup | 2, 4, 5 |
| `Tests/SashwireTestSupport/FakeWindowResizers.swift` (new), `FakeCapture.swift` | Several windows to fit; one start released at a time | 6 |
| `docs/superpowers/specs/2026-11-30-casement-design.md` | Protocol section | 5, 6, 7 |

---

### Task 1: Request ids, keyed errors and `raise` in SashwireCore

Additive: nothing sends an id or a key yet, and the app ignores `raise`.

**Files:**
- Create: `Sources/SashwireCore/Wire/RequestKeys.swift`
- Modify: `Sources/SashwireCore/Wire/ControlPayloads.swift` (`ErrorReply`),
  `Sources/SashwireCore/Wire/Message.swift` (case, `type`, `jsonPayload`,
  `jsonDecoders`), `Sources/SashwireCore/Wire/MessageType.swift`,
  `Sources/SashwireAppCore/AppSession.swift` (`handle(_:)`)
- Test: `Tests/SashwireCoreTests/Wire/RequestIDMessageTests.swift` (new),
  `Tests/SashwireCoreTests/Wire/WireConstantsTests.swift`,
  `Tests/SashwireCoreTests/Wire/WireRandom.swift` (a maker for `raise`),
  `Tests/SashwireAppCoreTests/AppSessionTests+Menus.swift` (the ignore
  test)

**Interfaces:**
- Consumes: nothing new.
- Produces (new public API in SashwireCore):
  - `public struct RequestID: Hashable, Sendable, Codable, ExpressibleByIntegerLiteral`
    with `public let value: UInt32`, `public init(_ value: UInt32)`,
    `public init(integerLiteral value: UInt32)` and
    `public static let largest = RequestID(UInt32.max)`; coded as a bare
    number (single-value container).
  - `public enum ErrorKey: Hashable, Sendable { case request(RequestID); case window(UInt32) }`
  - `ErrorReply`: `public let key: ErrorKey?`;
    `public init(code: ErrorCode, message: String, key: ErrorKey? = nil)`;
    `public func keyed(_ key: ErrorKey) -> ErrorReply`;
    `public var unkeyed: ErrorReply`. Its `init(from:)` and
    `encode(to:)` live in an extension in `RequestKeys.swift`, with a
    private `CodingKeys` of `code`, `message`, `requestID`, `windowID`.
  - `Message.raise(windowID: UInt32)`; `MessageType.raise = 0x13`; body
    `WindowRef`.
- Visibility changes: none.

- [ ] **Step 1: Write the failing tests**

In `RequestIDMessageTests.swift` (`@Suite("Protocol 2: ids and keyed errors")`),
using `framed(type:body:)`, `expectMalformed(_:_:)` and
`expectRoundTrip(_:)` from `WireTestSupport.swift`:

```swift
@Test("an error's id is written beside its code and message", arguments: [
    (ErrorReply(code: .noSuchWindow, message: "gone", key: .window(42)),
     #"{"code":"noSuchWindow","message":"gone","windowID":42}"#),
    (ErrorReply(code: .internal, message: "busy", key: .request(7)),
     #"{"code":"internal","message":"busy","requestID":7}"#),
    (ErrorReply(code: .internal, message: "busy"), #"{"code":"internal","message":"busy"}"#),
])
func errorBodies(reply: ErrorReply, body: String) throws {
    #expect(Data(try WireEncoder.encode(.error(reply)).joined()) == framed(type: .error, body: Data(body.utf8)))
    try expectRoundTrip(.error(reply))
}

// Review Focus 1.
@Test("an error naming both a request and a window is malformed")
// expectMalformed(framed(type: .error,
//   body: {"code":"internal","message":"x","requestID":1,"windowID":2}), .error)

// Review Focus 1.
@Test("an error id that isn't a UInt32 is malformed", arguments: ["-1", "1.5", "4294967296", #""7""#])
// for each key in ["requestID", "windowID"]:
//   expectMalformed(framed(type: .error, body: {"code":"internal","message":"x","<key>":<arg>}), .error)

@Test("raise names its window, as type 0x13")
// Data(WireEncoder.encode(.raise(windowID: 42)).joined()) == framed(type: .raise, body: {"windowID":42});
// expectRoundTrip(.raise(windowID: 42))

@Test("keyed and unkeyed change only the key")
// let reply = ErrorReply(code: .internal, message: "x")
// #expect(reply.keyed(.window(3)).key == .window(3))
// #expect(reply.keyed(.request(9)).unkeyed == reply)
// #expect(reply.keyed(.window(3)).code == .internal && reply.keyed(.window(3)).message == "x")
```

In `WireConstantsTests`, the type-code table gains `(.raise, 0x13)`.

In `AppSessionTests+Menus.swift`:

```swift
@Test("raise is accepted and changes nothing")
func raiseIgnored() async {
    let rig = Rig([.show(Rig.pane), .raise(windowID: 42)])
    await rig.session.run()
    #expect(rig.connection.sent == [.hello(.current)])
    #expect(rig.focus.calls.isEmpty)
    #expect(rig.log.events == [.started, .sharing(windowID: 42), .stoppedSharing(windowID: 42), .ended(.peerClosed)])
}
```

- [ ] **Step 2: Run them to see them fail**

Run `RequestIDMessageTests`. Expected: compile errors (`key`, `ErrorKey`,
`.raise` don't exist).

- [ ] **Step 3: Implement the types, the `raise` case and its body**

`ErrorReply.init(from:)` throws `DecodingError.dataCorrupted` when both
ids are present (`JSONPayload.decoded` turns it into `.malformed(.error)`).
In `AppSession.handle(_:)`, `.raise` returns nil with a comment that it is
accepted and does nothing yet. Add a `raise` maker to
`WireRandom.messageMakers`. Every other exhaustive switch over `Message`
gains the case as the compiler asks: in the CLI it is a message it
ignores.

- [ ] **Step 4: Run them to see them pass**

Run `SashwireCoreTests`, then `AppSessionTests`. Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources Tests
git commit -m "feat: add request ids, keyed errors and raise"
```

---

### Task 2: Requests and replies carry ids (protocol 2)

The big mechanical task. The app echoes ids and the CLI numbers its
requests, but the CLI session still matches replies by order (Task 4
changes that). Tests already push the ids the CLI sent, so Task 4 needn't
touch them again.

**Files:**
- Modify: `Sources/SashwireCore/SashwireVersion.swift`,
  `Sources/SashwireCore/Wire/Message.swift`,
  `Sources/SashwireCore/Wire/WireDecoder.swift` (`decodeBody`; delete
  `bodyless`), `Sources/SashwireCore/Wire/RequestKeys.swift` (add
  `Requested`, `NoFields`),
  `Sources/SashwireAppCore/AppSession.swift`,
  `Sources/SashwireAppCore/LaunchRunner.swift`,
  `Sources/SashwireAppCore/ListReplyBudget.swift` (`encodedBytes`),
  `Sources/SashwireAppCore/InstalledAppList.swift` (`encodes`),
  `Sources/SashwireAppCore/CatalogFilter.swift` (doc of `apps(from:excludingBundleID:)`),
  `Sources/SashwireCLI/AppLink.swift`,
  `Sources/SashwireCLI/PickerRequests.swift` (`Kind`),
  `Sources/SashwireCLI/ShowFlow+Launch.swift` (`ask`), and the CLI's
  patterns on the changed cases
- Test: `RequestIDMessageTests.swift`, `ControlMessageTests.swift`,
  `InstalledAppMessageTests.swift`, `WireRandom.swift`,
  `SashwireVersionTests`, `FramingTests`/`MessageSocketTests` (another
  version is 1), `AppSessionTests.swift` and its extensions,
  `CatalogFilterTests.swift`, `InstalledAppListTests.swift`,
  `AppLinkTests.swift`, `CLIFailureTests.swift`, `ConnectorCheckTests.swift`,
  `ListFlowTests.swift`, `PickerRig.swift`, and every test naming a
  changed case

**Interfaces:**
- Consumes: Task 1's `RequestID`.
- Produces:
  - `Message` cases (id first): `.listRequest(RequestID)`,
    `.appsRequest(RequestID)`, `.launch(RequestID, LaunchTarget)`,
    `.menuRequest(RequestID, windowID: UInt32)`,
    `.listReply(RequestID, [AppEntry])`,
    `.appsReply(RequestID, [InstalledApp])`,
    `.launchReply(RequestID, AppEntry)`,
    `.menuReply(RequestID, MenuReply)`.
  - Internal in SashwireCore: `struct Requested<Payload: JSONPayload>: JSONPayload`
    (`requestID: RequestID`, `payload: Payload`; `validate()` validates
    the payload) and `struct NoFields: JSONPayload`.
  - `SashwireVersion.protocolVersion = 2`.
  - `LaunchRunner.run(_ target: LaunchTarget, answering id: RequestID) async -> Message?`
  - `AppLink.nextRequestID() -> RequestID` (actor-isolated): 1, 2, 3…
    in each run. `windows()`, `installedApps()` and `launch(_:)` send
    the next id and throw `.unexpectedReply` for a reply naming another.
  - `PickerRequests.Kind.message(_ id: RequestID) -> Message` replaces
    `message`; `Kind.init?(_:)` matches a case whatever its id.
  - `ShowFlow.ask(_:_:)` takes `await link.nextRequestID()` and sends
    `kind.message(id)` through `send(_:_:)` as before.
- Visibility changes: none.

- [ ] **Step 1: Write the failing tests**

In `RequestIDMessageTests.swift`, with
`let notes = LaunchTarget(bundleID: "com.apple.Notes", folder: .system, fileName: "Notes.app")`:

```swift
@Test("requests and replies carry their id beside their payload", arguments: [
    (Message.listRequest(7), MessageType.listRequest, #"{"requestID":7}"#),
    (.appsRequest(8), .appsRequest, #"{"requestID":8}"#),
    (.launch(3, notes), .launch,
     #"{"bundleID":"com.apple.Notes","fileName":"Notes.app","folder":"system","requestID":3}"#),
    (.menuRequest(5, windowID: 42), .menuRequest, #"{"requestID":5,"windowID":42}"#),
    (.listReply(7, []), .listReply, #"{"apps":[],"requestID":7}"#),
    (.appsReply(8, []), .appsReply, #"{"apps":[],"requestID":8}"#),
])
// Data(WireEncoder.encode(message).joined()) == framed(type: type, body: Data(body.utf8)); round-trips

// Review Focus 1.
@Test("ids 0 and 4294967295 round-trip in every request and reply", arguments: [RequestID(0), .largest])

// Review Focus 1.
@Test("a request or reply with no requestID is malformed", arguments: [
    (MessageType.listRequest, "{}"), (.appsRequest, "{}"),
    (.launch, #"{"bundleID":"com.apple.Notes","fileName":"Notes.app","folder":"system"}"#),
    (.menuRequest, #"{"windowID":42}"#), (.listReply, #"{"apps":[]}"#), (.appsReply, #"{"apps":[]}"#),
])

// Review Focus 1.
@Test("a requestID that isn't a UInt32 is malformed", arguments: ["-1", "1.5", "4294967296", #""7""#, "null"])
// expectMalformed(framed(type: .listRequest, body: {"requestID":<arg>}), .listRequest)

// Review Focus 1.
@Test("protocol 1's body-less list and apps requests are malformed", arguments: [MessageType.listRequest, .appsRequest])
// expectMalformed(framed(type: type, body: Data()), type)
```

`ControlMessageTests`' `bodylessLayout` and `bodyForBodylessType` are
deleted (replaced: protocol 2 has no body-less type).

App (`AppSessionTests.swift`):

```swift
@Test("every answer names the request it answers", arguments: [RequestID(0), 7, .largest])
func answersEcho(id: RequestID) async {
    let rig = Rig([.listRequest(id), .appsRequest(id)])
    await rig.session.run()
    let apps = CatalogFilter.apps(from: [Fixtures.w42], excludingBundleID: Fixtures.ownBundleID)
    #expect(rig.connection.sent == [.hello(.current), .listReply(id, apps), .appsReply(id, [])])
}
```

`AppSessionTests+Launch`'s first launch test sends `.launch(9, …)` and
expects `.launchReply(9, …)`. `versionMismatchCloses` uses peer 1 and
expects `.ended(.versionMismatch(peer: 1))`.

Review Focus 4, in `CatalogFilterTests` and `InstalledAppListTests`: each
test that checks a cut list fits (find them by `fittedToControlMessage`
and `maxControlBytes`) encodes `.listReply(.largest, fitted)` /
`.appsReply(.largest, fitted)` and expects it ≤ `WireLimits.maxControlBytes`.

Version: `SashwireVersionTests` expects `protocolVersion == 2`;
`CLIFailureTests` replaces `(.versionMismatch(ours: 1, peer: 0), …)` with
`(.versionMismatch(ours: 2, peer: 1), "Sashwire.app is older than this sashwire (protocol 1 vs 2). " + "Quit Sashwire.app and open it again.")`
and keeps the `(ours: 1, peer: 2)` case (the old CLI's line);
`AppLinkTests.helloOfAnotherVersion` uses
`Hello(version: 1, release: "1.1.0")` and expects
`.versionMismatch(ours: 2, peer: 1)`.

CLI (`AppLinkTests.swift`):

```swift
@Test("requests are numbered from 1 in each run")
// FakeLink([.message(.hello(.current)), .message(.listReply(1, [])), .message(.appsReply(2, []))])
// handshake(), windows(), installedApps()
// #expect(link.sent == [.hello(.current), .listRequest(1), .appsRequest(2)])

@Test("a reply naming another request is an unexpected reply")
// FakeLink([.message(.listReply(2, []))]); AppLink(link).windows() throws CLIFailure.unexpectedReply

@Test("an error refusing a one-shot request is the app's message, whatever its key",
      arguments: [nil, ErrorKey.request(1), .window(42)])
// FakeLink([.message(.error(ErrorReply(code: .internal, message: "no", key: key)))])
// windows() throws CLIFailure.server(that reply)
```

- [ ] **Step 2: Run them to see them fail**

Run `RequestIDMessageTests`. Expected: compile errors (the cases take no
id).

- [ ] **Step 3: Implement the ids**

Change the cases and their bodies; `decodeBody` sends `listRequest` and
`appsRequest` to `Message.decodingJSON`. The app threads each request's
id into its answer (`listing`, `installedApps`, `LaunchRunner`) and
refuses with errors unkeyed for now (Task 3 keys them). The budgets
encode with `RequestID.largest`. The CLI numbers in `AppLink`; the
session still matches by order.

- [ ] **Step 4: Update every call site and test to the new cases**

Mechanical, no assertion changes beyond ids and versions:
- Each request a CLI test expects carries the id the run gave it:
  1, 2, 3… counting every request the run sent, the lookup
  `sashwire show` starts with included (so `PickerRig.openingSends` ends
  with `.listRequest(1)`, and a `ShowRig` session's first hint list is
  `.listRequest(2)`).
- Each reply a test pushes names the request it answers. Constants that
  are requests or replies used with different ids (`LaunchListFlowTests.launchNotes`,
  `.started`'s reply, `PickerFlowTests`' replies) become `static func …(_ id: RequestID) -> Message`.
- App tests send any id and expect it echoed.
- Tests that use protocol 2 as "another version" use 1.
- A test whose id isn't obvious from its steps gets a one-line comment.
  Task 4 fixes any id this step got wrong; that is not an assertion
  change.

- [ ] **Step 5: Run everything**

Run `scripts/test.sh > .superpowers/task2.log 2>&1` and read its tail.
Expected: both test runs pass, every module `ok` under
`Line coverage (minimum 95%):`, script tests `OK`.

- [ ] **Step 6: Commit**

```bash
git add Sources Tests
git commit -m "feat: carry request ids in protocol 2"
```

---

### Task 3: The app keys its errors

`ShareController.swift` is at 400 lines: split it first.

**Files:**
- Create: `Sources/SashwireAppCore/SharePlanner.swift`
- Modify: `Sources/SashwireAppCore/ShareController.swift` (`plan`,
  `listedWindow`, `placement`, `usableSize` and `SharePlan` move out;
  `endShare`, `refuseInput`, `stopUnfinished` key by window),
  `Sources/SashwireAppCore/AppSession.swift` (`gated`, `answer`, `note`,
  the menu cases), `Sources/SashwireAppCore/LaunchRunner.swift`
- Test: `Tests/SashwireAppCoreTests/AppSessionTests+Keys.swift` (new);
  every app and end-to-end test that expects an error after the
  handshake

**Interfaces:**
- Consumes: Task 1's `ErrorReply.keyed(_:)`, `.unkeyed`; Task 2's ids.
- Produces:
  - `struct SharePlanner: Sendable` with
    `init(dependencies: SessionDependencies, gate: SetupGate)`,
    `func plan(_ request: PaneSize) async throws(Refusal) -> SharePlan`
    and `static func usableSize(of pane: PaneSize) throws(Refusal) -> PixelSize`;
    `listedWindow` and `placement` move with it and stay private.
    `ShareController` holds one (`private let planner`), made in its
    `init`; its `init` signature doesn't change.
  - In `AppSession` (private): `gated(_ id: RequestID, _ request: () async -> Message) async -> Message`,
    `answer(keyedTo key: ErrorKey, _ request: () async throws(Refusal) -> Void) async -> SessionEnd?`.
    `note(_:)` compares `refusal.unkeyed == SessionReplies.setupNeeded`.
  - Keys: list, apps, launch and menu-request refusals `.request(id)`;
    `show` and `resize` refusals `.window(pane.windowID)`; a share's end
    and Stop all `.window(share.windowID)` (in `endShare`); input
    refusals `.window(windowID)`; `menuPress` `.window(press.windowID)`;
    a denied peer's refusal before the handshake stays unkeyed.
- Visibility changes (owner approves each):
  - `SharePlan`: file-private struct → internal (moves to
    `SharePlanner.swift`).
  - `ShareController.plan(_:)`: private → internal, as
    `SharePlanner.plan(_:)`.
  - `ShareController.usableSize(of:)`: private static → internal static,
    as `SharePlanner.usableSize(of:)` (`ShareController.resize` uses it).

- [ ] **Step 1: Move the planning out**

Move as above; no behaviour change. Run `AppSessionTests`. Expected:
PASS. `wc -l Sources/SashwireAppCore/ShareController.swift` reads about
320.

- [ ] **Step 2: Write the failing tests**

In `AppSessionTests+Keys.swift` (`@Suite("App session: errors name their request or window")`):

```swift
@Test("a refused or failed list names its request")
// accessibility .denied, [.listRequest(7)]          -> sent == [.hello(.current), .error(Self.setupNeeded.keyed(.request(7)))]
// catalog FakeCatalog(failure: .failed), [.listRequest(7)] -> .error(SessionReplies.listFailed.keyed(.request(7)))

@Test("a refused apps list names its request")
// accessibility .denied, [.appsRequest(8)] -> .error(SessionReplies.setupNeeded.keyed(.request(8)))

@Test("a refused or failed launch names its request")
// remote viewing .disallowed, [.launch(3, notes)] -> .error(SessionReplies.remoteViewingOff.keyed(.request(3)))
// FakeLauncher(.fails), [.launch(3, notes)]       -> .error(SessionReplies.couldNotStart("Notes").keyed(.request(3)))

@Test("a second launch while one waits is refused under its own id")
// FakeLauncher(.hangs), [.launch(3, notes), .launch(4, notes)]
// -> sent contains .error(SessionReplies.launchBusy.keyed(.request(4)))

@Test("a refused show or resize names its window")
// [.show(PaneSize(windowID: 42, pixelWidth: 0, pixelHeight: 460))] -> .error(SessionReplies.emptyPane.keyed(.window(42)))
// remote viewing .disallowed, [.show(Rig.pane)]                    -> .error(SessionReplies.remoteViewingOff.keyed(.window(42)))
// [.show(Rig.pane), .resize(PaneSize(windowID: 42, pixelWidth: 0, pixelHeight: 0))] -> contains emptyPane keyed .window(42)

@Test("a share's end and Stop all sharing name the window")
// sink.end(.windowClosed)            -> .error(SessionReplies.windowClosed.keyed(.window(42)))
// registry.stopAll(.stoppedAtMac)    -> .error(SessionReplies.stoppedAtMac.keyed(.window(42)))

@Test("refused input names its window")
// remote viewing off after the show  -> .error(SessionReplies.remoteViewingOff.keyed(.window(42)))
// accessibility denied after the show -> .error(SessionReplies.setupNeeded.keyed(.window(42)))

@Test("a menu request is refused under its id, a menu press under its window")
// [.menuRequest(5, windowID: 42), .menuPress(MenuPress(windowID: 42, index: 3))]
// -> [.hello(.current), .error(SessionReplies.unsupported.keyed(.request(5))),
//     .error(SessionReplies.unsupported.keyed(.window(42)))]

@Test("a keyed setup refusal is still noted for setup")
// accessibility .denied, [.listRequest(7)] -> rig.log.events contains .permissionMissing(.accessibility)
```

The denied-peer tests in `AppSessionTests.swift` keep expecting an
unkeyed `.error(SessionReplies.denied(…))`: that assertion is now the
"a refusal before the handshake names nothing" pin.

- [ ] **Step 3: Run them to see them fail**

Run `AppSessionTests`. Expected: the new tests fail on unkeyed errors
(for example `.error(… key: nil)` where `key: .request(7)` was expected);
the old tests still pass.

- [ ] **Step 4: Key every refusal and end**

`LaunchRunner.run(_:answering:)` keys its errors `.request(id)`. Then
update every app and end-to-end expectation of an error after the
handshake to its keyed reply (mechanical).

- [ ] **Step 5: Run everything**

Run `SashwireAppCoreTests`, then `scripts/test.sh > .superpowers/task3.log 2>&1`.
Expected: PASS; `wc -l` of `ShareController.swift` and `AppSession.swift`
under 400.

- [ ] **Step 6: Commit**

```bash
git add Sources/SashwireAppCore Tests
git commit -m "feat: key the app's errors by request or window"
```

---

### Task 4: The CLI matches answers by id and key

Replies and errors go through one entry point. The launch hold stays
until Task 5.

**Files:**
- Create: `Sources/SashwireCLI/ShowFlow+Replies.swift`
- Modify: `Sources/SashwireCLI/PickerRequests.swift`,
  `Sources/SashwireCLI/ShowFlow+Loop.swift` (`handle`: one
  `.server(let message)` case),
  `Sources/SashwireCLI/ShowFlow+Switch.swift` (delete
  `handleWindowMessage`, its order-matching doc and `windowError`; add
  `listRefused`; `countNewWindows` moves to the new file, still private;
  update `handleServerError`'s doc),
  `Sources/SashwireCLI/ShowFlow+Picker.swift` (delete
  `handlePickerMessage`), `Sources/SashwireCLI/ShowFlow+Launch.swift`
  (`takeAnswer`, `appsListed`, `launched`, `launchRefused`),
  `Sources/SashwireCLI/ShowFlow+Follow.swift` (docs)
- Test: `Tests/SashwireCLITests/ServerRoutingTests.swift` (new),
  `PickerRequestsTests.swift`, `WindowHintTests+Errors.swift`, and the
  13 test files calling `handleWindowMessage` or `handlePickerMessage`
  (rename to `handleServerMessage`)

**Interfaces:**
- Consumes: Task 2's cases and `AppLink.nextRequestID()`; Task 3's keys.
- Produces:
  - `PickerRequests`: `waiting: [RequestID: Kind]` (private);
    `static func Kind.request(in message: Message) -> (id: RequestID, kind: Kind)?`
    replaces `Kind.init?(_:)`; `func waits(_ kind: Kind) -> Bool` (a sent
    request of `kind` waits; held ones don't count);
    `mutating func answered(_ id: RequestID) -> (kind: Kind?, release: [Message])`.
    `oldest` is deleted. `isEmpty`, `holds`, `asksForList` and
    `send(_:)` stay as they are until Task 5.
  - `ShowFlow.handleServerMessage(_ message: Message, _ state: inout ShowState) async throws(ShowEnd)`
    in `ShowFlow+Replies.swift`, with a private
    `routeError(_ reply: ErrorReply, _ state: inout ShowState) async throws(ShowEnd)`.
  - `ShowFlow.takeAnswer(_ id: RequestID, _ state: inout ShowState) async -> PickerRequests.Kind?`
    (releases what a launch held, as before).
  - `ShowFlow.listRefused(_ reply: ErrorReply, _ state: inout ShowState) async throws(ShowEnd)`
    in `ShowFlow+Switch.swift`.
  - `ShowFlow.appsListed(_:_:)` no longer takes an answer;
    `launched(_ app: AppEntry, for target: LaunchTarget, _ state: inout ShowState)`;
    `launchRefused(_:answering:_:)` takes a non-optional `Kind`.
- Visibility changes: none (`countNewWindows` moves with its only
  caller and stays private).

Routing (`handleServerMessage`), where "kind" is what
`takeAnswer(id)` returns:

| Message | Kind | Pane | Action |
|---|---|---|---|
| `listReply(id, apps)` | `.list` | shown, waiting for its follow | `followNewWindow(in: apps)` |
| | `.list` | shown | `countNewWindows(in: apps)` |
| | `.list` | picker | `picker.listed(apps)`; draw unless the launch list is up |
| `appsReply(id, apps)` | `.apps` | any | `appsListed(apps)` |
| `launchReply(id, app)` | `.launch(t)` | any | `launched(app, for: t)` |
| any reply | nil or another kind | any | dropped |
| `error`, no key | — | any | `throw .failed(.server(reply))` |
| `error`, `.request(id)` | nil | any | dropped |
| | `.list` | shown | `listRefused(reply)` |
| | `.list` | picker | `picker.refused(reply.message)`; draw unless the launch list is up |
| | `.apps`, `.launch` | any | `launchRefused(reply, answering: kind)` |
| `error`, `.window(w)` | — | `w` shown | `handleServerError(reply)` |
| | — | otherwise | dropped |
| anything else | — | any | dropped |

`listRefused`: before the shown window's first frame, dropped (the
picker's request from before Enter). After it: `.permissionMissing` →
`backToPicker` (Esc quits); while waiting for the follow → `pickAfterClose`;
any other code → leave the window and open the picker with
`PickerNotice.refusal(reply)`, returning to the window (Esc goes back).
The probe's loop (`ShowFlow+Detection`) is unchanged: any error there
ends the run.

- [ ] **Step 1: Write the failing tests**

`ServerRoutingTests.swift` (`@Suite("Server messages: by id and key")`),
driven a step at a time with `PickerRig.steps(over:in:)` in a Kitty
terminal, and a shown window from `HelpTests.showing(_:)` as
`WindowHintTests+Errors` makes it (`Launch` is `LaunchListFlowTests`,
`LoopErrors` is `ShowFlowLoopTests.Errors`):

```swift
@Test("replies that come out of order each answer their own request")
// enterWindowList (list 1 out), Enter on Launch… (apps 2 out),
// then handleServerMessage(.appsReply(2, Launch.installed)), handleServerMessage(.listReply(1, PickerFlowTests.apps))
// #expect(terminal.written.last == Data(Launch.screen(Launch.listed).utf8))   // the launch list shows the apps
// #expect(state.requests.isEmpty)
// Esc: #expect(terminal.written.last == Data(PickerRig.screen(PickerRig.listing(PickerFlowTests.apps)).utf8))

// Review Focus 2.
@Test("a reply or error naming no waiting request changes nothing")
// picker listed and drawn; handleServerMessage(.listReply(9, [])), (.appsReply(9, [])),
// (.error(PickerFlowTests.refusal.keyed(.request(9))))
// #expect(terminal.written.count == the count before); #expect(state.shown == nil)

// Review Focus 2.
@Test("an error for a window no longer shown changes nothing")
// a shown window 42 with its first frame; prefix w (hide 42, picker up)
// handleServerMessage(.error(LoopErrors.windowClosed.keyed(.window(42))))
// #expect(state.shown == nil); #expect(terminal.written.count unchanged)
// and over another window 50 shown: an error keyed .window(42) leaves 50 shown, nothing written

// Review Focus 3.
@Test("an error with neither id ends the run with its message", arguments: [PaneState.picker, .shown])
// handleServerMessage(.error(PickerFlowTests.refusal)) throws ShowEnd.failed(.server(PickerFlowTests.refusal))

@Test("a list refusal of another code after the first frame opens the picker; Esc goes back")
// shown window 42 after its first frame, hint list 2 out (handleTick)
// handleServerMessage(.error(ErrorReply(code: .notAllowed, message: "No.", key: .request(2))))
// #expect(state.shown == nil); picker notice == PickerNotice(text: "No."); picker.returnWindow == ShowRig.window

@Test("a reply whose type doesn't match its request answers it and is dropped")
// list 1 out in the picker; handleServerMessage(.appsReply(1, Launch.installed))
// #expect(state.requests.isEmpty); #expect(terminal.written.count unchanged)
```

(`PaneState` is a test-local enum choosing the setup.)

`PickerRequestsTests.swift`: "answers go to the oldest request still
waiting" becomes "answers go to the request their id names, in any
order" (`send(.listRequest(1))`, `send(.appsRequest(2))`;
`answered(2).kind == .apps`, `answered(1).kind == .list`); "an answer
with nothing waiting answers nothing" uses `answered(9)`; the hold tests
keep their assertions with ids, answered by the launch's id.

`WindowHintTests+Errors.swift`, each test with keyed errors (the suite's
comment is rewritten: errors name their request or window):

| Test | Protocol 2 |
|---|---|
| `closedWhileListWaits` | error keyed `.window(42)`; the hint's `listReply(2, …)` is the follow's; assertions unchanged |
| `remoteViewingOffWhileListWaits` | keyed `.window(42)`; ends `.failed(.server(keyed))` |
| `setupRefusalWhileListWaits` | the refusal is keyed `.request(2)` (the hint's list), then the picker's keyed `.request(3)`; sent `[.listRequest(2), .hide(windowID: 42), .listRequest(3)]` |
| `failureWhileListWaits` | the hint's list refused, keyed `.request(2)`; sent `[.listRequest(2), .hide(windowID: 42), .listRequest(3), .listRequest(4), .show(ShowRig.pane)]` |
| `unmatchedListDrawn` | replaced by "after the window's failure, the hint's list is the picker's, and a list naming nothing is dropped": a window-keyed `LoopErrors.failed` leaves list 2 waiting (the picker asks no other); `listReply(2, …)` is drawn; `listReply(9, …)` changes nothing |
| `noHintBeforeFrame` | the show refusal keyed `.window(42)`; assertions unchanged |

(Ids assume `HelpTests.showing(_:)` sent none; count as Task 2 says.)

- [ ] **Step 2: Run them to see them fail**

Run `ServerRoutingTests`. Expected: compile errors
(`handleServerMessage` doesn't exist).

- [ ] **Step 3: Implement `PickerRequests` by id and the routing**

Rename the 1.1 tests' calls to `handleServerMessage` (mechanical).

- [ ] **Step 4: Run them to see them pass**

Run `ServerRoutingTests`, `WindowHintTests`, `PickerRequestsTests`, then
`SashwireCLITests`. Expected: PASS.
`wc -l Sources/SashwireCLI/ShowFlow+Switch.swift` reads under 300.

- [ ] **Step 5: Commit**

```bash
git add Sources/SashwireCLI Tests/SashwireCLITests
git commit -m "feat: match the app's replies by id and key"
```

---

### Task 5: Nothing held while a launch waits

**Files:**
- Modify: `Sources/SashwireCLI/PickerRequests.swift` (type doc and
  members), `Sources/SashwireCLI/ShowFlow+Launch.swift` (`ask`, `send`;
  delete `takeAnswer`), `Sources/SashwireCLI/ShowFlow+Replies.swift`
  (`state.requests.answered(id)` direct),
  `Sources/SashwireCLI/ShowFlow+Picker.swift` (`handleTick`'s doc,
  `asksOnTick`), `Sources/SashwireCLI/ShowFlow+Cleanup.swift`,
  `docs/superpowers/specs/2026-11-30-casement-design.md` (Protocol)
- Test: `git mv Tests/SashwireCLITests/LaunchListFlowTests+Held.swift Tests/SashwireCLITests/LaunchListFlowTests+Waiting.swift`
  (rewritten), `PickerRequestsTests.swift`, `PickerRequestsTests+Session.swift`,
  `PickerFlowTests+Steps.swift`, `PickerFlowTests.swift`,
  `LaunchListFlowTests.swift`

**Interfaces:**
- Consumes: Task 4's `PickerRequests` and routing.
- Produces: `PickerRequests` with
  `var isEmpty: Bool` (no request waits),
  `func waits(_ kind: Kind) -> Bool`,
  `func admits(_ kind: Kind) -> Bool` (a request when none of its kind
  waits: a list or apps request when no other does, a launch when no
  launch of the same target does, so a launch of another app goes out),
  `mutating func sent(_ id: RequestID, as kind: Kind)`,
  `mutating func answered(_ id: RequestID) -> Kind?`.
  Deleted: `send(_:)`, `holds`, `asksForList`, `Kind.request(in:)`,
  the held list, `ShowFlow.takeAnswer`.
  `ShowFlow.ask(_:_:)`: returns unless `admits`; takes
  `await link.nextRequestID()`, records `sent`, queues
  `kind.message(id)`. `ShowFlow.send(_:_:)` only queues.
  `asksOnTick`: the window list asks when `!waits(.list)`; the launch
  list, while refused, when `!waits(.apps)`; a shown window after its
  first frame when `!waits(.list)`. Cleanup hides the shown window
  unless a send is under way.
- Visibility changes: none.

- [ ] **Step 1: Write the failing tests**

`LaunchListFlowTests+Waiting.swift` (`@Suite("Launch list flow: while a launch waits")`),
keeping `chooseWhileStarting(in:)` and `chooseWhileStarting(_:_:)` (Launch…,
Enter on Notes, Esc, Enter on window 42). In the rig run the sends after
`PickerRig.openingSends` are `.appsRequest(2)`, `.launch(3, notes)`,
`.listRequest(4)`, `.show(ShowRig.pane)`:

```swift
@Test("a window chosen while a launch waits is shown, and its show goes out at once")
// #expect(state.shown?.window == ShowRig.window)
// #expect(sent == [.appsRequest(2), Flow.launchNotes(3), .listRequest(4), .show(ShowRig.pane)])   // no launch answer yet

@Test("the launch's late answer after a window was chosen changes nothing")
// then .launchReply(3, Flow.started): state.shown?.window == ShowRig.window; nothing more sent; title row last written

@Test("a show, then prefix w, while a launch waits: show and hide go out at once")
// sent ends [.show(ShowRig.pane), .hide(windowID: 42)] before any launch answer; picker up

// Spec: input goes out while a launch waits.
@Test("input goes out while a launch waits")
// rig run: after chooseWhileStarting(in:), push .frame(Loop.frame(1)), type "a" (Kitty);
// await rig.link.waitForSent { $0.contains(where: Self.isInput) }
// #expect(index of the first .input in rig.link.sent > index of .show(ShowRig.pane)); no .launchReply pushed

@Test("Ctrl-C while a launch waits hides the shown window and restores the terminal")
// as quitWhileHeld, but sent after openingSends ==
// [.appsRequest(2), Flow.launchNotes(3), .listRequest(4), .show(ShowRig.pane), .hide(windowID: 42)]
// rig.terminal.restoreCount == 1

// Owner default: refresh while a launch waits.
@Test("the window list's ticker asks for the list while a launch waits")
// Launch…, Enter on Notes, Esc; answer list 4; handleTick(state.tickToken)
// #expect(sent.last == .listRequest(5))

// Owner default: a launch of another app goes out.
@Test("a launch of another app while one starts goes out; its refusal shows in the header")
// Launch…, Enter on Notes (launch 3), Esc, Launch… (fresh list, apps answered), Down, Enter on Xcode
// (launch n: the id the run gave it, counted as Task 2 says)
// #expect(sent.last == .launch(n, xcode))
// push .error(ErrorReply(code: .internal, message: "Sashwire.app is already starting an app.", key: .request(n)))
// the launch list's header shows that message (launcher.failed), as "a launch error shows in the header" checks

@Test("the same app chosen again while it starts isn't launched again; its window shows")
// as above, but Enter on Notes again: no second launch goes out; the app's busy refusal of
// request n, then launch 3's answer, shows Notes's window; one launch on the wire
```

Changed 1.1 tests (the hold is gone, so their assertions change):
- `LaunchListFlowTests` "nothing else is sent while a launch waits" →
  "the window list's request goes out while a launch waits": its sends
  gain the list request at once.
- `PickerFlowTests+Steps` "entering the window list while a launch waits
  holds the list request" → "…sends the list request at once":
  `fake.attempted` holds the list request, then the marker.
- `PickerRequestsTests`: the three hold tests are replaced by "nothing is
  held while a launch waits" (`sent(3, as: .launch(notes))`;
  `admits(.list) == true`, `admits(.apps) == true`) and "a request isn't
  admitted while one of its kind waits; a launch of another app is".
- `PickerRequestsTests+Session.fullSender`: `requests.oldest == .list`
  becomes `requests.waits(.list)`; its expected order is the order
  queued, now with nothing held.
- `LaunchListFlowTests+Held`'s `refusalAnswersLaunch` and
  `frameAfterAnswer` are dropped: with nothing held there is no later
  release to check; the first and fourth tests above cover their
  windows.

- [ ] **Step 2: Run them to see them fail**

Run `LaunchListFlowTests`. Expected: failures where the show and list
request are missing from `sent` (held behind the launch).

- [ ] **Step 3: Remove the hold, change the tick rule and the cleanup**

Rewrite `PickerRequests`' type doc: replies match by id, one list
request and one apps request out at a time, launches any number.

- [ ] **Step 4: Update the main design's Protocol section**

In "Protocol between CLI and app", after the handshake bullets, add:

> - Protocol 2: the CLI numbers its requests from 1 in each run, and the
>   app echoes the number in its reply, or in the `error` refusing the
>   request. After the handshake every error names exactly one id:
>   `requestID` for a refused list, apps, launch or menu request,
>   `windowID` for a refused `show`, `resize` or input, or a share's
>   end. The CLI drops a reply or error naming nothing it waits for; an
>   error with neither ends the run. Nothing is held while a launch
>   waits. Bodies ignore unknown keys.

In the wire format block, replace the `others:` line with:

```
listRequest (0x02), appsRequest (0x10): JSON { requestID }
launch, menuRequest, listReply, appsReply, launchReply, menuReply:
               JSON of the type's payload struct, plus requestID
error  (0x0E): JSON { code, message }, plus requestID or windowID
raise  (0x13): JSON { windowID }
others: body is JSON of the type's payload struct
```

- [ ] **Step 5: Run everything**

Run `SashwireCLITests`, then `scripts/test.sh > .superpowers/task5.log 2>&1`.
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add Sources/SashwireCLI Tests/SashwireCLITests docs/superpowers/specs/2026-11-30-casement-design.md
git commit -m "feat: stop holding sends while a launch waits"
```

## Finish 2a

- [ ] Run `scripts/test.sh`. Expected: both runs pass, every module `ok`,
  script tests `OK`.
- [ ] Run `swift format lint --strict --recursive Package.swift Sources Tests`.
  Expected: no output.
- [ ] Run `wc -l Sources/*/*.swift Sources/*/*/*.swift | sort -n | tail -5`.
  Expected: no file over 400.
- [ ] Run `git diff main -- Tests/SashwireCLITests/OnePaneOutputTests.swift`.
  Expected: only messages gain ids; no line of `framesGolden`,
  `refitGolden` or `pickerGolden` changes.
- [ ] Run `python3 -I -m unittest discover -s scripts -p 'test_public_tree.py'`.
  Expected: `OK`.

**PR 2a ends here.** 2b starts from 2a's head on a branch the caller
names.

---

### Task 6: Several shares in one session

**Files:**
- Modify: `Sources/SashwireAppCore/SessionState.swift` (`shares`,
  `install`, `take`, `resize`, `share(of:)`, `pane(of:)`,
  `startTeardown`; delete `ShareMatch.any`),
  `Sources/SashwireAppCore/ShareController.swift` (`show`, and its
  doc), `Sources/SashwireAppCore/AppSession.swift` (type doc: "One
  window is shared at a time…" goes),
  `docs/superpowers/specs/2026-11-30-casement-design.md`
- Create: `Tests/SashwireTestSupport/FakeWindowResizers.swift`,
  `Tests/SashwireAppCoreTests/AppSessionTests+Shares.swift`
- Modify (tests): `Tests/SashwireTestSupport/FakeCapture.swift`,
  `Tests/SashwireAppCoreTests/SessionRig.swift`,
  `SessionStateTests.swift`, `AppSessionTests+Changes.swift`,
  `AppSessionTests+Fit.swift`, `AppSessionTests+InputRelease.swift`

**Interfaces:**
- Consumes: Task 3's `SharePlanner`, keyed `endShare`.
- Produces:
  - `SessionState`: `private var shares: [UInt32: ActiveShare]`;
    `install(_:startWorkers:)` returns the share, for the caller to stop,
    when the session is ending or already shares its window;
    `take(_:)`, `resize(_:to:)`, `share(of:)` and `pane(of:)` look in
    `shares`; `startTeardown` stops every share in a
    `withDiscardingTaskGroup`, then logs the end and closes. `ShareMatch`
    keeps `.share(UInt64)` and `.window(UInt32)`.
  - `ShareController.show(_:)`: a window the session shares →
    `try await resize(request)`; otherwise `planner.plan(request)`, then
    `startSharing`. No share stops.
  - Test support: `public final class FakeWindowResizers: WindowResizing`,
    `public init(_ resizers: [UInt32: FakeResizer])`, answering each call
    through the resizer of `target.windowID` (none: `frame(of:)` nil,
    writes `.gone`); `FakeCapture.releaseOneStart()` (one held start
    answers; `Gate.releaseOne()`); `SessionRig.init` gains
    `resizing: (any WindowResizing)? = nil`, used in place of `resizer`
    when given.
- Visibility changes: none.

- [ ] **Step 1: Write the failing tests**

`SessionStateTests` (with a private helper building an `ActiveShare` of
an id, window and stream, as `finishedWorkersAreDropped` does):

```swift
@Test("shares of two windows are both kept, and taking one leaves the other")
// install 1/42 and 2/43; share(of: 42)?.id == 1, share(of: 43)?.id == 2;
// take(.window(42)) then share(of: 43)?.id == 2

@Test("a second share of a window the session shares comes back to be stopped")
// install 1/42; install(2/42) returns a share with id 2; share(of: 42)?.id == 1

@Test("the session ending stops every share side by side")
// two shares with FakeStream(stops: .held); async let ended = state.finish(.peerClosed)
// await streamA.stopGate.waitForArrivals(1); await streamB.stopGate.waitForArrivals(1)
// release both; await ended; both stopCount == 1
```

`AppSessionTests+Shares.swift` (`@Suite("App session: several shares")`),
with `notes = Fixtures.window(id: 43, pid: 200, bundleID: "com.apple.Notes", appName: "Notes", title: "Groceries")`,
`second = PaneSize(windowID: 43, pixelWidth: 800, pixelHeight: 460)` and
`FakeCatalog([Fixtures.w42, notes])`:

```swift
@Test("a show of another window adds a share and leaves the first running")   // replaces secondShowReplacesFirst
// [.clientInfo(Rig.client), .show(Rig.pane), .show(second)]; wait for .sharing(windowID: 43)
// capture.started.map(\.windowID) == [42, 43]; streams.map(\.stopCount) == [0, 0]
// shareLabels() == [Share(id: 0, appName: "Safari", windowTitle: "GitHub", sshClient: .reported("10.0.0.12")),
//                   Share(id: 0, appName: "Notes", windowTitle: "Groceries", sshClient: .reported("10.0.0.12"))]
// log.events == [.started, .sharing(windowID: 42), .sharing(windowID: 43)]; after hangUp both stopCount == 1

@Test("a show of a window already shared is its resize")
// [.show(Rig.pane), .show(PaneSize(windowID: 42, pixelWidth: 1000, pixelHeight: 580))]
// capture.started.count == 1; stream.applied == [try Rig.config(PixelSize(width: 1000, height: 580))]; stopCount == 0

@Test("hide stops only its window's share")
// two shares; .hide(windowID: 42): stopCount [1, 0]; shareLabels() == [the Notes share]

@Test("one capture ending names its window and leaves the other")
// two shares; first sink .end(.windowClosed)
// sent contains .error(SessionReplies.windowClosed.keyed(.window(42))); stream 43 stopCount == 0; registry has Notes only

// Review Focus 5.
@Test("Stop all sharing sends each share its keyed error")
// two shares; registry.stopAll(.stoppedAtMac)
// sent contains .error(SessionReplies.stoppedAtMac.keyed(.window(42))) and …keyed(.window(43));
// exactly two errors; both stopCount == 1; registry empty

@Test("a resize changes only its window's share")
// two shares; .resize(PaneSize(windowID: 43, pixelWidth: 1000, pixelHeight: 580))
// stream 43 applied once; stream 42 applied == []

@Test("the teardown puts back every window")
// FakeWindowResizers([42: FakeResizer(window: Fit.original), 43: FakeResizer(window: notes.frame)]);
// both waitForSets(1); hangUp; await served; both frames back to their originals

// Review Focus 5.
@Test("a teardown while another share is still starting stops both and puts the first back")
// FakeCapture(starts: .held); [.show(Rig.pane), .show(second)]; waitForStartRequests(1); releaseOneStart();
// log.wait(for: .sharing(windowID: 42)); waitForStartRequests(2); cancel the session; waitForClose();
// releaseStarts(); await it
// both streams stopCount == 1; resizer 42 frame == original; connection.closeCount == 1;
// log.events == [.started, .sharing(windowID: 42), .stoppedSharing(windowID: 42), .ended(.cancelled)]
```

Replaced 1.1 tests (protocol 1 replaced a share on every `show`):
- `AppSessionTests+Changes.secondShowReplacesFirst` → the first test
  above (moved).
- `AppSessionTests+Fit.switchRestores` → "showing another window fits it
  and leaves the first as fitted": with `FakeWindowResizers`, resizer
  42's `sets == [Fit.fitted]` and resizer 43's sets hold one fit.
- `AppSessionTests+InputRelease.replaceReleasesInput` → "showing another
  window leaves the key held in the first held": `released ==
  [Fixtures.postedKey(.down, 0, "a")]`; after hang-up `posted ==
  [Fixtures.postedKey(.down, 0, "a"), Fixtures.postedKey(.up, 0)]`.

- [ ] **Step 2: Run them to see them fail**

Run `SessionStateTests` and `AppSessionTests`. Expected: compile errors
for `FakeWindowResizers` and `releaseOneStart`; once the test support is
in, failures where the first share stopped (`stopCount` `[1, 0]`).

- [ ] **Step 3: Implement the shares by window id**

- [ ] **Step 4: Update the docs**

`ShareController.show`'s and `AppSession`'s docs say a session shares
any number of windows, one share each; the main design's Protocol bullet
from Task 5 gains: "A session shares any number of windows, one share
per window id: a `show` of a window it shares is that share's `resize`,
and `hide` stops one. The teardown stops every share side by side, within
the app's 2 s stop limit."

- [ ] **Step 5: Run everything**

Run `SashwireAppCoreTests`, then `scripts/test.sh > .superpowers/task6.log 2>&1`.
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add Sources/SashwireAppCore Tests docs/superpowers/specs/2026-11-30-casement-design.md
git commit -m "feat: share several windows in one session"
```

---

### Task 7: `raise` raises a shared window

`InputInjector.swift` is at 400 lines: move the focus steps out first.

**Files:**
- Modify: `Sources/SashwireAppCore/FocusCheck.swift` (gains `FocusStep`
  and the step lists), `Sources/SashwireAppCore/InputInjector.swift`
  (`inject` uses `FocusCheck.steps`; add `raise()`),
  `Sources/SashwireAppCore/ShareController.swift` (`raise(_:)`),
  `Sources/SashwireAppCore/AppSession.swift` (`.raise` case; type doc),
  `docs/superpowers/specs/2026-11-30-casement-design.md`
- Create: `Tests/SashwireAppCoreTests/InputInjectorTests+Raise.swift`,
  `Tests/SashwireAppCoreTests/AppSessionTests+Raise.swift`
- Modify (tests): `AppSessionTests+Menus.swift` (Task 1's
  `raiseIgnored` moves to the new file and changes, below)

**Interfaces:**
- Consumes: Task 6's `SessionState.share(of:)`.
- Produces:
  - `enum FocusStep { case check, raise, pause }` (internal, top level,
    in `FocusCheck.swift`), with the press steps (check, raise, then
    `InputInjector.focusChecks` × (pause, check)) and the repeat step
    (check) as private statics there.
  - `extension FocusCheck { var steps: [FocusStep] }`: `[]` for
    `.notNeeded`, the repeat step for `.once`, the press steps for
    `.untilFocused`. `inject` skips the focus check when `steps` is
    empty.
  - `InputInjector.raise() async -> DropReason?`: `.stopped` once
    stopped; otherwise `focusRefusal(taking: FocusCheck.untilFocused.steps, by: now + focusBudget)`.
    Posts nothing; leaves `isReportArmed` as it is.
  - `ShareController.raise(_ windowID: UInt32) async`: does nothing unless
    the session shares the window, remote viewing is `.allowed` and
    `gate.isFinished`; then `_ = await share.input.raise()`.
  - `AppSession.handle(_:)`: `.raise(let windowID)` →
    `await shares.raise(windowID)`; nil.
- Visibility changes (owner approves each):
  - `InputInjector.FocusStep`: private nested enum → internal top-level
    `FocusStep`.
  - `InputInjector.steps(for:)`: private static → internal
    `FocusCheck.steps` (and no longer optional).

- [ ] **Step 1: Move the focus steps out**

No behaviour change. Run `InputInjectorTests`. Expected: PASS.

- [ ] **Step 2: Write the failing tests**

`InputInjectorTests+Raise.swift`, with `InjectorRig` as
`InputInjectorTests` uses it:

```swift
@Test("a raise of a focused window only checks it, and posts nothing")
// FakeFocus(states: [.focused]); await injector.raise() == nil; focus.calls == [.state]; poster.posted.isEmpty

@Test("an unfocused window is raised, then checked every 20 ms until focused, and nothing is posted")
// FakeFocus(states: [.notFocused, .notFocused, .focused]); raise() == nil
// focus.calls == [.state, .raise, .state, .state]; sleeper.recorded == [.milliseconds(20), .milliseconds(20)]; posted empty

@Test("a raise still unconfirmed 300 ms after its first check gives up")
// FakeInputClock, FakeFocus(states: [], then: .notFocused, clock:, callTime: .milliseconds(100))
// raise() == .unfocused; posted empty

@Test("a raise after stop does nothing")
// await injector.stop(); raise() == .stopped; focus.calls.isEmpty
```

`AppSessionTests+Raise.swift` (`@Suite("App session: raise")`):

```swift
@Test("raise of a shared window raises it, posts nothing and sends nothing")   // replaces raiseIgnored
// FakeFocus(states: [.notFocused, .focused]); [.show(Rig.pane), .raise(windowID: 42)]
// after the run: focus.calls == [.state, .raise, .state]; poster.posted.isEmpty; connection.sent == [.hello(.current)]

@Test("raise of a window the session doesn't share is ignored")
// [.raise(windowID: 42)] and [.show(Rig.pane), .raise(windowID: 43)]: focus.calls.isEmpty; sent == [.hello(.current)]

@Test("raise while remote viewing is off is ignored, and the share goes on")
// show; settings.set(.disallowed); push .raise(windowID: 42); hangUp
// focus.calls.isEmpty; sent == [.hello(.current)] (input would have been refused here)

@Test("raise while setup is unfinished is ignored, and the share goes on")
// show; permissions.set(.accessibility, .denied); push .raise(windowID: 42); hangUp
// focus.calls.isEmpty; sent == [.hello(.current)] (input would have stopped the share with setupNeeded)
```

- [ ] **Step 3: Run them to see them fail**

Run `InputInjectorTests` and `AppSessionTests`. Expected: compile error
(`raise()` doesn't exist).

- [ ] **Step 4: Implement `raise`**

- [ ] **Step 5: Update the docs**

`AppSession`'s type doc lists `raise` among the messages served and its
gates. The main design's Protocol bullet gains: "`raise` raises a shared
window and confirms its focus, as before a key, within 300 ms, posting
nothing; it is ignored for a window the session doesn't share, while
remote viewing is off, and until setup is finished."

- [ ] **Step 6: Run everything**

Run `SashwireAppCoreTests`, then `scripts/test.sh > .superpowers/task7.log 2>&1`.
Expected: PASS; `wc -l Sources/SashwireAppCore/InputInjector.swift`
under 400.

- [ ] **Step 7: Commit**

```bash
git add Sources/SashwireAppCore Tests/SashwireAppCoreTests docs/superpowers/specs/2026-11-30-casement-design.md
git commit -m "feat: raise a shared window on request"
```

## Finish 2b

- [ ] Run `scripts/test.sh`. Expected: both runs pass, every module `ok`,
  script tests `OK`.
- [ ] Run `swift format lint --strict --recursive Package.swift Sources Tests`.
  Expected: no output.
- [ ] Run `wc -l Sources/SashwireAppCore/*.swift | sort -n | tail -5`.
  Expected: no file over 400.
- [ ] Run `git diff <2a's head> --stat -- Sources/SashwireCore Sources/SashwireCLI`.
  Expected: nothing (2b changes no byte and no CLI code).
- [ ] Run `python3 -I -m unittest discover -s scripts -p 'test_public_tree.py'`.
  Expected: `OK`.

## Increment 1's "Left for increment 3": triage

Pulled into this increment:
- **Server messages routed by `state.shown == nil`** (Task 4). Matching
  by id and key can't work through that split, and the spec puts reply
  matching here. Frames still go to `state.shown`: only one pane shows a
  window until splits are on.
- **Split `ShowFlow+Switch.swift` before adding to it** (Task 4, in
  part). `windowError`, its order-matching doc and `handleWindowMessage`
  go and `countNewWindows` moves out, so it drops under 300 lines.
  `DrawnCells.swift` and `PickerText.swift` aren't touched here.

Staying for increment 3 (each needs more than one pane, and nothing
here makes a second pane):
- Frames routed by window id; `showFrames(of:)` given every pane's window.
- Whole-terminal steps that reset only the focused pane.
- `clearing(on:)` reading on-screen ids from `sent`.
- Panes keyed by `PaneID`, one focus, the lowest free `ImageBand`.
- Width disagreements spilling into a neighbour.
- Skipping the empty write of a pane that leaves before drawing.

Later, as the spec orders them: picker clicks read as pane rows (4);
the byte cost of padded rows and per-tile deletes (5). The delete-by-id
hand check is the owner's, before increment 3.
