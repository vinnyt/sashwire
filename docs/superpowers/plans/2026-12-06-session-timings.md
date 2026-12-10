# Session Timings Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `sashwire` logs a 5-second summary of how long frames take to encode and write and how long events wait, so CAS-80's fixes can be chosen by measurement.

**Architecture:**
- `ShowInbox` stamps each event when it is posted, and counts the frames it replaces and the frames the app skipped.
- A pure `ShowTimings` value adds up the session's numbers and formats a summary line.
- `ShowFlow` feeds it from the loop, from `draw` and from the cleanup, then sends due summaries through a new `TimingLog` seam. The `sashwire` executable writes them to the unified log.

**Tech Stack:** Swift 6 (strict concurrency, warnings are errors), Swift Testing, `os.Logger`.

**Spec:** `docs/superpowers/specs/2026-12-06-session-timings-design.md`

## Global Constraints

- **TDD:** each test is seen failing before production code is written. Use Swift Testing only (`@Test`, `#expect`), never XCTest.
- **Code safety:**
  - no force unwraps, `try!` or implicitly unwrapped optionals;
  - no warnings;
  - `swift format lint --strict` must be clean;
  - new members are private unless another type needs them.
- **Privacy:** the log gets numbers only: never keys, titles, app names or pixels. Summaries, never per-event lines.
- **Summary rules:**
  - interval `5` seconds;
  - unified log subsystem `org.vinnyt.sashwire.cli` (`CodeRequirements.cliIdentifier`), category `timings`, notice level, `privacy: .public`;
  - nothing is logged for an interval in which nothing happened.
- **Coverage gate:** 95% line coverage for `SashwireCLI` (`scripts/test.sh`). The `sashwire` executable is ungated.
- **Running tests:** scrubbed only, either `scripts/test.sh` (everything) or `env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" LANG="${LANG:-en_US.UTF-8}" swift test --filter <Suite>`. Never print the environment.
- **Commits:** Conventional Commits, subject ≤ 50 characters, signed, ending with the session's trailers.

## Review Focus

1. **A new share restarts sequence numbers.** Sequence 1 after 40, or another window's frame, must not count as 39 frames skipped by the app. Test in Task 1.
2. **An event handed straight to a waiting `next()`** waited zero, not the age of some earlier stamp. Test in Task 1.
3. **A summary with inputs but no frames** has no encode, write or size parts. It must not divide by a zero count. Test in Task 2.
4. **A session that ends before 5 s** still logs its activity once, and one with no activity logs nothing. Tests in Tasks 2 and 3.
5. **A long idle gap followed by one event** gives one summary whose period is the whole gap, not a run of empty summaries. Test in Task 2.

---

### Task 1: Stopwatch seam; inbox wait stamps and frame counts

