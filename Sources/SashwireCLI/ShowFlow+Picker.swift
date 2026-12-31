import Foundation
import SashwireCore

// The window picker in the pane: its page, its keys, the list it asks the
// app for, and the ticks on which it asks again.
//
//     enter: draw the page -> ask for the list -> the pane needs ticks
//     tick (no list request waiting) -> ask for the list; in the launch
//         list refused for setup (no apps request waiting), for the apps
//         (ShowFlow+Launch)
//         (while a window is shown, the hint's tick asks once its first
//         frame came and no list request is out: ShowFlow+Switch)
//     listReply -> list the windows, draw      error -> refusal, draw
//     input, while the window list asks whether to move a window another
//         pane shows --> y, n, Esc answer, prefix q quits, the rest does
//         nothing (ShowFlow+SameWindow)
//     input --PickerKeys--> commands --WindowPicker--> redraw | quit
//         | leave: the pane closes, or in the last pane the run ends
//           (ShowFlow+Panes)
//         | show: the window in the pane (ShowFlow+Switch)
//         | Launch…: the launch list in its place (ShowFlow+Launch)
//         | help: the help covers the page (ShowFlow+Help)
//         | a pane key: the page drawn, then the key acts (ShowFlow+Panes)
//
// Nothing here waits for the app: requests go through the sender, so Esc
// and Ctrl-C act whatever waits.

/// What carrying out one picker command did to the pane.
enum PickStep: Equatable, Sendable {
    /// The page changed; it is drawn once the read's commands are done.
    case changed

    /// A page, or the help over it, was drawn already.
    case drawn

    /// A window took the pane: the read's later commands are dropped.
    case left

    /// An ask opened and was drawn: the read's later commands are
    /// dropped, so none answers an ask the person hasn't seen.
    case asked

    /// The pane closed (`closePane(_:)`): the read's later inputs go to
    /// the pane focused then.
    case closed
}

// What one input's picker commands did to the read (`pick(_:_:)`).
private enum PickRead: Equatable {
    /// The read goes on with the next input.
    case goesOn

    /// A window took the pane, or an ask opened: the read's later inputs
    /// are dropped.
    case left

    /// The pane closed: the read's later inputs go to the pane focused
    /// then.
    case closed

    /// A pane key came, not yet carried out: the page is drawn first.
    case pane(PaneCommand)
}

extension ShowFlow {
    /// Enters the session, turning on the input modes in the same write,
    /// with the window picker in the pane, then tells the app who asks and
    /// enters the window list. The inbox keeps no frames, as no window is
    /// shown. A terminal too small for a pane is an error, as it is when
    /// the session starts with a window: one chosen in the picker would
    /// have no room.
    func startPicker(client: ClientInfo, _ state: inout ShowState) async throws(ShowEnd) {
        let size = try measure(&state)
        guard size.columns >= PaneLimits.minColumns, size.rows >= PaneLimits.minRows else {
            throw .failed(.terminalTooSmall)
        }

        state.stage = .session
        state.terminal = size
        await admitFrames(state)
        try await write(TerminalControl.enterSession + TerminalControl.enableInput(state.modes))
        await send(.clientInfo(client), &state)
        try await enterWindowList(&state)
    }

    /// Puts the window list up: draws its page, then asks for the list
    /// (`refreshWindowList(_:)`).
    func enterWindowList(_ state: inout ShowState) async throws(ShowEnd) {
        try await drawPicker(&state)
        await refreshWindowList(&state)
    }

    /// Asks the app for the window list, for the current pane, and sets
    /// the pane's need of ticks, so the pane asks again every
    /// `WindowPicker.refreshInterval` while the list is up. With a list
    /// request already out, none is sent: that one's answer lists here.
    func refreshWindowList(_ state: inout ShowState) async {
        await ask(.list, &state)
        startTicker(every: WindowPicker.refreshInterval, &state)
    }

    /// Draws the page of the list that is up, the launch list or the
    /// window list, on the pane's canvas (`ShowState.canvas(in:)`),
    /// scrolled to show the selection, its header marked as the pane's
    /// title row (`PaneTitle.pickerScreen(_:on:mark:)`). While the pane has
    /// a question (`ShowPane.question`), its notice takes the window list's
    /// own, sized to the header's cells (`PaneTitle.textCells(columns:mark:)`),
    /// so a resize fits it again. `PickerText` fits every string it draws.
    /// `before` goes at the front of the page's write
    /// (`drawPane(_:before:)`). While the help is open nothing is drawn:
    /// closing it draws the page.
    func drawPicker(_ state: inout ShowState, before: String = "") async throws(ShowEnd) {
        guard !state.helpOpen else {
            return
        }

        let canvas = state.canvas(in: state.terminal)
        var page: PickerPage
        if let launchPage = state.launcher?.page(terminalRows: canvas.rows) {
            page = launchPage
        } else {
            page = state.picker.page(terminalRows: canvas.rows)
        }
        if let question = state.panes.current.question {
            let cells = PaneTitle.textCells(columns: canvas.columns, mark: state.titleMark)
            page.notice = question.notice(cells: cells)
        }
        try await write(before + PaneTitle.pickerScreen(page, on: canvas, mark: state.titleMark))
    }

