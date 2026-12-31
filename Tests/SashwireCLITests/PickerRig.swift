import Foundation
import SashwireCore
import SashwireTestSupport

@testable import SashwireCLI

// One `sashwire` run, which opens the window picker, with a fake on every
// seam: an app that answers hello and stays connected, sending what a test
// pushes, in a terminal of `ShowRig.fullSize` unless a test gives another,
// in an SSH session from 10.0.0.12.
struct PickerRig {
    // 24 rows by 80 columns of 10 × 20-pixel cells, as the session
    // measures `ShowRig.fullSize`.
    static let fullTerminal = TerminalSize(columns: 80, rows: 24, cellWidth: 10, cellHeight: 20)

    // The writes that open the picker in a terminal with legacy keys and
    // cell mouse reports, before its first page.
    static let openingWrites = [
        ShowFlowEntryTests.probe,
        TerminalControl.enterSession + TerminalControl.enableInput(ShowRig.legacy),
    ]

    // What the CLI sends to open the picker: hello, client info, the
    // list request.
    static let openingSends: [Message] = [
        .hello(.current), .clientInfo(ClientInfo(sshClient: "10.0.0.12")), .listRequest(1),
    ]

    let link: FakeLink
    let terminal: FakeTerminal
    let sleeper: FakeSleeper
    let splits: SplitsSwitch

    // A run against an app whose sends do as `sending` says, in
    // `terminal`, with splits as `splits` says. The probe's timeout, the
    // ticker, the parser's idle timer and the drain sleep on `sleeper`,
    // which by default never wakes: the ticker never ticks.
    init(
        sending: FakeLink.Sending = .succeeds,
        terminal: FakeTerminal = FakeTerminal(.size(ShowRig.fullSize)),
        sleeper: FakeSleeper = FakeSleeper(.never),
        splits: SplitsSwitch = .off
    ) {
        link = FakeLink([.message(.hello(.current))], then: .staysOpen, sending: sending)
        self.terminal = terminal
        self.sleeper = sleeper
        self.splits = splits
    }

    // `sashwire`, with no arguments.
    func run() async -> CLIOutcome {
        let answering = answerDrain()
        defer { answering.cancel() }

        let environment = CLIEnvironment(
            transport: EnvironmentFixtures.connecting(to: link),
            runner: FakeRunner([]),
            sleeper: sleeper,
            answerTimer: FakeSleeper(.never),
            questionTimer: FakeSleeper(.never),
            questionLead: FixedQuestionLead(.zero),
            stopwatch: FakeStopwatch(),
            timingLog: RecordingTimingLog(),
            terminal: terminal,
            sshConnection: ShowRig.sshConnection,
            resolvedExecutable: nil,
            userID: EnvironmentFixtures.userID,
            splits: splits
        )
        return await CLIRunner.run([], environment: environment)
    }

    // Answers the probe with `answer` once it is written, then waits until
    // the picker's first page is drawn and a send of the list request has
    // started.
    func open(_ answer: String = ShowRig.ok) async {
        await terminal.waitForWrites(1)
        terminal.type(answer)
        await terminal.waitForWrites(3)
        await link.waitForAttempted { $0.contains(.listRequest(1)) }
    }

    // The writes, as text.
    var writtenText: [String] {
        terminal.written.map { String(bytes: $0, encoding: .utf8) ?? "(not UTF-8)" }
    }

    // A picker session that a test drives a step at a time rather than
    // through `run`: its flow over `fake`, drawing in `terminal` and
    // sleeping on `sleeper`, and the state it starts from: 24 × 80 cells,
    // the input modes of a legacy terminal, no window shown and nothing
    // drawn yet.
    static func steps(
        over fake: FakeLink = FakeLink([], then: .staysOpen),
        in terminal: FakeTerminal = FakeTerminal(.size(ShowRig.fullSize)),
        sleeper: FakeSleeper = FakeSleeper(.never)
    ) -> (ShowFlow, ShowState) {
        let link = AppLink(fake)
        let stopwatch = FakeStopwatch()
        var state = ShowState(sender: LinkSender(link), stopwatch: stopwatch)
        state.terminal = fullTerminal
        state.cell = CellSize(width: 10, height: 20)
        let flow = ShowFlow(
            link: link, terminal: terminal, sleeper: sleeper, questionTimer: FakeSleeper(.never),
            questionLead: FixedQuestionLead(.zero), stopwatch: stopwatch,
            timingLog: RecordingTimingLog())
        return (flow, state)
    }

    // The page `picker` draws on a terminal of `rows` rows by 80 columns.
    static func screen(_ picker: WindowPicker, rows: Int = 24) -> String {
        var picker = picker
        return PickerText.screen(
            picker.page(terminalRows: rows), on: .whole(columns: 80, rows: rows))
    }

    // A picker that lists `apps`.
    static func listing(_ apps: [AppEntry]) -> WindowPicker {
        var picker = WindowPicker()
        picker.listed(apps)
        return picker
    }

    // How many list requests, whatever their ids, are among `messages`.
    static func listRequests(_ messages: [Message]) -> Int {
        messages.filter { message in
            guard case .listRequest = message else {
                return false
            }

            return true
        }.count
    }

    // A task that types `ShowRig.drainAnswer` once the cleanup's write has
    // asked for it.
    private func answerDrain() -> Task<Void, Never> {
        let terminal = terminal
        return Task {
            await terminal.waitForWrite { ShowRig.asksForDrain($0) }
            guard !Task.isCancelled else {
                return
            }

            terminal.type(ShowRig.drainAnswer)
        }
    }
}
