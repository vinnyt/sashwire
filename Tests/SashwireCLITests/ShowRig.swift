import Foundation
import SashwireCore
import SashwireTestSupport

@testable import SashwireCLI

// One `sashwire show` run with a fake on every seam: an app that lists
// `apps` and stays connected, a 24 × 80 terminal of 10 × 20-pixel cells,
// in an SSH session from 10.0.0.12.
struct ShowRig {
    // The terminal's answer to the probe: graphics accepted, then DA1.
    // Without keyboard flags or a mode 1016 report: legacy keys, cells.
    static let ok = "\u{1B}_Gi=31;OK\u{1B}\\\u{1B}[?62c"

    // The answer of a terminal with Kitty keys (flags 31) that knows mode
    // 1016 (reset): graphics accepted, then the flags, 1016's setting, DA1.
    static let kittyOK = "\u{1B}_Gi=31;OK\u{1B}\\\u{1B}[?31u\u{1B}[?1016;2$y\u{1B}[?62c"

    // The input modes for `ok` and for `kittyOK`.
    static let legacy = InputModes(keyboard: .legacy, mouse: .cells)
    static let kitty = InputModes(keyboard: .kitty, mouse: .pixels)

    // 24 rows by 80 columns of 10 × 20-pixel cells.
    static let fullSize = TerminalWindowSize(
        rows: 24, columns: 80, pixelWidth: 800, pixelHeight: 480)

    // The pane under the title row of `fullSize`, showing window 42.
    static let pane = PaneSize(windowID: 42, pixelWidth: 800, pixelHeight: 460)

    static let sshConnection = "10.0.0.12 52144 10.0.0.2 22"

    static let title = "Safari — GitHub"

    // Messages the app sends before the link task reads: hello, list.
    static let openingReplies = 2

    // Messages the CLI sends to start showing: hello, list request,
    // client info, show.
    static let openingSends = 4

    // Whether the terminal answers the DA1 query that ends the cleanup's
    // write, as every terminal does, or the test types what it reads.
    enum DrainReply {
        case answered
        case unanswered
    }

    // The terminal's answer to that query.
    static let drainAnswer = "\u{1B}[?62c"

    let link: FakeLink
    let terminal: FakeTerminal
    let sleeper: FakeSleeper
    let drainReply: DrainReply

    // Times the waits of the status questions' pairs: before each, and
    // between its questions.
    let questionTimer: FakeSleeper

    // The wait before each pair.
    let questionLead: Duration

    // Reads zero until a test moves it on.
    let stopwatch = FakeStopwatch()

    // Times the limit on each of the app's answers, which never runs out.
    let answerTimer = FakeSleeper(.never)

    // Keeps the session's timing summaries.
    let timingLog = RecordingTimingLog()

    // A run against an app listing `apps` whose sends do as `sending`
    // says, in `terminal`. The probe's timeout, the parser's idle timer,
    // the hide's timeout and the drain's sleep on `sleeper`; each pair of
    // status questions waits `questionLead`, then its spacing, on
    // `questionTimer`. By default those waits never end: a pair writes
    // its first question only.
    init(
        apps: [AppEntry] = [AppFixtures.safari],
        sending: FakeLink.Sending = .succeeds,
        terminal: FakeTerminal = FakeTerminal(.size(fullSize)),
        sleeper: FakeSleeper = FakeSleeper(.never),
        drainReply: DrainReply = .answered,
        questionTimer: FakeSleeper = FakeSleeper(.never),
        questionLead: Duration = .zero
    ) {
        link = FakeLink(
            [.message(.hello(.current)), .message(.listReply(1, apps))], then: .staysOpen,
            sending: sending)
        self.terminal = terminal
        self.sleeper = sleeper
        self.drainReply = drainReply
        self.questionTimer = questionTimer
        self.questionLead = questionLead
    }

    // Window 42 of Safari, which the pane shows in a step-driven test once
    // the test sets `ShowState.shown`.
    static let window = ResolvedWindow(
        app: AppFixtures.safari,
        window: WindowEntry(id: 42, title: "GitHub", width: 1440, height: 900))

    // A sleeper whose sleeps end as `mode` says, except the hint's
    // ticker's, which wait until cancelled: a test that steps or gates the
    // probe's timeout, the idle timer or the cleanup's timeouts gets no
    // ticks in among them.
    static func sleeper(_ mode: FakeSleeper.Mode) -> FakeSleeper {
        FakeSleeper(mode, holding: ShownWindow.hintInterval)
    }

    // A show that a test drives a step at a time rather than through
    // `run`: its flow, in `terminal`, 24 × 80 unless a test says, over
    // `fake`, and the state it starts from, showing no window yet.
    static func steps(
        over fake: FakeLink = FakeLink([], then: .staysOpen),
        sleeper: FakeSleeper = FakeSleeper(.never),
        in terminal: FakeTerminal = FakeTerminal(.size(fullSize))
    ) -> (ShowFlow, ShowState) {
        let link = AppLink(fake)
        let stopwatch = FakeStopwatch()
        let state = ShowState(sender: LinkSender(link), stopwatch: stopwatch)
        let flow = ShowFlow(
            link: link, terminal: terminal, sleeper: sleeper, questionTimer: FakeSleeper(.never),
            questionLead: FixedQuestionLead(.zero), stopwatch: stopwatch,
            timingLog: RecordingTimingLog())
        return (flow, state)
    }