    /// Carries out the picker commands `inputs` make, in order, each in the
    /// list up when it comes, then draws the page once if any changed it.
    /// While the pane has a question, it reads the answer first
    /// (`readQuestion(_:_:)`), and only the inputs after it, if any, here.
    /// An input that opens a question returns the inputs after it, so the
    /// question reads them, and none acts in the list.
    /// Quitting throws `.quit` at once. Esc with no window to go back to,
    /// and Ctrl-C, close the pane (`closePane(_:)`), which in the last
    /// pane throws `.quit`, and return the inputs after the key, for the
    /// pane focused then. Enter on a window, or Esc back to one, shows it
    /// in the pane (`showWindow(_:origin:_:)`), dropping the commands
    /// after it; when it has no room the picker stays, drawn with the
    /// notice. Launch… puts the launch list up
    /// (`openLaunchList(_:)`), where the commands after it go. Prefix `?`
    /// opens the help over either list (`openHelp(_:)`) and returns the
    /// inputs after it, for the help to read. A pane key, which neither
    /// list sees, draws the page first if the read changed it, then acts
    /// (`paneCommand(_:_:)`), and returns the inputs after it, for
    /// the pane focused then. Otherwise none. The mouse outside the pane
    /// does nothing (a press in another pane, which moves focus, never gets
    /// here), and a click counts rows from the pane's top. A window
    /// that isn't on screen is shown only once the person agreed in the
    /// ask (`WindowPicker.asking`): a command that opens the ask draws it
    /// and drops the commands after it, as a show does.
    func pick(_ inputs: [TerminalInput], _ state: inout ShowState)
        async throws(ShowEnd) -> [TerminalInput]
    {
        let inputs = try await readQuestion(inputs, &state)
        var changed = false
        for (index, input) in inputs.enumerated() {
            switch try await pickInput(input, changed: &changed, &state) {
            case .goesOn:
                break
            case .left:
                return []
            case .closed:
                return Array(inputs.dropFirst(index + 1))
            case .pane(let command):
                try await drawPicker(if: changed, &state)
                try await paneCommand(command, &state)
                return Array(inputs.dropFirst(index + 1))
            }
            // The help, or a question the input opened, reads the rest.
            if state.helpOpen || state.panes.current.question != nil {
                return Array(inputs.dropFirst(index + 1))
            }
        }

        try await drawPicker(if: changed, &state)
        return []
    }

    /// Asks for the list again, as `tickAsk(_:)` does, when `token` is the
    /// running ticker's. A tick of an earlier ticker is ignored.
    func handleTick(_ token: UInt64, _ state: inout ShowState) async {
        guard token == state.tickToken else {
            return
        }

        await tickAsk(&state)
    }

    /// The current pane's tick asks for the list again: in the picker when
    /// no list request waits; while a window is shown, for the new-window
    /// hint, once the window's first frame came and when no list request
    /// waits. In the launch list it asks for the apps instead, while they
    /// are refused and no apps request waits. A launch waiting stops none
    /// of them.
    /// Either way one list request waits at a time however slow the app
    /// is. Before the first frame the hint asks nothing: the app may still
    /// refuse the `show`, and a list refused then is the picker's, from
    /// before Enter (`listRefused(_:_:)`). The tick's token was checked
    /// already (`tick(_:_:)`): an earlier pane's tick may have moved it.
    /// The request is the current pane's, the due one the tick acted on,
    /// focused or not: a refusal of it acts there only.
    func tickAsk(_ state: inout ShowState) async {
        guard Self.asksOnTick(state) else {
            return
        }

        let kind: PickerRequests.Kind = state.launcher == nil ? .list : .apps
        await ask(kind, by: state.panes.current.id, &state)
    }

    /// Sets the current pane's need to a tick every `interval`, counted
    /// from now (`TickSchedule`), and starts the one ticker again at the
    /// fastest need of any pane (`restartTicker(_:)`).
    func startTicker(every interval: Duration, _ state: inout ShowState) {
        state.schedule.need(interval, for: state.panes.current.id)
        restartTicker(&state)
    }

    /// Drops the current pane's need of ticks, then starts the ticker again
    /// at the other panes' fastest need, or stops it when no pane needs
    /// ticks. A tick the old one already posted is ignored: the token moves
    /// on.
    func stopTicker(_ state: inout ShowState) {
        state.schedule.drop(state.panes.current.id)
        restartTicker(&state)
    }

