import SashwireCore

// Following the app's new window once the shown one closes
// (`WindowFollow`).
//
//     window, after its first frame --noSuchWindow--> wait: its frames
//         dropped, the last kept under the closed row, ask for the list,
//         the follow's need of ticks in place of the hint's
//     wait --list with a new window of the app that no other pane
//         shows--> show it as Enter in the picker does, the follow
//         notice its title row (ShowFlow+Switch)
//     wait --list without one, or without the app--> the wait goes on
//     wait --tick--> limit passed: picker, "<title> closed", where Esc
//                    closes the pane, or in the last pane ends the run
//                    else: ask for the list, unless a list request is out
//     wait --Esc, prefix w--> the same picker (ShowFlow+Input)
//     wait --Ctrl-C--> the pane closes, or in the last pane the run ends
//     wait --prefix q--> quit; all else typed or clicked dropped
//     wait --its list refused for setup--> picker, the app's message,
//         where Esc closes the pane, or in the last pane ends the run
//         (ShowFlow+Switch)
//     wait --its list refused otherwise--> the same picker
//     wait --an error about the closed window: another close, its input
//         refused, or a capture failure--> nothing
//     followed window --hint tick--> the notice ends at the first tick at
//         least WindowFollow.noticeTime after the window's first frame
//     window with a note (no room to split, ShowFlow+Panes) --hint
//         tick--> the note ends as the follow notice does
//         (WindowFollow.noticeEnds(atTick:)): the title row again
//     window with a note --noSuchWindow--> the note goes with it: the
//         wait's title row is the closed notice
//     wait with a note --follow tick--> the note stays, over the closed
//         notice, until the wait ends: it goes with the closed window
//
// Every request goes through `ask(_:by:_:)`: one list request is out at
// a time, whether or not a launch waits.
extension ShowFlow {
    /// Acts on a tick when `token` is the running ticker's: acts on each
    /// pane it is due for (`TickSchedule.tick()`), in order, and runs that
    /// pane's tick (`paneTick(_:)`). A due pane's tick runs even when an
    /// earlier pane's started a ticker, which moves the token on. A tick of
    /// an earlier ticker is ignored.
    func tick(_ token: UInt64, _ state: inout ShowState) async throws(ShowEnd) {
        guard token == state.tickToken else {
            return
        }

        // `act(on:)` makes each due pane current; one the set lacks is
        // skipped.
        for pane in state.schedule.tick() where state.panes.act(on: pane) {
            try await paneTick(&state)
        }
    }

    /// Starts the wait for the app's new window once `shown` closed after
    /// its first frame. A note it had goes with it, so the closed notice
    /// is the title row; one set while the pane waits stays until the
    /// wait ends (`ShownWindow.note`). The inbox keeps none of its
    /// frames, while other panes' windows keep theirs
    /// (`admitFrames(_:plus:)`); the last stays on screen under the closed
    /// notice, drawn now, or once the help closes while it is open. A
    /// question another pane asked about it goes (`dropStaleQuestions(_:)`).
    /// The list is asked for, unless a list request is out already, whose
    /// answer comes first, and the follow's need of ticks takes the hint's
    /// place.
    func waitForNewWindow(after shown: ShownWindow, _ state: inout ShowState)
        async throws(ShowEnd)
    {
        var closed = shown
        closed.follow = .waiting(ticks: 0)
        closed.note = nil
        state.shown = closed
        await admitFrames(state)
        if !state.helpOpen {
            try await write(
                closed.titleRow(on: state.canvas(in: state.terminal), mark: state.titleMark))
        }
        try await dropStaleQuestions(&state)
        await ask(.list, &state)
        startTicker(every: WindowFollow.interval, &state)
    }

    /// Acts on `apps`, the app's list, answering a list request while the
    /// session waits: the closed window's app's new window, when it has
    /// one that no other pane shows (`PaneSet.windows(besides:)`), is
    /// shown in its place (`showFollowed(_:after:_:)`); otherwise the wait
    /// goes on. So a follow never asks about another pane's window
    /// (ShowFlow+SameWindow).
    func followNewWindow(in apps: [AppEntry], _ state: inout ShowState) async throws(ShowEnd) {
        let elsewhere = state.panes.windows(besides: state.panes.current.id)
        guard let closed = state.shown,
            let window = WindowFollow.newWindow(after: closed.window, in: apps, skipping: elsewhere)
        else {
            return
        }

        try await showFollowed(window, after: closed, &state)
    }

