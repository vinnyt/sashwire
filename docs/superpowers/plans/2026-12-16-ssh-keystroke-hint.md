# SSH keystroke hint (issue 24) — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** When what the terminal sends reaches the Mac batched on a clock
of about 20 ms, most likely because of OpenSSH's
`ObscureKeystrokeTiming`, say so in the shown window's title row and
explain it in the key help.

**Architecture:** Two pull requests, with the owner's measurements
between them.

- **Part 1** (Tasks 1–3, branch `feat/key-hold-pairs` from `main`):
  - Each read of the terminal is stamped on the read queue, as `read`
    returns.
  - The round-trip probe asks two status questions 10 ms apart, after a
    random lead of 0 to 20 ms. Frames are never held for them.
  - The timing summary gains the gap between the two answers.
  - Nothing on screen changes.
- **Between the parts:** the owner builds Part 1 and runs the spec's
  steps 5 to 13. Their numbers set two of Part 2's constants.
- **Part 2** (Tasks 4–6, branch `feat/key-hold-hint` from `main`, once
  Part 1 and pull request 55 have merged):
  - Each pair is classed as held, passed or no evidence.
  - 8 held pairs in a row show the hint; 4 passed pairs in a row hide
    it.
  - The title row and the key help say so.

**Tech Stack:** Swift 6, Swift Testing, SwiftPM; DSR (`CSI 5 n`,
answered with `CSI 0 n`).

**Spec:** `docs/research/2026-12-12-ssh-keystroke-hint.md`. The sections
that matter:

- 3.4: the rule.
- 4: the hint.
- 5: done when.
- 7: the owner's checks.
- 8: the owner's nine decisions. Where the text above them differs,
  the decisions win.

## Global Constraints

- **AGENTS.md and `docs/TESTING.md`.**
  - TDD: see each test fail first. A compile error for a missing symbol
    counts. A test marked `// Pin:` holds behaviour the code already
    has, and may pass as soon as it compiles.
  - Swift Testing only.
  - No warnings, and none silenced.
  - No force unwraps, `try!` or implicitly unwrapped optionals.
  - Original code only.
  - `scripts/test.sh` passes with ≥ 95 % line coverage per module.
- **SwiftLint strict.**
  - Files ≤ 400 lines; type bodies ≤ 250; function bodies ≤ 50;
    complexity ≤ 10. Test files count.
  - New tests go in the new files each task names.
- **"Run `<Suite>`"** means
  `env -i HOME="$HOME" PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin LANG=en_US.UTF-8 TMPDIR="$(getconf DARWIN_USER_TEMP_DIR)" swift test --filter <Suite>`.
  - A pass prints `Test run with … passed`.
  - Never print the environment.
  - Long output goes to a file under `.superpowers/`; read its tail.
- **Agents never run `ssh`, read or edit SSH configuration, or run the
  app.** Sashwire never changes SSH settings (spec 7).
- **Never log keystrokes or window contents.** The one new log part
  holds numbers only, with no count: `answer pair gaps min … ms, max …
  ms` (spec 7, decision 2).
- **Never hold frames for a pair** (decision 4). A pair whose second
  question's write began after a frame's write that began after the
  first question's is *spoiled*. A spoiled pair is never logged and
  never classed.
- **Values** (spec 3.4; decisions 1, 3 and 6 to 8):
  - Lead: uniform from 0 to 20 ms, both included. Question 2 is written
    10 ms after question 1's write began.
  - Held: the answers' gap g has 16 ms ≤ g < 25 ms.
  - Passed: g is within 4 ms of the gap measured between the two
    questions' writes.
  - One read (g = 0): no evidence.
  - Only Task 4, and only from the owner's numbers, may change two of
    these: the held band can start at 17.5 ms, and one read can count
    as held.
  - Show after 8 held pairs in a row; hide after 4 passed pairs in a
    row. A passed pair ends a run of held pairs, and a held pair ends a
    run of passed pairs. A pair that is no evidence changes nothing.
  - Title: `  keys held ~20 ms, prefix ?`. The window hint goes first;
    the hold hint is added only if the title keeps at least 8 cells
    after both hints.
  - The help's six lines, verbatim (Task 6).
  - The title hint is hidden after 4 passed pairs, and for the rest of
    the run once the help has been opened. The help keeps its lines
    while the hold is seen.
- **Tracked files and commit messages** contain no `#` followed by a
  digit (write "issue 24"), no issue or pull URLs of this repository,
  and no local user names, host names or home paths.
  `scripts/test_public_tree.py` checks this.