    // Stops the running ticker, if any, moving the token on, then starts
    // one in its place unless no pane needs ticks: a task that posts
    // `.tick` with its token every `schedule.interval` on the session's
    // sleeper, until it is cancelled.
    private func restartTicker(_ state: inout ShowState) {
        state.ticker?.cancel()
        state.ticker = nil
        state.tickToken += 1
        guard let interval = state.schedule.interval else {
            return
        }

        let token = state.tickToken
        let inbox = state.inbox
        let sleeper = sleeper
        state.ticker = Task {
            while true {
                do {
                    try await sleeper.sleep(for: interval)
                } catch {
                    return
                }

                await inbox.post(.tick(token))
            }
        }
    }

    // Whether a tick asks for the list in `state`, as `tickAsk(_:)` says.
    private static func asksOnTick(_ state: ShowState) -> Bool {
        if let launcher = state.launcher {
            guard case .refused = launcher.status else {
                return false
            }

            return !state.requests.waits(.apps)
        }
        guard let shown = state.shown else {
            return !state.requests.waits(.list)
        }

        return shown.lastFrame != nil && !state.requests.waits(.list)
    }

    // Draws the page of the list that is up when `changed`.
    private func drawPicker(if changed: Bool, _ state: inout ShowState) async throws(ShowEnd) {
        if changed {
            try await drawPicker(&state)
        }
    }

    // Carries out the picker commands `input` makes, in order, each in the
    // list up when it comes, as `pick(_:_:)` describes. `changed` says
    // whether the page needs drawing once the read is done: a command
    // that changed it sets it, one that drew it clears it. A pane key is
    // caught ahead of either list, and left for `pick` to carry out. The
    // mouse stays in the pane (`paneCommands(for:_:)`).
    private func pickInput(
        _ input: TerminalInput, changed: inout Bool, _ state: inout ShowState
    ) async throws(ShowEnd) -> PickRead {
        for command in Self.paneCommands(for: input, &state) {
            if case .pane(let paneCommand) = command {
                return .pane(paneCommand)
            }
            switch try await pickStep(command, &state) {
            case .changed:
                changed = true
            case .drawn:
                changed = false
            case .left, .asked:
                return .left
            case .closed:
                return .closed
            }
        }
        return .goesOn
    }

    // The picker commands `input` makes in the current pane, whose cells
    // hold the mouse: a report outside them makes none, and a click's row
    // is counted from the pane's top, as its page is drawn. A pane that
    // fills the terminal takes every report, as 1.1's one pane does, even
    // one past the terminal's cells, as a pixel report from its padding
    // can be.
    private static func paneCommands(for input: TerminalInput, _ state: inout ShowState)
        -> [PickerCommand]
    {
        let canvas = state.canvas(in: state.terminal)
        let cells = canvas.cells
        if case .mouse(let report) = input, !canvas.fillsTerminal,
            !PaneMouse.lies(report, in: cells, encoding: state.modes.mouse, cell: state.cell)
        {
            return []
        }

        return state.keys.commands(for: input, cell: state.cell).map { command in
            guard case .click(let row) = command else {
                return command
            }

            return .click(row: row - cells.row)
        }
    }

    // Carries out `command` in the list up when it comes: the launch list,
    // or the window list.
    private func pickStep(_ command: PickerCommand, _ state: inout ShowState)
        async throws(ShowEnd) -> PickStep
    {
        // Read first: `launcher` forwards to the current pane, so changing
        // it holds all of `state`, which can't be read then.
        let rows = state.canvas(in: state.terminal).rows
        if let outcome = state.launcher?.handle(command, terminalRows: rows) {
            return try await launchStep(outcome, &state)
        }

        return try await windowCommand(command, &state)
    }

    // Carries out `command` in the window list, which is up.
    private func windowCommand(_ command: PickerCommand, _ state: inout ShowState)
        async throws(ShowEnd) -> PickStep
    {
        // Read first, as in `pickStep(_:_:)`.
        let rows = state.canvas(in: state.terminal).rows
        switch state.picker.handle(command, terminalRows: rows) {
        case .redraw:
            // Only a command that opens an ask leaves one open.
            guard state.picker.asking != nil else {
                return .changed
            }

            try await drawPicker(&state)
            return .asked
        case .quit:
            throw .quit
        case .leave:
            try await closePane(&state)
            return .closed
        case .show(let window):
            return try await shown(window, bringHere: nil, &state)
        case .bringHere(let window):
            return try await shown(window, bringHere: .agreed, &state)
        case .help:
            try await openHelp(&state)
            return .drawn
        case .openLaunchList:
            try await openLaunchList(&state)
            return .drawn
        }
    }

    // Shows `window`, chosen in the window list, with `bringHere` in its
    // show request: `.agreed` only for the window the person agreed, in
    // the ask, to bring onto the Mac's screen.
    private func shown(
        _ window: ResolvedWindow, bringHere: BringHere?, _ state: inout ShowState
    ) async throws(ShowEnd) -> PickStep {
        try await showWindow(window, origin: .picker, bringHere: bringHere, &state)
        // No room, or another pane shows it: the page was drawn with the
        // notice, or the question.
        return state.shown == nil ? .drawn : .left
    }
}