    // `sashwire show <target>`.
    func run(_ target: String = "Safari") async -> CLIOutcome {
        let answering = answerDrain()
        defer { answering.cancel() }

        let environment = CLIEnvironment(
            transport: EnvironmentFixtures.connecting(to: link),
            runner: FakeRunner([]),
            sleeper: sleeper,
            answerTimer: answerTimer,
            questionTimer: questionTimer,
            questionLead: FixedQuestionLead(questionLead),
            stopwatch: stopwatch,
            timingLog: timingLog,
            terminal: terminal,
            sshConnection: Self.sshConnection,
            resolvedExecutable: nil,
            userID: EnvironmentFixtures.userID
        )
        return await CLIRunner.run(["show", target], environment: environment)
    }

    // Answers the probe with `answer` once it is written, then waits until
    // the app was asked to show the window.
    func answerProbe(_ answer: String = ok) async {
        await terminal.waitForWrites(1)
        terminal.type(answer)
        await waitForShow()
    }

    // Unless the drain goes unanswered, a task that types `drainAnswer`
    // once the cleanup's write has asked for it.
    private func answerDrain() -> Task<Void, Never> {
        let terminal = terminal
        let drainReply = drainReply
        return Task {
            guard drainReply == .answered else {
                return
            }

            await terminal.waitForWrite { Self.asksForDrain($0) }
            guard !Task.isCancelled else {
                return
            }

            terminal.type(Self.drainAnswer)
        }
    }

    // Whether `bytes` are the cleanup's write that asks for DA1: it
    // leaves the session, then sends the query.
    static func asksForDrain(_ bytes: Data) -> Bool {
        let text = String(bytes: bytes, encoding: .utf8) ?? ""
        return text.hasSuffix(FrameDrawing.endSession + TerminalControl.deviceAttributesQuery)
    }

    // Returns once `show` was sent.
    func waitForShow() async {
        await link.waitForSent { $0.contains(where: Self.isShow) }
    }

    // Returns once the link task has read `count` messages after the
    // opening ones, and is waiting for the next.
    func waitForReplies(_ count: Int) async {
        await link.waitForReceives(Self.openingReplies + count + 1)
    }

    // The writes, as text.
    var writtenText: [String] {
        terminal.written.map { String(bytes: $0, encoding: .utf8) ?? "(not UTF-8)" }
    }

    // Whether `message` asks to show a window.
    static func isShow(_ message: Message) -> Bool {
        if case .show = message {
            return true
        }

        return false
    }

    // A successful run's outcome.
    static let quit = CLIOutcome(exitCode: .success, standardOutput: "", standardError: "")

    // A failed run's outcome, printing `message` (nothing when empty).
    static func failure(_ message: String) -> CLIOutcome {
        let error = message.isEmpty ? "" : "sashwire: \(message)\n"
        return CLIOutcome(exitCode: .failure, standardOutput: "", standardError: error)
    }

    // The bytes that turn legacy input off, delete every image and leave
    // the session: the cleanup's last write once the terminal's input has
    // ended, so nothing could read an answer.
    static let leaveWithoutDrain =
        TerminalControl.disableInput(legacy) + TerminalControl.leaveSession

    // `leaveWithoutDrain`, then the DA1 query whose answer ends the drain:
    // the cleanup's last write while the terminal's input is open.
    static let leave = leaveWithoutDrain + "\u{1B}[c"

    // The cleanup's last write in a Kitty terminal: the modes off and the
    // flags popped, the session left, then the drain's DA1 query.
    static let leaveKitty =
        TerminalControl.disableInput(kitty) + FrameDrawing.endSession
        + TerminalControl.deviceAttributesQuery

    // The app's `setupNeeded`: setup at the Mac isn't finished, so it
    // refuses every request, input included. The CLI shows whatever text
    // the app sends, so tests use this rather than repeat the app's text.
    static let refusal = ErrorReply(code: .permissionMissing, message: "Setup isn't finished.")

    // The prefix, then q, in `keyboard`'s protocol: what quits a show. In
    // Kitty mode Ctrl-] arrives as a key event, from
    // ghostty-1.4.0-macos-kitty.tsv, row "prefix ctrl+], then tab, q and
    // space" (a raw 0x1D is dropped there as a tap); in legacy mode as
    // 0x1D, from ghostty-1.4.0-macos-legacy.tsv, row "ctrl+]".
    static func quitKeys(_ keyboard: KeyboardProtocol) -> String {
        switch keyboard {
        case .kitty:
            "\u{1B}[93;5u\u{1B}[113;;113u"
        case .legacy:
            "\u{1D}q"
        }
    }
}
