import Foundation
import SashwireCore

/// Where a session starts.
enum SessionStart: Equatable, Sendable {
    /// `sashwire`: the window picker.
    case picker

    /// `sashwire show <target>`: the window `target` names.
    case window(ShowTarget)
}

/// Why the session ended, whose pane showed the picker or a window. Its
/// steps throw it to end the session; the cleanup then runs once.
enum ShowEnd: Error, Equatable {
    /// The person pressed the prefix, then `q` or `Q`; or Ctrl-C while
    /// the terminal was probed; or, in the last pane, Esc or Ctrl-C in the
    /// picker, Ctrl-C before the first frame of a window chosen there, or
    /// prefix `x` (`ShowFlow.closePane(_:)`).
    case quit

    /// The session went away: a terminate signal, or the terminal's input
    /// ended. Nothing is printed.
    case ended

    /// Something failed; its message is printed.
    case failed(CLIFailure)

    /// The run's outcome: success for `quit`, otherwise failure, printing
    /// the failure's message if there is one.
    var outcome: CLIOutcome {
        switch self {
        case .quit:
            CLIOutcome(exitCode: .success, standardOutput: "", standardError: "")
        case .ended:
            CLIOutcome(exitCode: .failure, standardOutput: "", standardError: "")
        case .failed(let failure):
            CLIRunner.outcome(for: failure)
        }
    }
}

/// Runs the session that `sashwire` and `sashwire show` start: one pane
/// over the terminal, showing the window picker or a window, until the
/// person quits or the session ends.
///
///     raw mode -> probe -> session -> picker: clientInfo, page, listRequest
///                                  -> window: title row, clientInfo, show
///              -> loop
///
/// Readers post into one `ShowInbox`, which the session reads: typed
/// bytes, signals, the app's messages and the ticker's ticks, which ask
/// for the list for the picker or, while a window is shown, for its
/// new-window hint. Each step throws `ShowEnd` to end the session; however
/// it ends, `cleanUp(_:)` runs once and undoes what was set up.
struct ShowFlow {
    // What the session opens with once the window to show, if any, is
    // found.
    private enum Opening {
        case picker
        case window(ResolvedWindow)
    }

    /// The connection to Sashwire.app.
    let link: AppLink

    /// The terminal the session draws its pane in: the picker or a window.
    let terminal: any TerminalIO

    /// Times the probe, the parser's idle timer, the ticker, and the
    /// cleanup's hide timeout and drain.
    let sleeper: any Sleeper

    /// Gives the wait before each pair of status questions.
    let questionLead: any QuestionLead

    /// Stamps the inbox's events and times each frame's drawing.
    let stopwatch: any Stopwatch

    /// Takes a summary of those timings every `ShowTimings.interval`, and
    /// what is left when the session ends.
    let timingLog: any TimingLog

    /// Writes frames and status questions to `terminal` without holding up
    /// the loop. Every other write waits for the writes under way first.
    let output: FrameOutput

    /// A show over `link` in `terminal`, timed with `sleeper` and
    /// `stopwatch`, logging its timings to `timingLog`. Its question
    /// pairs wait `questionLead`'s leads, and their spacing, on
    /// `questionTimer`.
    init(
        link: AppLink, terminal: any TerminalIO, sleeper: any Sleeper,
        questionTimer: any Sleeper, questionLead: any QuestionLead, stopwatch: any Stopwatch,
        timingLog: any TimingLog
    ) {
        self.link = link
        self.terminal = terminal
        self.sleeper = sleeper
        self.questionLead = questionLead
        self.stopwatch = stopwatch
        self.timingLog = timingLog
        output = FrameOutput(terminal: terminal, stopwatch: stopwatch, timer: questionTimer)
    }

    // Runs the session from `opening`, telling the app it comes from
    // `client`, with splits as `splits` says, until it ends. The link is
    // closed and the terminal restored before it returns.
    private func run(_ opening: Opening, client: ClientInfo, splits: SplitsSwitch) async
        -> CLIOutcome
    {
        var state = ShowState(sender: LinkSender(link), stopwatch: stopwatch)
        state.splits = splits
        let end: ShowEnd
        do throws(ShowEnd) {
            try await session(opening, client: client, &state)
        } catch {
            end = error
        }

        await cleanUp(state)
        return end.outcome
    }