    /// Acts on the app's error `reply` about the closed window while the
    /// session waits for the app's new window. (A refusal of the wait's
    /// list request ends the wait in the picker, as `listRefused(_:_:)`
    /// says.) Another `.noSuchWindow`, a refusal of the closed
    /// window's input or a capture failure is the closed window's, whose
    /// share has ended: it changes nothing, and the wait goes on. Anything
    /// else ends the run, as it would over the window.
    static func waitError(_ reply: ErrorReply) throws(ShowEnd) {
        switch reply.code {
        case .noSuchWindow, .permissionMissing, .viewOnly, .internal:
            return
        default:
            throw .failed(.server(reply))
        }
    }

    // The current pane's tick: while it waits for the app's new window,
    // the follow's tick alone, which asks for the list itself and ages no
    // note: a note lasts until the wait ends. Otherwise the follow
    // notice's end and the note's, when due, then the picker's or the
    // hint's tick (`tickAsk(_:)`).
    private func paneTick(_ state: inout ShowState) async throws(ShowEnd) {
        if let shown = state.shown, case .waiting(let ticks)? = shown.follow {
            try await waitTick(ticks + 1, after: shown, &state)
            return
        }

        try await ageNotice(&state)
        try await ageNote(&state)
        await tickAsk(&state)
    }

    // The follow's `ticks`-th tick since `closed` closed. Once the
    // wait is over the picker opens with the closed notice; until then the
    // list is asked for again, unless a list request is out, as the
    // waiting pane's, which the tick acted on.
    private func waitTick(_ ticks: Int, after closed: ShownWindow, _ state: inout ShowState)
        async throws(ShowEnd)
    {
        guard !WindowFollow.waitEnds(atTick: ticks) else {
            try await pickAfterClose(closed, &state)
            return
        }

        state.shown?.follow = .waiting(ticks: ticks)
        await ask(.list, by: state.panes.current.id, &state)
    }

    /// Makes `text` the shown window's note (`ShownWindow.note`), in place
    /// of any it had. Under the help nothing is drawn: its closing draws
    /// the title row.
    func sayInTitle(_ text: String, _ state: inout ShowState) async throws(ShowEnd) {
        state.shown?.note = TitleNote(text: text)
        guard let shown = state.shown, !state.helpOpen else {
            return
        }

        try await write(shown.titleRow(on: state.canvas(in: state.terminal), mark: state.titleMark))
    }

    // Counts a hint tick after the followed window's first frame. At the
    // tick the follow notice ends at, the usual title row is drawn: not
    // under the help, whose closing draws it.
    private func ageNotice(_ state: inout ShowState) async throws(ShowEnd) {
        guard var shown = state.shown, case .followed(let notice, let ticks)? = shown.follow,
            shown.lastFrame != nil
        else {
            return
        }

        guard WindowFollow.noticeEnds(atTick: ticks + 1) else {
            state.shown?.follow = .followed(notice: notice, ticks: ticks + 1)
            return
        }

        shown.follow = nil
        state.shown = shown
        guard !state.helpOpen else {
            return
        }

        try await write(shown.titleRow(on: state.canvas(in: state.terminal), mark: state.titleMark))
    }

    // Counts a hint tick since the shown window's note was set
    // (`ShownWindow.note`). At the tick it ends at, as the follow notice
    // does (`WindowFollow.noticeEnds(atTick:)`), the title row is drawn
    // without it: not under the help, whose closing draws it.
    private func ageNote(_ state: inout ShowState) async throws(ShowEnd) {
        guard let note = state.shown?.note else {
            return
        }

        let ticks = note.ticks + 1
        guard WindowFollow.noticeEnds(atTick: ticks) else {
            state.shown?.note?.ticks = ticks
            return
        }

        state.shown?.note = nil
        guard !state.helpOpen, let shown = state.shown else {
            return
        }

        try await write(shown.titleRow(on: state.canvas(in: state.terminal), mark: state.titleMark))
    }
}