- **Commits.**
  - Conventional Commits; subject ≤ 50 characters, imperative mood;
    body wrapped at 72.
  - Signed, never `--no-verify`. One commit per task.
  - Every message ends, after a blank line, with
    `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
  - Never commit to `main`. Push or open a pull request only when the
    owner says to.
- Don't change an existing member's visibility beyond what an
  Interfaces block states.
- Line numbers in this plan may be stale; find code by symbol.

## Review Focus

1. **Quitting while a pair waits** for its lead or its spacing. No
   question may be written after the cleanup's DA1 query, or its answer
   reaches the shell as typed text once Sashwire exits. Task 2 tests
   both waits.
2. **A frame arriving during the lead or the spacing** is written at
   once. A frame during the spacing spoils the pair, which is then
   neither logged nor classed. Tasks 2 and 3.
3. **A late second question** is no evidence. This covers questions
   written 12 ms or more apart, after a late timer or a slow first
   write: "within 4 ms" of such a gap would reach the held band. This
   bound is the plan's, not the spec's; the owner confirms it before
   Part 2. Task 4.
4. **Focus moving between split panes.** The hint moves with focus,
   before ●, and never shows in an unfocused, picker or too-small pane.
   Task 5.
5. **Narrow rows.** The hold hint shows whole or not at all, the window
   hint stays, and the title keeps at least 8 cells. At 80 columns the
   title keeps 30. Task 5.

---

## Part 1: question pairs and the gap log

Branch `feat/key-hold-pairs`, from `main`. Pull request 55 also changes
`ShowFlow.swift`, `ShowFlow+Loop.swift`, `ShowFlow+Input.swift`,
`ShowState.swift`, `Seams.swift` and `main.swift`. Whichever of the two
merges second resolves the small conflicts there.

### Task 1: Stamp each read where `read` returns

**Files:**
- Modify: `Sources/SashwirePOSIX/FileDescriptorStream.swift` (`chunks`,
  `yieldChunks`, `read(upTo:)`)
- Modify: `Sources/SashwireCLI/Seams.swift` (`TerminalRead`,
  `TerminalIO.input`)
- Modify: `Sources/sashwire/Adapters.swift` (`StandardTerminal.input`)
- Modify: `Sources/SashwireCLI/ShowInbox.swift` (`TimedEvent`,
  `post(_:readAt:)`)
- Modify: `Sources/SashwireCLI/ShowFlow.swift` (`startReaders`,
  `readInput`), `ShowFlow+Loop.swift` (`loop`), `ShowFlow+Detection.swift`
  (its `nextTimed()` loop), `ShowState.swift` (`eventPostedAt`'s doc),
  `ShowFlow+Input.swift` (header comment: a read is judged by when its
  read returned)
- Modify: `Tests/SashwireTestSupport/FakeTerminal.swift`
- Test: `Tests/SashwirePOSIXTests/FileDescriptorStreamTests.swift`,
  `Tests/SashwireCLITests/ShowInboxTests.swift`,
  `Tests/SashwireCLITests/ShowRoundTripTests.swift`

**Interfaces:**
- Produces:
  - `FileDescriptorStream.chunks<Element: Sendable>(maxLength: Int = 4096, _ make: @escaping @Sendable (Data) -> Element) -> AsyncThrowingStream<Element, any Error>`.
    `make` runs on the read queue, inside the read's work, as
    `Darwin.read` returns and before the chunk is yielded.
    `chunks(maxLength:)` stays, as `chunks(maxLength:) { $0 }`.
  - `public struct TerminalRead: Equatable, Sendable` with
    `public let bytes: Data`, `public let readAt: Duration` and
    `public init(bytes:readAt:)`. It is one read of the terminal, with
    the stopwatch's reading as the read returned.
  - `TerminalIO.input(stampedBy stopwatch: any Stopwatch) -> AsyncThrowingStream<TerminalRead, any Error>`
    replaces `input()`. Its only conformers are `StandardTerminal` and
    `FakeTerminal`.
  - `ShowInbox.post(_ event: ShowEvent, readAt: Duration)` works as
    `post(_:)` does, and the event comes out carrying `readAt`.
  - `TimedEvent.readAt: Duration?` is nil unless the event was posted
    with `post(_:readAt:)`. Its init becomes
    `TimedEvent.init(event:waited:readAt: Duration? = nil)`.
  - `ShowState.eventPostedAt`: for an input event, its read's `readAt`;
    for anything else, as today. The loop and the probe's loop set it to
    `timed.readAt ?? stopwatch.now() - timed.waited`.
    `ShowTimings.taken(_:)` keeps timing the inbox wait from `waited`.
  - `FakeTerminal.type(_:)` stamps with the stopwatch last passed to
    `input(stampedBy:)`, or `.zero` before that.
    `FakeTerminal.type(_ text: String, readAt: Duration)` stamps with
    `readAt`.

- [ ] **Step 1: Write the failing tests**
  - `FileDescriptorStreamTests`,
    `@Test("chunks(maxLength:_:) makes each element as its read returns, before anyone takes it")`:
    over a pipe, write `ab`. `make` yields once to an `AsyncStream<Void>`
    and returns `bytes.count`. Await that stream's first element without
    iterating the chunks; then the chunks' first element is `2`.
  - `ShowInboxTests`,
    `@Test("an event posted with its read's time carries it out, queued or handed straight over")`:
    with the stopwatch at 5 ms, `post(.input(Data("a".utf8)), readAt: .milliseconds(2))`.
    - `nextTimed()` gives `readAt == .milliseconds(2)` and
      `waited == .zero`.
    - A second such post, made while `nextTimed()` waits (wait for
      `hasWaiter`), also gives `readAt == .milliseconds(2)`.
    - A plain `post(_:)` gives `readAt == nil`.
  - `ShowRoundTripTests`,
    `@Test("an answer is timed from when its read returned, not from when the loop took it")`:
    as `roundTripLogged`, but advance the stopwatch 50 ms, then
    `type(Self.statusAnswer, readAt: .milliseconds(20))`. Expect
    `summary.roundTrip.max == .milliseconds(20)`.
- [ ] **Step 2: Run `FileDescriptorStreamTests`, `ShowInboxTests`,
  `ShowRoundTripTests`.** Expected: compile errors, because
  `chunks(maxLength:_:)`, `post(_:readAt:)` and `type(_:readAt:)`
  don't exist yet.
- [ ] **Step 3: Implement the Interfaces.**
  - In `FileDescriptorStream`, a private generic sibling of
    `read(upTo:)` runs `make` inside the read's work. `read(upTo:)` and
    `chunks(maxLength:)` both go through it.
  - `StandardTerminal.input(stampedBy:)` is
    `inputStream.chunks { TerminalRead(bytes: $0, readAt: stopwatch.now()) }`.
  - `readInput` posts `.input(read.bytes)` with `readAt: read.readAt`.
- [ ] **Step 4: Run the three suites, then `scripts/test.sh`.**
  Expected: PASS. `FakeTerminal` stamps with the same stopwatch that
  posts, so no other test should change. If one fails, report it
  instead of changing its assertion.
- [ ] **Step 5: Commit** `feat: stamp terminal reads as they return`.

### Task 2: Ask in pairs

**Files:**
- Create: `Sources/SashwireCLI/QuestionPair.swift` (`PairPart`,
  `AskedQuestion`, `PairGap`, `ProbeReading`)
- Create: `Sources/SashwireCLI/QuestionLead.swift` (`RandomQuestionLead`)
- Create: `Tests/SashwireTestSupport/FixedQuestionLead.swift`
- Modify: `Sources/SashwireCLI/Seams.swift` (`QuestionLead`;
  `CLIEnvironment.questionTimer` and `.questionLead`)
- Modify: `Sources/sashwire/main.swift`
- Modify: `Sources/SashwireCLI/FrameOutput.swift`, `RoundTripProbe.swift`,
  `ShowFlow.swift` (init, `run`), `ShowFlow+RoundTrip.swift`,
  `ShowFlow+Cleanup.swift` (`cleanUp`)
- Modify every `CLIEnvironment(` and `ShowFlow(` in tests:
  - `ShowRig.swift` (`init`, `steps`, `run`) and `PickerRig.swift`
  - `EnvironmentFixtures.swift`, `ConnectorTests.swift`,
    `LaunchFlowTests.swift`
  - `ShowFlowEntryTests.swift`, `ShowFlowEntryTests+Connect.swift`,
    `ShowFlowEntryTests+Limit.swift`
  - `Tests/SashwireEndToEndTests/EndToEndTests.swift`
- Test: `RoundTripProbeTests.swift`, `FrameOutputTests.swift` (its three
  `ask` tests), and new files `FrameOutputPairTests.swift`,
  `QuestionLeadTests.swift`, `ShowQuestionPairTests.swift`

**Interfaces:**
- Consumes: Task 1's `TerminalRead` and `FakeTerminal.type(_:readAt:)`.
- Produces:
  - **Leads.**
    - `public protocol QuestionLead: Sendable { func next() -> Duration }`:
      the wait before a pair, from zero to `RoundTripProbe.maxLead`,
      both included.
    - `public struct RandomQuestionLead: QuestionLead`, with
      `public init()`: whole microseconds, uniform from 0 to 20 000,
      from the system's random generator.
    - `FixedQuestionLead(_ lead: Duration)` in SashwireTestSupport:
      always `lead`.
  - **Environment.**
    - `CLIEnvironment.questionTimer: any Sleeper` and
      `CLIEnvironment.questionLead: any QuestionLead`: public, and
      required init parameters after `answerTimer`. `main.swift` passes
      `ClockSleeper()` and `RandomQuestionLead()`.
    - `ShowFlow.init(link:terminal:sleeper:questionTimer:questionLead:stopwatch:timingLog:)`.
  - **Constants.** `RoundTripProbe.pairSpacing = .milliseconds(10)`;
    `RoundTripProbe.maxLead = .milliseconds(20)`.
  - **Pair types.**
    - `enum PairPart: Equatable, Sendable { case first, second, spoiledSecond }`.
      `.spoiledSecond` means a frame's write began after the first
      question's write began and before the second's.
    - `struct AskedQuestion: Equatable, Sendable`, with
      `let part: PairPart` and `let startedAt: Duration`.
    - `struct PairGap: Equatable, Sendable`, with
      `let answers: Duration` and `let questions: Duration`. `answers`
      runs from the first answer's read to the second's, and is zero
      when one read held both. `questions` runs from the first
      question's write to the second's.
    - `enum ProbeReading: Equatable, Sendable { case roundTrip(Duration); case pair(PairGap) }`.
  - **`FrameOutput`.**
    - `FrameOutput.init(terminal:stopwatch:timer:)`.
    - `FrameOutput.askPair(_ question: Data, lead: Duration, holding inbox: ShowInbox)`
      returns at once.
      - After `lead`, question 1 is queued behind any write under way,
        as `ask` queues today. With a zero lead, it is queued before
        `askPair` returns.
      - `pairSpacing` after question 1's write began, question 2 is
        queued the same way.
      - Neither wait holds frames or keeps `idle()` waiting.
      - A pair still waiting is cancelled first.
    - `FrameOutput.stopAsking()` cancels a pair still waiting. A
      question already queued is still written.
    - `FrameOutput.takeAsked() -> [AskedQuestion]` replaces
      `takeAsked() -> [Duration]`. `ask(_:holding:)` becomes private.
  - **`RoundTripProbe`.**
    - `RoundTripProbe.wrote(_ questions: [AskedQuestion])`.
    - `RoundTripProbe.answered(at:) -> ProbeReading?`:
      - The answer to a first question gives `.roundTrip`, as today.
      - The answer to a second question, right after the answer to its
        first, gives `.pair`.
      - A spoiled second, or a second whose first's answer wasn't the
        one just before, gives nil.
      - Stale questions are dropped, as today.
  - **Cleanup.** `cleanUp` calls `output.stopAsking()` with the other
    stops, before the hides.

- [ ] **Step 1: Write the failing unit tests.**
  - `RoundTripProbeTests`: the existing tests take `AskedQuestion`s.
    New:
    - "a pair's answers give the first's round trip, then the gaps":
      `wrote([first @0, second @10ms])`; then
      `answered(at: 25ms) == .roundTrip(25ms)` and
      `answered(at: 45ms) == .pair(PairGap(answers: 20ms, questions: 10ms))`.
    - "both answers in one read give a zero gap": both answered at
      25 ms, so the second gives `answers: .zero`.
    - "a spoiled pair gives its round trip and no gap; the next pair
      counts": `[first, spoiledSecond, first, second]`.
  - `QuestionLeadTests`, "random leads are whole microseconds from 0 to
    20 ms, spread over the range": over 1000 draws, each is in
    `.zero ... .milliseconds(20)` and a whole number of microseconds;
    the smallest is under 5 ms and the largest over 15 ms.
  - `FrameOutputPairTests`, with timer `FakeSleeper(.stepped)` and a
    `FakeStopwatch`:
    - "question 2 goes the spacing after question 1's write began", with
      lead 7 ms:
      - After `waitForPark()`: `recorded == [7ms]`, nothing written.
      - Stopwatch +7 ms, `advance()`: `written == [q]`.
      - At the next park: `recorded.last == 10ms`.
      - Stopwatch +10 ms, `advance()`: `written == [q, q]`.
      - `takeAsked() == [AskedQuestion(part: .first, startedAt: 7ms), AskedQuestion(part: .second, startedAt: 17ms)]`.
    - "a frame during the spacing is written at once and spoils the
      pair" (Review Focus 2), with a zero lead. While the spacing sleep
      is parked, `start(frame)`, and the frame is written before
      `advance()`. Then `written == [q, frame, q]`, and the second
      question is `.spoiledSecond`.
    - "a frame during the lead is written at once and spoils nothing":
      with lead 7 ms, a frame started while the lead is parked is
      written. The pair then comes out `.first`, `.second`.
    - "idle() doesn't wait for a waiting pair": while parked in the
      spacing, `await idle()` returns.
    - "stopAsking() in the lead writes nothing; in the spacing, only
      question 1" (Review Focus 1, unit).
    - "a new pair cancels one still waiting": while parked in the
      spacing, `askPair(lead: .zero)` gives `written == [q, q]` and
      `takeAsked()` parts `[.first, .first]`.
  - The existing `FrameOutputTests` `ask` tests call
    `askPair(_:lead: .zero, holding:)` with a `.never` timer. Their
    expectations become `[AskedQuestion(part: .first, startedAt: …)]`.
- [ ] **Step 2: Run `RoundTripProbeTests`, `QuestionLeadTests`,
  `FrameOutputTests`, `FrameOutputPairTests`.** Expected: compile
  errors.
- [ ] **Step 3: Implement** `QuestionLead`, the pair types,
  `RandomQuestionLead`, `FrameOutput` and `RoundTripProbe`.
  - The pair's task waits for question 1's write to *begin*, not to
    end. It then sleeps `pairSpacing − (now − start)`, or not at all if
    that isn't positive.
  - A frame's write counts as begun where `start` notes `begun`.
- [ ] **Step 4: Run the four suites.** Expected: PASS.
- [ ] **Step 5: Write the failing flow tests** in
  `ShowQuestionPairTests`, each with
  `ShowRig(questionTimer: FakeSleeper(.stepped), questionLead: …)`:
  - "a key asks a pair", with lead 7 ms: type a key; at the first park,
    `questionTimer.recorded == [7ms]`. Step twice, advancing the
    stopwatch 7 ms and then 10 ms; the last two writes are the
    question. Quit.
  - "quitting during the lead writes no question" (Review Focus 1).
  - "quitting during the spacing writes question 1 only, before the
    cleanup's DA1 query" (Review Focus 1): no write after the one
    holding `TerminalControl.deviceAttributesQuery` contains the
    question.
  - "a frame during the spacing is drawn before question 2" (Review
    Focus 2).

  Run `ShowQuestionPairTests`. Expected: compile errors, because
  `ShowRig` has no `questionTimer` yet.
- [ ] **Step 6: Update the fixture sites.**
  - `ShowRig.init` gains `questionTimer: FakeSleeper = FakeSleeper(.never)`
    and `questionLead: Duration = .zero`. Both are kept as properties
    and passed to `CLIEnvironment` and to `steps`.
  - Every other site passes `FakeSleeper(.never)` and
    `FixedQuestionLead(.zero)`.
  - With a zero lead and a timer that never ends, each pair writes
    question 1 only, before `askPair` returns. So no other test's
    expected bytes change: `ShowFlowInputTests`, `ShowFlowLoopTests`
    and `SetupEndToEndTests`, which list the question, keep theirs.
  - `ShowRoundTripTests` keeps its assertions: mark its tests
    `// Pin:`.
- [ ] **Step 7: Implement `ShowFlow+RoundTrip` and the cleanup.**
  - `askRoundTrip` calls `askPair` with `questionLead.next()`.
  - `.roundTrip` is handled as today. `.pair` is ignored until Task 3.
  - `cleanUp` calls `stopAsking()`.
- [ ] **Step 8: Run `ShowQuestionPairTests` and `ShowRoundTripTests`,
  then `scripts/test.sh`.** Expected: PASS.
- [ ] **Step 9: Commit** `feat: ask the terminal in question pairs`.

### Task 3: Log the answers' gap

**Files:**
- Modify: `Sources/SashwireCLI/ShowTimings.swift`,
  `ShowFlow+RoundTrip.swift`, `README.md` (Timings)
- Test: `ShowTimingsTests.swift`, `ShowQuestionPairTests.swift`

**Interfaces:**
- Consumes: `ProbeReading.pair(PairGap)` (Task 2).
- Produces:
  - `ShowTimings.pairGap(_ gap: Duration)`; `takeStatusReports` passes
    it `gap.answers`.
  - `TimingSummary.pairGaps: DurationStats`, public: how far apart the
    answers to each pair were read, zero when one read held both.
  - A period with nothing but pair gaps is still summarised.
  - The line part comes after the round trips:
    `; answer pair gaps min 9 ms, max 21 ms`. Update `line`'s doc
    example to match.

- [ ] **Step 1: Write the failing tests.**
  - `ShowTimingsTests`:
    - "pair gaps add their own part, after the round trips": with a
      round trip of 20 ms and gaps of 9 and 21 ms, the line ends with
      `; terminal round trips min 20 ms, avg 20 ms, max 20 ms; answer pair gaps min 9 ms, max 21 ms`.
      With no gaps, the line has no `answer pair` part.
    - "pair gaps alone make a summary".
  - `ShowQuestionPairTests`, with lead 7 ms and the steps from Task 2:
    - "a pair's gap is logged": `type(answer, readAt: 30ms)`, then
      `type(answer, readAt: 41ms)`. Expect `roundTrip.max == 23ms` and
      `pairGaps.min == pairGaps.max == 11ms`.
    - "one read holding both answers logs a zero gap":
      `type(answer + answer, readAt: 30ms)` gives
      `pairGaps.max == .zero`.
    - "a spoiled pair logs its round trip and no gap" (Review Focus 2).
- [ ] **Step 2: Run `ShowTimingsTests`, `ShowQuestionPairTests`.**
  Expected: compile errors.
- [ ] **Step 3: Implement.** Also edit README's Timings paragraph:
  - Its list ends: "…how long the terminal took to answer a status
    question Sashwire asks while you type, and how far apart it
    answered two such questions asked 10 ms apart."
  - Its next sentence becomes: "Numbers only, never keys, titles or
    pixels, and no count of inputs, key presses, round trips or
    answers."
- [ ] **Step 4: Run both suites, then `scripts/test.sh`.** Expected:
  PASS.
- [ ] **Step 5: Commit** `feat: log how far apart pair answers come`.

### End of Part 1

- [ ] Whole-branch review, by a fresh reviewer.
- [ ] Ask the owner before pushing and opening the pull request
  `feat: ask the terminal in question pairs`. Its description links
  issue 24 as related, not fixed, and says nothing on screen changes.
- [ ] Hand over to the owner. Agents never do this part.
  - They build the branch with
    `python3 -I scripts/build_app.py --install`.
  - They run spec section 7, steps 5 to 13, watching
    `grep --line-buffered -o 'answer pair gaps.*'` as well as the round
    trips.
  - Part 2 starts once they have posted the numbers and pull request
    55 has merged.

---

## Part 2: the hint

Branch `feat/key-hold-hint`, from `main` after Part 1 and pull request
55 have merged. Symbols below are as of pull request 55's head.

### Task 4: Class pairs and decide

**Files:**
- Create: `Sources/SashwireCLI/KeyHold.swift`
- Test: `Tests/SashwireCLITests/KeyHoldTests.swift`

**Interfaces:**
- Consumes: `PairGap` (Task 2).
- Produces:
  - `enum PairClass: Equatable, Sendable { case held, passed, noEvidence }`.
  - `enum HoldHint: Equatable, Sendable { case hidden, shown }`.
  - `struct KeyHold`:
    - Constants: `heldFrom = .milliseconds(16)`,
      `heldBelow = .milliseconds(25)`, `passedWithin = .milliseconds(4)`,
      `lateQuestions = .milliseconds(12)`,
      `oneRead: PairClass = .noEvidence`, `toShow = 8`, `toHide = 4`.
    - `static func classify(_ gap: PairGap) -> PairClass` tests, in
      this order:
      1. answers zero → `oneRead`;
      2. questions ≥ `lateQuestions` → `.noEvidence`;
      3. |answers − questions| ≤ `passedWithin` → `.passed`;
      4. `heldFrom` ≤ answers < `heldBelow` → `.held`;
      5. anything else → `.noEvidence`.
    - `mutating func note(_ gap: PairGap)` and
      `mutating func helpOpened()`.
    - `var help: HoldHint` is `.shown` from the `toShow`-th held pair in
      a row until the `toHide`-th passed pair in a row.
    - `var title: HoldHint` is `help`, except that it stays `.hidden`
      for good once `helpOpened()` has run.

- [ ] **Step 0: Set the constants from the owner's numbers.**
  - If step 13 found a terminal answering about 16.7 ms apart with the
    setting off, `heldFrom` becomes 17.5 ms.
  - If step 11 found no one-read pair with the setting off, `oneRead`
    becomes `.held`.
  - Have the owner confirm `lateQuestions` (Review Focus 3).
  - Without the numbers, stop and ask. Record the choices in the commit
    body.
- [ ] **Step 1: Write the failing tests** in `KeyHoldTests`. Questions
  are 10 ms apart unless a test says otherwise.
  - "eight held pairs show it, seven don't": answers 20 ms apart, and
    also 18 and 22.
  - "pairs answered as asked never show it": 100 pairs answered 10 ms
    apart.
  - "one read changes nothing": 7 held, 1 zero, 1 held → shown, while
    `oneRead == .noEvidence`.
  - "a passed pair ends a held run": 7 held, 1 passed, 7 held → hidden.
  - "four passed pairs hide it, three don't".
  - "a held pair ends a passed run": shown; then 3 passed, 1 held,
    3 passed → still shown.
  - "the held band": 16 ms (while `heldFrom` is 16) and 24.999 ms are
    held; 25 ms and 15 ms are no evidence.
  - "within 4 ms of the questions' gap is passed": with questions 9 ms
    apart, answers 13 ms apart are passed and 14 ms apart are no
    evidence.
  - "a late second question is no evidence" (Review Focus 3): with
    questions 12 ms apart, answers 20 ms and 12 ms apart are both no
    evidence.
  - "opening the help hides the title hint for the run, not the help's
    lines": once shown, `helpOpened()` makes `title` `.hidden` while
    `help` stays `.shown`. After 4 passed and 8 held more, `title` is
    still `.hidden`.
- [ ] **Step 2: Run `KeyHoldTests`.** Expected: compile errors.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run `KeyHoldTests`.** Expected: PASS.
- [ ] **Step 5: Commit** `feat: tell held keys from answer pairs`.

### Task 5: The hint in the title row

**Files:**
- Modify: `Sources/SashwireCLI/WindowTitle.swift`
- Modify: `ShownWindow.swift` (`titleRow`)
- Modify: `ShowState.swift` (`keyHold`, `holdHint`)
- Modify: `ShowFlow+RoundTrip.swift` (`takeStatusReports`)
- Modify: `ShowFlow+InputReads.swift`, at the caller of
  `takeStatusReports`
- Modify: `ShowFlow+Help.swift` (`openHelp`)
- Modify every `titleRow(on:mark:)` call: in `ShowFlow.swift`, `+Loop`,
  `+Panes`, `+Replies`, `+Switch` and `+Follow`
- Test: `WindowTitleTests.swift`, and new files `ShowHoldHintTests.swift`
  and `PaneHoldHintTests.swift`

**Interfaces:**
- Consumes: `KeyHold` and `HoldHint` (Task 4); `ProbeReading.pair`
  (Task 2).
- Produces:
  - `WindowTitle.holdHint = "  keys held ~20 ms, prefix ?"` (28 cells)
    and `WindowTitle.minTitleCells = 8`.
  - `WindowTitle.row(_ title: String, extra: Int, hold: HoldHint, columns: Int) -> String`.
    The suffix is `hint(extra)`, then `holdHint` if `hold == .shown`
    and `columns − cells(hint(extra)) − cells(holdHint)` is at least
    `minTitleCells`.
  - `ShownWindow.titleRow(on canvas: PaneCanvas, mark: TitleMark = .unmarked, hold: HoldHint = .hidden) -> String`:
    - `hold` reaches only the plain title row: not the note, not the
      closed or follow notices.
    - It applies only when `mark != .unfocused`.
    - Under splits, the cells counted are those `PaneTitle.row` gives,
      so ● stays and the hint shows whole or not at all.
  - `ShowState.keyHold: KeyHold`; `ShowState.holdHint: HoldHint` is
    `keyHold.title`.
  - Every `titleRow(on:mark:)` call passes `hold: state.holdHint`.
  - `takeStatusReports` notes each `.pair` in `keyHold`, and in
    `timings` (Task 3).
  - Its caller compares `holdHint` before and after. If it changed, a
    window is shown and the help is closed, the caller writes the shown
    window's title row, as `countNewWindows` does.
  - `openHelp` calls `state.keyHold.helpOpened()` first.

- [ ] **Step 1: Write the failing tests.**
  - `WindowTitleTests`:
    - "the hold hint follows the window hint":
      `row("Safari — GitHub", extra: 2, hold: .shown, columns: 80)`
      is the title, then `  +2 windows, prefix w`, then the hold hint.
      A 60-cell title is cut to 30 cells first.
    - "left out when the title would keep fewer than 8 cells", with
      extra 2: at 57 columns there is no hold hint and the window hint
      is whole; at 58 the hold hint shows.
    - "alone it needs 36 columns", with extra 0: hidden at 35, shown
      at 36.
    - `// Pin:` with `hold: .hidden`, the row is today's.
  - `ShowHoldHintTests`, with `ShowRig(questionTimer: FakeSleeper(.stepped))`,
    a zero lead and a helper `answerPair(_ rig: ShowRig, gap: Duration)`.
    The helper types a key, steps the spacing with the stopwatch at
    +10 ms, types both answers stamped `t` and `t + gap`, then moves
    the stopwatch past `RoundTripProbe.interval`.
    - "eight held pairs put the hint on the title row": after 8 pairs
      20 ms apart, a write holds `keys held ~20 ms, prefix ?`. After 7,
      none does.
    - "pairs answered as asked never do": 10 pairs 10 ms apart.
    - "four passed pairs take it off": the last title-row write has no
      hint.
    - "opening the help takes it off for the run": prefix `?`, then
      any key; the title row is redrawn without the hint. 8 more held
      pairs add no hint.
  - `PaneHoldHintTests`, with splits on:
    - "the hint is in the focused pane's title row, before ●" (Review
      Focus 4): with two panes side by side at 120 columns, the focused
      row ends with the hint, then ●.
    - "moving focus moves it" (Review Focus 4): after prefix `o`, the
      old pane's row is redrawn without the hint and the new pane's
      with it.
    - "a 39-column pane drops it when the window hint needs the room"
      (Review Focus 5): split side by side at 80 columns. With extra 2,
      there is no hold hint and the window hint is whole. With extra 0,
      the hold hint shows.
    - "never in a picker pane or a too-small pane".
- [ ] **Step 2: Run `WindowTitleTests`, `ShowHoldHintTests`,
  `PaneHoldHintTests`.** Expected: compile errors.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run the three suites, then `scripts/test.sh`.**
  Expected: PASS. The hint is hidden by default, so
  `OnePaneOutputTests`' expected bytes don't change.
- [ ] **Step 5: Commit** `feat: show held keys in the title row`.

### Task 6: The help's lines, the README and the guards

**Files:**
- Modify: `Sources/SashwireCLI/HelpText.swift`
- Modify: `ShowFlow+Help.swift` (its help screen draw)
- Modify: `README.md` ("SSH's keystroke timing obfuscation")
- Test: new `HelpHoldTests.swift`, new `NoSSHAccessTests.swift`, and
  `ShowHoldHintTests.swift`

**Interfaces:**
- Consumes: `HoldHint` and `KeyHold.help` (Task 4).
- Produces:
  - `HelpText.holdLines: [String]`, verbatim (spec 4.4):

    ```
    Keys are held on the way, about 10 ms on average.
    Most likely SSH's ObscureKeystrokeTiming,
    which hides your typing rhythm. Without it,
    anyone watching the network sees when you
    type, passwords included. Before changing it,
    read README: SSH's keystroke timing obfuscation.
    ```

  - `HelpText.lines(_ splits: SplitsSwitch, hold: HoldHint = .hidden) -> [String]`.
    With `.shown`, a blank line and `holdLines` go before
    `Any key closes this.`.
  - `HelpText.screen(columns:rows:splits:hold:)`. The help's draw
    passes `hold: state.keyHold.help`.

- [ ] **Step 1: Write the failing tests.**
  - `HelpHoldTests`:
    - "the help adds the hold lines while keys are seen held": for
      `.off` and for `.on`, the lines with `hold: .shown` are the
      lines without `Any key closes this.`, then `""`, then
      `holdLines`, then `Any key closes this.`. `// Pin:` with
      `.hidden`, the lines are unchanged.
    - "the lines name the trade-off and the README section": joined,
      they contain `passwords included` and
      `SSH's keystroke timing obfuscation`. `README.md`, found from
      `#filePath`, has the heading
      `### SSH's keystroke timing obfuscation`.
    - "nothing on screen says to turn it off": lowercased,
      `WindowTitle.holdHint` and every line of `holdLines` contain none
      of `off`, `disable`, `turn`, ` no` or `=no`.
  - `NoSSHAccessTests`, "no source runs ssh or touches its
    configuration": no `.swift` file under `Sources`, found from
    `#filePath`, contains `/usr/bin/ssh"`, `.ssh/`, `ssh_config` or
    `/etc/ssh`.
  - `ShowHoldHintTests`, "the help shows the hold lines once keys are
    seen held, and not before".
- [ ] **Step 2: Run `HelpHoldTests`, `NoSSHAccessTests`,
  `ShowHoldHintTests`.** Expected: compile errors or failures.
- [ ] **Step 3: Implement.** In README, after the section's first
  paragraph, add: "When Sashwire sees what the terminal sends arrive on
  a clock of about 20 ms, the shown window's title row says `keys held
  ~20 ms, prefix ?`, and the key help (prefix `?`) says why and points
  here. Opening the help takes the note off the title row for the rest
  of the session."
- [ ] **Step 4: Run the three suites, then `scripts/test.sh` and
  `python3 -I scripts/test_public_tree.py`.** Expected: PASS.
- [ ] **Step 5: Commit** `feat: explain held keys in the key help`.

### End of Part 2

- [ ] Whole-branch review, by a fresh reviewer.
- [ ] Ask the owner before pushing and opening the pull request. Its
  description closes issue 24 with GitHub's closing keyword.