    /// How `event` ends the session, if it does: a terminate signal or the
    /// end of input ends it; the app closing the connection or the link
    /// failing is an error.
    static func end(for event: ShowEvent) -> ShowEnd? {
        switch event {
        case .signal(.terminate), .inputClosed:
            .ended
        case .serverClosed:
            .failed(.serverClosed)
        case .linkFailed(let failure):
            .failed(failure)
        case .input, .signal(.resize), .frame, .server, .timeout, .inputIdle, .tick:
            nil
        }
    }

    /// Whether `event` means nothing more can be read from the terminal:
    /// its input ended, or reading it failed.
    static func endsInput(_ event: ShowEvent) -> Bool {
        event == .inputClosed || event == .linkFailed(.terminalLost)
    }

    /// The cell size `size`'s pixels give, or nil when it reports none.
    static func cellSize(of size: TerminalWindowSize) -> CellSize? {
        ShowGeometry.cellSize(
            columns: size.columns, rows: size.rows, pixelWidth: size.pixelWidth,
            pixelHeight: size.pixelHeight)
    }

    /// The terminal's size now, in cells of the size its pixels give, or of
    /// the last size known when it reports none, which `state` keeps.
    /// Reading the size failing means the terminal is lost.
    func measure(_ state: inout ShowState) throws(ShowEnd) -> TerminalSize {
        let size: TerminalWindowSize
        do {
            size = try terminal.windowSize()
        } catch {
            throw .failed(.terminalLost)
        }

        if let cell = Self.cellSize(of: size) {
            state.cell = cell
        }
        return TerminalSize(
            columns: size.columns, rows: size.rows, cellWidth: state.cell.width,
            cellHeight: state.cell.height)
    }

    /// Writes `text`. A failed write means the terminal is lost.
    func write(_ text: String) async throws(ShowEnd) {
        try await write(Data(text.utf8))
    }

    /// Writes `bytes`. A failed write means the terminal is lost.
    func write(_ bytes: Data) async throws(ShowEnd) {
        await output.idle()
        do {
            try await terminal.write(bytes)
        } catch {
            throw .failed(.terminalLost)
        }
    }

    // Sets the session up with `opening` in the pane, then handles events
    // until the session ends. The picker's keys read the modes the probe
    // found, whatever the pane opens with.
    private func session(
        _ opening: Opening, client: ClientInfo, _ state: inout ShowState
    ) async throws(ShowEnd) -> Never {
        let size = try enterRawMode(&state)
        startReaders(&state)
        (state.cell, state.modes) = try await detect(size, &state)
        state.keys = PickerKeys(modes: state.modes, splits: state.splits)
        switch opening {
        case .picker:
            try await startPicker(client: client, &state)
        case .window(let window):
            try await startSession(window, client: client, &state)
        }
        try await loop(&state)
    }

    // The terminal's size, once it is in raw mode. Signals are watched
    // first, so from then on SIGTERM or SIGHUP is an event to clean up
    // after, not the end of a process that leaves the terminal raw. The
    // size or raw mode failing means there is no terminal to show in.
    private func enterRawMode(_ state: inout ShowState) throws(ShowEnd) -> TerminalWindowSize {
        let size: TerminalWindowSize
        do {
            size = try terminal.windowSize()
        } catch {
            throw .failed(.noTerminal)
        }

        watchSignals(&state)
        do {
            try terminal.enterRawMode()
        } catch {
            throw .failed(.noTerminal)
        }

        state.stage = .rawMode
        return size
    }

    // Takes the signal stream now, which starts watching, and starts the
    // task that posts its signals.
    private func watchSignals(_ state: inout ShowState) {
        let signals = terminal.signals()
        let inbox = state.inbox
        let link = link
        state.signalWatch = Task { await Self.post(signals, into: inbox, closing: link) }
    }

    // Starts the tasks that post typed bytes and the app's messages into
    // the inbox.
    private func startReaders(_ state: inout ShowState) {
        let inbox = state.inbox
        let terminal = terminal
        let stopwatch = stopwatch
        let link = link
        state.readers = [
            Task { await Self.readInput(terminal.input(stampedBy: stopwatch), into: inbox) },
            Task { await Self.readReplies(from: link, into: inbox) },
        ]
    }