**Files:**
- Modify: `Sources/SashwireCLI/Seams.swift` (add `Stopwatch` after `Sleeper`)
- Modify: `Sources/SashwireCLI/ShowInbox.swift`
- Create: `Tests/SashwireTestSupport/FakeStopwatch.swift`
- Modify: `Tests/SashwireCLITests/ShowInboxTests.swift`, `Tests/SashwireCLITests/ShowFlowDrainTests.swift` (`ShowInbox()` → `ShowInbox(stopwatch: FakeStopwatch())`)
- Modify: `Sources/SashwireCLI/ShowState.swift` (inbox gets the state's stopwatch; see Task 3)

**Interfaces — produces:**
- `public protocol Stopwatch: Sendable { func now() -> Duration }`: monotonic time since an arbitrary fixed start.
- `public final class FakeStopwatch: Stopwatch` (test support): starts at `.zero`, `public func advance(by: Duration)`, thread-safe (`Mutex`).
- `public struct TimedEvent: Equatable, Sendable { public let event: ShowEvent; public let waited: Duration }`
- `public struct InboxCounts: Equatable, Sendable { public var replaced: Int; public var skippedByApp: Int }`
- On `ShowInbox`:
  - `public init(stopwatch: any Stopwatch)` (replaces `init()`);
  - `public func nextTimed() async -> TimedEvent?`;
  - `public var counts: InboxCounts`, cumulative;
  - `droppedFrames` is replaced by `counts.replaced`. Update its one caller, if any, in Sources or Tests.
- `next()` stays, now `await nextTimed()?.event`.

- [ ] **Step 1: Write the failing tests** in `ShowInboxTests`, using `FakeStopwatch`:
  - `"an event taken later waited from its post"`: post `quit` at 0, `advance(by: .milliseconds(250))`, then `nextTimed()` == `TimedEvent(event: quit, waited: .milliseconds(250))`.
  - `"an event handed to a waiting next waited zero"`: suspend a `nextTimed()` (use the file's existing suspend helper), advance 1 s, post `quit`. The result's `waited` == `.zero`.
  - `"a replacing frame keeps its own stamp"`: post `frame(1)` at 0, advance 100 ms, post `frame(2)`, advance 50 ms. Then `nextTimed()` == `.frame(image(2))` with waited `.milliseconds(50)`, and `counts.replaced` == 1.
  - `"gaps in a window's sequence count as skipped by the app"`: post frames 1, 2, 5 and 9 of window 42, taking each before the next. `counts.skippedByApp` == 5.
  - `"a sequence that goes back or another window's frame starts counting again"`: post 40, 1 and 3 of window 42, then 7 of window 43, taking each. With the filter at every window, `skippedByApp` == 1 (only 1→3).
- [ ] **Step 2: Run the suite; expect compile failures** (`nextTimed`, `counts`, `init(stopwatch:)` missing).
  Run: `env -i … swift test --filter ShowInboxTests`
- [ ] **Step 3: Implement.**
  - Keep each queued event and the pending frame with its post time (`stopwatch.now()`). A waiter resumed by `post` gets `waited: .zero`.
  - Count `skippedByApp` in `post`, only for frames the filter keeps, against the last kept frame's window and sequence: add `sequence - last - 1` when the window is the same and the sequence is higher.
  - Rename `droppedFrames` into `counts.replaced`.
  - Change `ShowInbox()` in the two test files and in `ShowState` (temporarily `ShowInbox(stopwatch: …)`; Task 3 passes the real one).
- [ ] **Step 4: Run `ShowInboxTests` and `ShowFlowDrainTests`; expect PASS.**
- [ ] **Step 5: Commit** `feat: stamp inbox events and count skipped frames`

### Task 2: `ShowTimings`, the summary and its line

**Files:**
- Create: `Sources/SashwireCLI/ShowTimings.swift`
- Create: `Tests/SashwireCLITests/ShowTimingsTests.swift`

**Interfaces:**
- Consumes `InboxCounts` (Task 1).
- Produces:
  - `public struct DurationStats: Equatable, Sendable`
    - `count: Int`, `total: Duration`, `max: Duration`;
    - `mutating func add(_: Duration)`, `var mean: Duration` (`.zero` when count is 0).
  - `public struct TimingSummary: Equatable, Sendable`
    - `period: Duration`, `framesDrawn: Int`, `skippedHere: Int`, `skippedByApp: Int`;
    - `lastWidth: Int?`, `lastHeight: Int?`, `bytesSent: Int`;
    - `encode`, `write`, `frameWait`, `inputWait: DurationStats`;
    - `public var line: String`.
  - `struct ShowTimings`
    - `static let interval: Duration = .seconds(5)`;
    - `init(start: Duration)`;
    - `mutating func frameDrawn(width: Int, height: Int, bytes: Int, encode: Duration, write: Duration)`;
    - `mutating func taken(_ timed: TimedEvent)`: adds `waited` to `frameWait` for `.frame` and to `inputWait` for `.input`; other events are ignored;
    - `mutating func dueSummary(at now: Duration, counts: InboxCounts) -> TimingSummary?`;
    - `func finalSummary(at now: Duration, counts: InboxCounts) -> TimingSummary?`.

**Rules the tests pin:**
- **When a summary is due:** `dueSummary` returns one when `now - start >= interval` and anything happened. "Anything happened" means a frame drawn, a frame or input taken, or a nonzero `replaced` or `skippedByApp` delta since the last summary.
  - When it returns one, the next period starts at `now` with every sum cleared, and the counts become the new baseline.
  - When it's due but nothing happened, it returns nil and the period starts at `now`.
  - Before `interval`, it returns nil and changes nothing.
- **At the end:** `finalSummary` returns the current period whatever its length, nil if nothing happened.
- **The line:** `"\(seconds, %.1f) s: frames drawn \(n), skipped here \(h), skipped by app \(a)"`, then in order:
  - `", last \(w)×\(h) px"`, when a frame was drawn;
  - `", sent \(MB, %.1f) MB"`, where MB = bytes / 1 000 000;
  - when `framesDrawn > 0`: `"; encode avg \(ms) ms, max \(ms) ms; write avg \(ms) ms, max \(ms) ms"`;
  - when `frameWait.count > 0`: `"; frame wait avg \(ms) ms, max \(ms) ms"`;
  - when `inputWait.count > 0`: `"; inputs \(count), input wait avg \(ms) ms, max \(ms) ms"`.
  - Milliseconds are whole numbers, rounded to nearest.

- [ ] **Step 1: Write the failing tests** in `ShowTimingsTests` (`@Suite("Show timings")`):
  - `"no summary before 5 seconds"`: draw a frame at start 0. `dueSummary(at: .milliseconds(4999), …)` is nil.
  - `"a due summary adds up the period and starts the next"`:
    - Draw two frames: (1512×980, 9_000_000 bytes, encode 40 ms, write 100 ms) and (1512×980, 9_400_000, 42 ms, 160 ms).
    - Take an input that waited 95 ms.
    - At 5 s with counts (replaced 4, skippedByApp 12), its `line` ==
      `"5.0 s: frames drawn 2, skipped here 4, skipped by app 12, last 1512×980 px, sent 18.4 MB; encode avg 41 ms, max 42 ms; write avg 130 ms, max 160 ms; inputs 1, input wait avg 95 ms, max 95 ms"`.
    - A second `dueSummary` at 10 s with the same counts is nil.
  - `"counts are reported as the change since the last summary"`: summaries at 5 s with (4, 12) and at 10 s with (6, 12), with one input each period. The second has `skippedHere` 2 and `skippedByApp` 0.
  - `"a summary with only input leaves out frame parts"`: one input that waited 2 ms, due at 5 s. Line == `"5.0 s: frames drawn 0, skipped here 0, skipped by app 0, sent 0.0 MB; inputs 1, input wait avg 2 ms, max 2 ms"`.
  - `"a long idle gap then one input gives one summary of the whole gap"`: `dueSummary(at: .seconds(60))` with nothing happened is nil. Then take an input and call `dueSummary(at: .seconds(66))`: its period is `.seconds(6)`. (The empty check moved the start to 60.)
  - `"the final summary reports a short period and is nil when nothing happened"`: input at 1.2 s gives `finalSummary(at: .milliseconds(1200), …)?.period` == `.milliseconds(1200)`. A fresh `ShowTimings(start: .zero).finalSummary(at: .seconds(3), counts: .init(replaced: 0, skippedByApp: 0))` is nil.
  - `"a frame's wait is reported"`: take `.frame` waited 120 ms, due at 5 s. The line contains `"; frame wait avg 120 ms, max 120 ms"`.
- [ ] **Step 2: Run; expect compile failure** (`ShowTimings` missing).
  Run: `env -i … swift test --filter ShowTimingsTests`
- [ ] **Step 3: Implement** `Sources/SashwireCLI/ShowTimings.swift` with the rules above. For formatting, use `String(format:)` with `%.1f`. Get milliseconds from `Duration.components`.
- [ ] **Step 4: Run; expect PASS.**
- [ ] **Step 5: Commit** `feat: add 5-second session timing summaries`

### Task 3: Wire the timings into the session and the executable

**Files:**
- Modify: `Sources/SashwireCLI/Seams.swift`: `TimingLog`; two new `CLIEnvironment` fields
- Modify: `Sources/SashwireCLI/ShowState.swift`: `init(sender:stopwatch:)`, `var timings`
- Modify: `Sources/SashwireCLI/ShowFlow.swift`: fields; `run` and `ShowFlow(…)` construction
- Modify: `Sources/SashwireCLI/ShowFlow+Loop.swift`: `loop`, `draw`
- Modify: `Sources/SashwireCLI/ShowFlow+Cleanup.swift`: `cleanUp`
- Create: `Tests/SashwireTestSupport/RecordingTimingLog.swift`
- Modify: every `CLIEnvironment(` site:
  - `Sources/sashwire/main.swift`;
  - `Tests/SashwireEndToEndTests/EndToEndTests.swift`;
  - in `Tests/SashwireCLITests/`: `ShowRig`, `PickerRig`, `EnvironmentFixtures`, `ShowFlowEntryTests`, `LaunchFlowTests`, `ConnectorTests`.
- Modify: `ShowFlow(` sites, `ShowRig.steps` and `PickerRig`, and the `ShowState(` sites.
- Modify: `Sources/sashwire/Adapters.swift`: `ContinuousStopwatch`, `OSLogTimingLog`
- Create: `Tests/SashwireCLITests/ShowTimingLogTests.swift`
- Modify: `README.md`: a short "Timings" section

**Interfaces:**
- Consumes Tasks 1 and 2.
- Produces:
  - `public protocol TimingLog: Sendable { func record(_ summary: TimingSummary) }`;
  - `CLIEnvironment(…, stopwatch: any Stopwatch, timingLog: any TimingLog)`, after `sleeper`;
  - `ShowFlow(link:terminal:sleeper:stopwatch:timingLog:)`;
  - `public final class RecordingTimingLog: TimingLog` (test support), modelled on `RecordingLog`:
    - `var summaries: [TimingSummary]`;
    - `func wait(count: Int) async`.
  - `ShowRig` gets `let stopwatch = FakeStopwatch()` and `let timingLog = RecordingTimingLog()`, passed into its environment.

**Behaviour:**
- **`loop`:** take events with `nextTimed()` and call `state.timings.taken(timed)` before handling. After an event is handled without ending the session, call `dueSummary(at: stopwatch.now(), counts: await state.inbox.counts)` and record any result.
- **`draw`:** time `FrameDrawing.bytes` and `write(bytes)` with `stopwatch.now()`. After a successful write, call `frameDrawn(width:height:bytes: bytes.count, encode:write:)`.
- **`cleanUp`:** first thing, record `finalSummary(at:counts:)` if non-nil.
- **Adapters:**
  - `ContinuousStopwatch` keeps the `ContinuousClock.Instant` it was made at and returns the duration since.
  - `OSLogTimingLog` uses `Logger(subsystem: CodeRequirements.cliIdentifier, category: "timings")` and logs `.notice("\(summary.line, privacy: .public)")`.
  - `main.swift` passes both.

- [ ] **Step 1: Write the failing tests** in `ShowTimingLogTests` (`@Suite("Show flow: timings")`), driving `ShowRig().run()`:
  - `"a session's activity is logged once when it ends before 5 seconds"`:
    - Answer the probe, push `.frame(ShowFlowLoopTests.frame(1))`, and wait for its drawing write.
    - Type the quit keys.
    - Then `timingLog.summaries.count` == 1, its `framesDrawn` == 1, `lastWidth` == 16, `lastHeight` == 10, and `bytesSent` == `try ShowFlowLoopTests.drawing(ShowFlowLoopTests.frame(1)).count`.
  - `"a summary is logged during the session once 5 seconds pass"`:
    - Push frame 1 and wait for its write.
    - `stopwatch.advance(by: .seconds(5))`, push frame 2, then `await timingLog.wait(count: 1)`. The first summary's `framesDrawn` ≥ 1.
    - Quit. The outcome is `ShowRig.quit`.
  - `"the log never holds the window's title"`: after the first test's session, no summary's `line` contains `ShowRig.title`, `"GitHub"` or `"Safari"`.
- [ ] **Step 2: Run; expect compile failure** (`TimingLog`, `RecordingTimingLog`, new init parameters).
  Run: `env -i … swift test --filter ShowTimingLogTests`
- [ ] **Step 3: Implement the wiring, adapters and every construction-site update.** Test sites pass `FakeStopwatch()` and `RecordingTimingLog()`.
- [ ] **Step 4: Run the whole suite and the gate.**
  Run: `scripts/test.sh`. Expected: all tests pass, and the coverage gate passes for `SashwireCLI`.
  Then run `swift build` (lint plugins) and `swift format lint --strict --recursive Package.swift Sources Tests`. Expected: clean.
- [ ] **Step 5: README.** Add a "Timings" section of 3–5 lines:
  - `sashwire` logs a 5-second summary of drawing and waiting times, numbers only;
  - read it on the Mac with
    `/usr/bin/log show --last 15m --style compact --predicate 'subsystem == "org.vinnyt.sashwire.cli" AND category == "timings"'`;
  - in zsh, plain `log` is a builtin, hence `/usr/bin/log`.
- [ ] **Step 6: Commit** `feat: log session timings every 5 seconds`

### Task 4: Ship as 0.3.1

- [ ] **Step 1:** Push the branch and open a PR referencing CAS-80. Wait for CI, squash-merge.
- [ ] **Step 2:** Release 0.3.1 by following `docs/RELEASING.md`, "Releasing from CI": the version bump and the `v0.3.1` tag on main.
- [ ] **Step 3:** Confirm the live feed lists 0.3.1:
  `curl -s https://sashwire.homelab.digital/updates/appcast.xml | grep -o '<sparkle:version>[^<]*'`.
  The owner confirms the installed app asks before updating (CAS-76's last check).
