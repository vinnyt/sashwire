import SashwireCore

// A window another pane shows, chosen again: the window list asks first,
// and nothing is sent until the answer (owner questions 5 and 6). With
// one pane nothing ever asks, nor does a follow: it passes over every
// window another pane shows (ShowFlow+Follow).
//
//     Enter or Esc back to a window, or a launch's first window, whose
//     frames another pane has (PaneSet.framing) --> the window list, in
//     place of the launch list if that is up, its header asking (nothing
//     sent):
//             Notes is in another pane. Show here? [y/n]
//         a window another pane only waits on (its follow) --> shown as
//             usual (ShowFlow+Switch)
//     y --> the window moves here: the other pane's images go and its
//           picker opens, with nothing to go back to, so Esc there closes
//           it; here the title row, one resize, the last frame; the app
//           keeps its share
//     n, Esc --> the question goes; the page as it was
//     prefix q --> quit
//     anything else --> nothing: Ctrl-C, other prefix keys, other text,
//         a paste, the mouse
//     the pane it names closes, lets the window go (as when y moves it
//         to a third pane) or waits for the app's new window --> the
//         question goes, focused or not; the page as it was, nothing sent.
//         Chosen again, the window is shown without asking, unless
//         another pane has it then
//
// Keys after the one that asks, in the same read, are read as its
// answer, never by the list.
//
// The answer is read as the picker reads keys (`ShowState.keys`), so
// Kitty taps, repeats and releases count as they do there.
//
// Two panes hold one window id only while one of them waits for the app's
// new window: the app's answers about it go to the other
// (`PaneSet.showing(_:)`), the waiting pane tells the app nothing of it,
// and a pane that lets it go hides it only when no other pane has its
// frames (`hideWindow(_:_:)`).

/// What a pane's window list asks before it shows `window`, whose frames
/// pane `other` has.
struct SameWindowQuestion: Equatable {
    let window: ResolvedWindow
    let other: PaneID

    /// The question as the header's notice in `cells` cells: the app's
    /// name and `PaneText.otherPane`, then `PaneText.answerHere`, or
    /// `PaneText.answerOnly` where that doesn't fit. The header cuts the
    /// name first, so the answer keys always show. For example
    /// `Notes is in another pane. Show here? [y/n]`.
    func notice(cells: Int) -> PickerNotice {
        let fits = CellWidth.of(PaneText.answerHere) <= cells
        let suffix = fits ? PaneText.answerHere : PaneText.answerOnly
        return PickerNotice(text: window.app.name + PaneText.otherPane, suffix: suffix)
    }
}

// An answer to the question.
private enum QuestionAnswer {
    /// `y`: move the window here.
    case here

    /// `n` or Esc: leave it where it is.
    case there

    /// Prefix `q`: end the session.
    case quit
}

extension ShowFlow {
    /// Puts the window list up in the current pane with `question` in its
    /// header, in place of the launch list if that is up, and sends
    /// nothing. The list keeps its rows, filter and selection. After a
    /// launch list, which dropped them, the pane gets the window list's
    /// need of ticks.
    func openQuestion(_ question: SameWindowQuestion, _ state: inout ShowState)
        async throws(ShowEnd)
    {
        state.launcher = nil
        state.panes.current.question = question
        if state.schedule.need(of: state.panes.current.id) != WindowPicker.refreshInterval {
            startTicker(every: WindowPicker.refreshInterval, &state)
        }
        try await drawPicker(&state)
    }

    /// The inputs the window list reads, once the current pane's question,
    /// if it has one, is answered (`answerQuestion(_:_:)`): all of
    /// `inputs` without one; else those after the answer, or none while
    /// the question stays open or once a window took the pane, as after
    /// Enter on one.
    func readQuestion(_ inputs: [TerminalInput], _ state: inout ShowState)
        async throws(ShowEnd) -> [TerminalInput]
    {
        guard state.panes.current.question != nil else {
            return inputs
        }

        let rest = try await answerQuestion(inputs, &state)
        guard state.shown == nil, state.panes.current.question == nil else {
            return []
        }

        return rest
    }