    // Enters the session, turning on the input modes in the same write,
    // and draws `window`'s title row, then asks the app to share it at the
    // pane's size. The pane shows it from then on, its input read in the
    // keyboard protocol the probe found, and the inbox keeps only its
    // frames; the hint's ticks start, as for every show. A terminal too
    // small for a pane at the start is an error.
    private func startSession(
        _ window: ResolvedWindow, client: ClientInfo, _ state: inout ShowState
    ) async throws(ShowEnd) {
        let size = try measure(&state)
        guard let pane = state.paneSize(windowID: window.window.id, in: size) else {
            throw .failed(.terminalTooSmall)
        }

        state.stage = .session
        try await write(TerminalControl.enterSession + TerminalControl.enableInput(state.modes))
        let forwarder = InputForwarder(
            windowID: window.window.id, keyboard: state.modes.keyboard, splits: state.splits)
        let shown = ShownWindow(window: window, origin: .command, forwarder: forwarder, pane: pane)
        try await write(shown.titleRow(on: state.canvas(in: size), mark: state.titleMark))
        state.shown = shown
        await admitFrames(state)
        await link.send(.clientInfo(client))
        await link.send(.show(pane))
        state.terminal = size
        startTicker(every: ShownWindow.hintInterval, &state)
    }

    // Posts each read of typed bytes with the time it returned, then
    // `.inputClosed` when the input ends. A read that fails means the
    // terminal is lost.
    private static func readInput(
        _ input: AsyncThrowingStream<TerminalRead, any Error>, into inbox: ShowInbox
    ) async {
        do {
            for try await read in input {
                await inbox.post(.input(read.bytes), readAt: read.readAt)
            }
            await inbox.post(.inputClosed)
        } catch {
            await inbox.post(.linkFailed(.terminalLost))
        }
    }

    // Posts each signal. After posting `.terminate` it closes `link` at
    // once, so the app stops sharing even while a terminal write is stuck;
    // that write isn't interrupted, and the show ends once it returns.
    // Posting first keeps `.terminate` ahead of the link reader's
    // `.serverClosed`. A stream that ends without `.terminate` means no
    // more signals will come, not that the session ended.
    private static func post(
        _ signals: AsyncStream<TerminalSignal>, into inbox: ShowInbox, closing link: AppLink
    ) async {
        for await signal in signals {
            await inbox.post(.signal(signal))
            if signal == .terminate {
                await link.close()
            }
        }
    }

    // Posts every message from the app as `.server(_:)`, error replies
    // and frames of any window among them, then how the link ended: closed
    // by the app, or failed. The inbox drops frames of windows not shown;
    // the flow acts on each reply and error by its id or key
    // (`handleServerMessage(_:_:)`).
    private static func readReplies(from link: AppLink, into inbox: ShowInbox) async {
        do throws(CLIFailure) {
            while true {
                await inbox.post(.server(try await link.next()))
            }
        } catch {
            await inbox.post(error == .serverClosed ? .serverClosed : .linkFailed(error))
        }
    }
}

extension ShowFlow {
    /// `sashwire` or `sashwire show <target>`: connects to Sashwire.app,
    /// then runs the session from `start` in `environment`'s terminal. A
    /// window to show is found in the app's list first, before the
    /// terminal is touched. Until then each of the app's answers, its
    /// hello and the list, has `AnswerLimit`'s time to come; the session
    /// has no limit. Once open, the link is closed on every path.
    static func run(_ start: SessionStart, environment: CLIEnvironment) async -> CLIOutcome {
        let link: AppLink
        do throws(CLIFailure) {
            link = AppLink(try await Connector(environment: environment).connect())
        } catch {
            return CLIRunner.outcome(for: error)
        }

        let opening: Opening
        do throws(CLIFailure) {
            try await link.handshake()
            let limit = AnswerLimit(timer: environment.answerTimer)
            opening = try await Self.opening(for: start, over: link, within: limit)
        } catch {
            await link.close()
            return CLIRunner.outcome(for: error)
        }

        let flow = ShowFlow(
            link: link, terminal: environment.terminal, sleeper: environment.sleeper,
            questionTimer: environment.questionTimer, questionLead: environment.questionLead,
            stopwatch: environment.stopwatch, timingLog: environment.timingLog)
        let client = ClientInfo(sshConnection: environment.sshConnection)
        return await flow.run(opening, client: client, splits: environment.splits)
    }

    // What the session opens with: the picker, or the window `target`
    // names in the app's list, which must come within `limit`.
    private static func opening(
        for start: SessionStart, over link: AppLink, within limit: AnswerLimit
    ) async throws(CLIFailure) -> Opening {
        guard case .window(let target) = start else {
            return .picker
        }

        let apps = try await limit.answer(from: link) { () throws(CLIFailure) in
            try await link.windows()
        }
        return .window(try TargetResolver.resolve(target, in: apps).get())
    }
}