    /// Reads `inputs` as the answer to the current pane's question, each
    /// through the picker's keys (`ShowState.keys`): `y` or `Y` moves the
    /// window here (`moveHere(_:_:)`); `n`, `N` or Esc closes the
    /// question, and the page is drawn with the picker's own notice, if
    /// any; prefix `q` throws `.quit`. Only keys answer: a paste, typed
    /// text as it is, never does, nor does the mouse. Every other command
    /// does nothing. Returns the inputs after the answer; none without
    /// one.
    func answerQuestion(_ inputs: [TerminalInput], _ state: inout ShowState)
        async throws(ShowEnd) -> [TerminalInput]
    {
        guard let question = state.panes.current.question else {
            return inputs
        }

        for (index, input) in inputs.enumerated() {
            // Every input goes through the keys, so a paste's start
            // disarms the prefix as in the list, but only a key answers.
            let commands = state.keys.commands(for: input, cell: state.cell)
            guard case .key = input,
                let answer = commands.lazy.compactMap(Self.answer(to:)).first
            else {
                continue
            }
            if answer == .quit {
                throw .quit
            }

            state.panes.current.question = nil
            if answer == .here {
                try await moveHere(question, &state)
            } else {
                try await drawPicker(&state)
            }
            return Array(inputs.dropFirst(index + 1))
        }
        return []
    }

    /// `y`: moves the window `question` names from pane `question.other`
    /// to the current pane, and the app sees only a `resize`:
    /// 1. The other pane gives up the window without hiding it, deletes
    ///    its images (`clearPaneImages(_:)`) and opens its picker with
    ///    nothing to go back to, which asks for the list and sets its
    ///    need of ticks (`openPicker(notice:returnTo:_:)`).
    /// 2. Here the window is shown with nothing on screen yet and the pane
    ///    size the app was told, so `drawPane(_:before:)` tells the app
    ///    the new size and draws the last frame here.
    /// 3. The inbox keeps the window's frames, now this pane's, and the
    ///    hint's need of ticks starts.
    /// 4. Any other pane's question about the window, which named the
    ///    pane it left, goes (`dropStaleQuestions(_:)`).
    ///
    /// When this pane has no room for it, or the other pane no longer has
    /// its frames (the flow drops such a question first), it is shown as
    /// Enter shows one (`showWindow(_:origin:followNotice:_:)`).
    func moveHere(_ question: SameWindowQuestion, _ state: inout ShowState)
        async throws(ShowEnd)
    {
        let here = state.panes.current.id
        let windowID = question.window.window.id
        guard state.panes.framing(windowID) == question.other,
            var moved = state.panes.pane(question.other)?.shown,
            state.paneSize(windowID: windowID, in: state.terminal) != nil,
            state.panes.act(on: question.other)
        else {
            try await showWindow(question.window, origin: .picker, &state)
            return
        }

        state.shown = nil
        try await clearPaneImages(&state)
        try await openPicker(notice: nil, returnTo: nil, &state)

        _ = state.panes.act(on: here)
        moved.sent = nil
        moved.pointer = nil
        state.shown = moved
        let picker = state.canvas(in: state.terminal).clear
        try await drawPane(&state, before: picker)
        await admitFrames(state)
        startTicker(every: ShownWindow.hintInterval, &state)
        try await dropStaleQuestions(&state)
    }

    /// Drops every question whose premise has gone, as the pane it names
    /// closed, let the window go or waits for the app's new one
    /// (`PaneSet.dropStaleQuestions()`), and draws each asking pane's page
    /// again as it was, with its picker's own notice, if any; under the
    /// help, once it closes. Nothing is sent, and the window isn't shown:
    /// the person chooses it again. It ends acting on the pane it started
    /// on. A pane closing drops them itself, before every pane is drawn
    /// (`closePane(_:)`).
    func dropStaleQuestions(_ state: inout ShowState) async throws(ShowEnd) {
        let acting = state.panes.current.id
        for id in state.panes.dropStaleQuestions() where state.panes.act(on: id) {
            try await drawPicker(&state)
        }
        _ = state.panes.act(on: acting)
    }

    /// Asks the app to stop sharing window `windowID`, which the current
    /// pane lets go of, unless another pane has its frames
    /// (`PaneSet.framedElsewhere(_:)`): that pane's share goes on. A pane
    /// letting go of a window another pane only waits on hides it, as
    /// that pane's share ended when the window closed. `hide` gets no
    /// answer.
    func hideWindow(_ windowID: UInt32, _ state: inout ShowState) async {
        guard !state.panes.framedElsewhere(windowID) else {
            return
        }

        await send(.hide(windowID: windowID), &state)
    }

    // What `command` answers, if anything.
    private static func answer(to command: PickerCommand) -> QuestionAnswer? {
        switch command {
        case .type("y"), .type("Y"):
            .here
        case .type("n"), .type("N"), .back:
            .there
        case .quit:
            .quit
        default:
            nil
        }
    }
}
