import Foundation
import SashwireCore

// Switching what the pane shows, the picker or a window, in place, and
// the new-window hint while a window is shown.
//
//     picker --Enter, Esc back, or a launch's first window--> showWindow
//         no room -> the picker stays: the window list's notice, or the
//                    launch list's failure, which ends its start
//         another pane has its frames -> the window list asks first,
//                    sending nothing (ShowFlow+SameWindow)
//         room -> window: title row, show (while a launch waits too),
//                 the hint's need of ticks in place of the picker's
//     window --prefix w--> leave: hide, frames off --> picker, Esc back
//     window from the picker, before its first frame --Esc--> leave -->
//         picker, Esc closes the pane (quits in the last)
//     window, after its first frame --tick, no list request out-->
//         ask for the list
//     window --a list reply answering a list request--> count the shown
//         app's new windows, the title row drawn again when the count
//         changed; while the session waits for the app's new window, look
//         for one there instead (ShowFlow+Follow, ShowFlow+Replies)
//     window --its list request refused-->
//         before its first frame: the picker's from before Enter, dropped
//         after it: permissionMissing -> picker, the message, Esc closes
//                       the pane (quits in the last): setup at the Mac
//                       isn't finished, waiting for the app's new window
//                       or not
//                   while waiting for the app's new window -> picker,
//                       "<title> closed" (ShowFlow+Follow)
//                   any other -> picker, the message, Esc back
//     window --an error about it-->
//         before its first frame: from the picker -> picker, the message
//                                 from sashwire show -> the run ends
//         after it: noSuchWindow -> wait for the app's new window, then
//                       show it, or the picker, "<title> closed"
//                       (ShowFlow+Follow)
//                   permissionMissing -> picker, the message, Esc closes
//                       the pane (quits in the last)
//                   internal -> picker, the message, Esc back
//                   anything else -> the run ends
//         while waiting for the app's new window: noSuchWindow,
//             permissionMissing, internal -> the closed window's, nothing;
//             anything else -> the run ends (ShowFlow+Follow)
//
// Every open of the picker is the window list's entry: draw, ask for the
// list, and the pane needs ticks.
extension ShowFlow {
    /// Shows `window` in the pane in place of the picker; `origin` says
    /// where it came from. With no usable pane (`ShowState.paneSize`
    /// nil) the picker stays, with `WindowPicker.tooSmall` in its header:
    /// the launch list's start, whose app's window it was, ends with it.
    /// When another pane has the window's frames (`PaneSet.framing(_:)`),
    /// the window list asks first (`openQuestion(_:_:)`), and nothing is
    /// sent; a window another pane only waits on, since it closed, is
    /// shown as usual.
    ///
    /// Otherwise the launch list goes, the inbox keeps the window's frames
    /// as well as every other pane's (`admitFrames(_:plus:)`), the pane is
    /// cleared under its title row (once the help closes, when a launch's
    /// answer comes under it), and the app is
    /// asked to share it at the pane's size through `send(_:_:)`, so
    /// nothing waits for the app, a launch that waits included. Picker
    /// requests already sent keep waiting: their answers are taken off by
    /// id when they come
    /// (`handleServerMessage(_:_:)`). Input to the window waits for its
    /// first frame, as at the start of `sashwire show`. The picker's need
    /// of ticks gives way to the hint's, every `ShownWindow.hintInterval`; the
    /// hint's count starts at 0. A window followed to after the shown one
    /// closed has `followNotice` (`WindowFollow`) as its title row from
    /// the start, until the notice ends. The show request carries
    /// `bringHere`, `.agreed` only when the person agreed in the picker's
    /// ask; the pane kept for the resize check (`ShownWindow.pane`) is
    /// without it, so no resize carries it.
    func showWindow(
        _ window: ResolvedWindow, origin: ShowOrigin, followNotice: String? = nil,
        bringHere: BringHere? = nil, _ state: inout ShowState
    ) async throws(ShowEnd) {
        let windowID = window.window.id
        guard let pane = state.paneSize(windowID: windowID, in: state.terminal) else {
            if state.launcher == nil {
                state.picker.note(PickerNotice(text: WindowPicker.tooSmall))
            } else {
                state.launcher?.failed(WindowPicker.tooSmall)
            }
            try await drawPicker(&state)
            return
        }
        if let other = state.panes.framing(windowID), other != state.panes.current.id {
            try await openQuestion(SameWindowQuestion(window: window, other: other), &state)
            return
        }

        state.launcher = nil
        await admitFrames(state, plus: windowID)
        let forwarder = InputForwarder(
            windowID: windowID, keyboard: state.modes.keyboard, splits: state.splits)
        var shown = ShownWindow(window: window, origin: origin, forwarder: forwarder, pane: pane)
        shown.follow = followNotice.map { .followed(notice: $0, ticks: 0) }
        if !state.helpOpen {
            let canvas = state.canvas(in: state.terminal)
            try await write(canvas.clear + shown.titleRow(on: canvas, mark: state.titleMark))
        }
        let request = PaneSize(
            windowID: pane.windowID, pixelWidth: pane.pixelWidth,
            pixelHeight: pane.pixelHeight, bringHere: bringHere)
        await send(.show(request), &state)
        state.shown = shown
        startTicker(every: ShownWindow.hintInterval, &state)
    }

    /// Opens the window picker in the pane, with `notice` in its header
    /// until the next key (a setup notice also ends at the next list
    /// answer, `WindowPicker.notice`), and Esc going back to `returnTo`,
    /// or, when it is nil, closing the pane (quitting in the last). The
    /// picker keeps what it listed, its filter and its selection; it is
    /// drawn, asks for the list and needs
    /// ticks again.
    func openPicker(notice: PickerNotice?, returnTo: ResolvedWindow?, _ state: inout ShowState)
        async throws(ShowEnd)
    {
        state.picker.returnWindow = returnTo
        if let notice {
            state.picker.note(notice)
        }
        try await enterWindowList(&state)
    }

    /// Prefix `w`: hides the shown window and opens the picker, where Esc
    /// goes back to it.
    func pickAnother(_ state: inout ShowState) async throws(ShowEnd) {
        guard let shown = state.shown else {
            return
        }

        try await leaveWindow(shown, &state)
        try await openPicker(notice: nil, returnTo: shown.window, &state)
    }

    /// Takes `closed`, a window that closed, off the pane and opens the
    /// picker with `WindowPicker.closedNotice(_:)`; Esc there closes the
    /// pane (quits in the last).
    func pickAfterClose(_ closed: ShownWindow, _ state: inout ShowState) async throws(ShowEnd) {
        let notice = WindowPicker.closedNotice(closed.window.title)
        try await backToPicker(from: closed, notice: notice, &state)
    }

    /// Shows `window`, the app's new window, in place of `closed`, which
    /// closed: `closed` leaves the pane, and `window` is shown as Enter in
    /// the picker shows one, the follow notice its title row. With no room
    /// for it the picker opens with `WindowPicker.tooSmall`; Esc there
    /// closes the pane (quits in the last).
    func showFollowed(
        _ window: ResolvedWindow, after closed: ShownWindow, _ state: inout ShowState
    ) async throws(ShowEnd) {
        guard state.paneSize(windowID: window.window.id, in: state.terminal) != nil else {
            let notice = PickerNotice(text: WindowPicker.tooSmall)
            try await backToPicker(from: closed, notice: notice, &state)
            return
        }

        try await leaveWindow(closed, &state)
        let notice = WindowFollow.notice(closed.window, window)
        try await showWindow(window, origin: .picker, followNotice: notice, &state)
    }

    /// Esc before the first frame of `shown`, a window chosen in the
    /// picker: hides it and opens the picker, where Esc closes the pane
    /// (quits in the last), as no window was ever on screen to go back to.
    func cancelShow(_ shown: ShownWindow, _ state: inout ShowState) async throws(ShowEnd) {
        try await leaveWindow(shown, &state)
        try await openPicker(notice: nil, returnTo: nil, &state)
    }

    /// Acts on the app's error reply `reply` while the terminal is probed,
    /// or about the shown window (`ErrorKey.window`, routed by
    /// `handleServerMessage(_:_:)`). While none is shown, it ends the run
    /// with the app's message.
    ///
    /// Before the shown window's first frame the app refused to show it:
    /// one chosen in the picker goes back to the picker with the app's
    /// message in its header; one `sashwire show` started with ends the
    /// run, as no picker was up. After it, `.noSuchWindow` means the window
    /// closed: the session waits for the app's new window
    /// (`waitForNewWindow(after:_:)`), and while it waits, the closed
    /// window's errors go to `waitError(_:)`. A missing
    /// permission means setup at the Mac isn't finished, as when a
    /// permission was turned off during the show and the app refused its
    /// input: the window leaves the pane and the picker opens with the
    /// app's message, and Esc there closes the pane (quits in the last),
    /// as no window can be shown until setup is done. `.internal` is the app failing, as when
    /// the window moved to another display or capture stopped: the picker
    /// opens with its message, and Esc goes back to the window, whatever
    /// opened it. `.viewOnly` is the app refusing input for a window it
    /// goes on showing: the title row says why for a while. Anything else
    /// ends the run.
    ///
    /// The first frame is the first the show took (`ShownWindow.lastFrame`):
    /// input goes out only after it, so a refusal of input can't come
    /// before it.
    func handleServerError(_ reply: ErrorReply, _ state: inout ShowState) async throws(ShowEnd) {
        guard let shown = state.shown else {
            throw .failed(.server(reply))
        }

        guard shown.lastFrame != nil else {
            guard shown.origin == .picker else {
                throw .failed(.server(reply))
            }

            try await backToPicker(from: shown, notice: PickerNotice.refusal(reply), &state)
            return
        }
        guard !shown.waitsForFollow else {
            try Self.waitError(reply)
            return
        }

        switch reply.code {
        case .noSuchWindow:
            try await waitForNewWindow(after: shown, &state)
        case .permissionMissing:
            try await backToPicker(from: shown, notice: PickerNotice.refusal(reply), &state)
        case .internal:
            try await pickAfterFailure(shown, notice: PickerNotice.refusal(reply), &state)
        case .viewOnly:
            try await sayInTitle(reply.message, &state)
        default:
            throw .failed(.server(reply))
        }
    }

    /// Acts on the app's refusal `reply` of a list request while a window
    /// is shown: the hint's, the follow's, or the picker's from before
    /// Enter. Before the window's first frame only the picker's can be out
    /// (`tickAsk(_:)`), and it is dropped. After it, a missing
    /// permission means setup at the Mac isn't finished: the window leaves
    /// the pane and the picker opens with the app's message; Esc there
    /// closes the pane (quits in the last). While the session waits for
    /// the app's new window, the list was the wait's, and no other answer
    /// will find the window: the
    /// picker opens with the closed notice (`pickAfterClose(_:_:)`). Any
    /// other refusal leaves the window for the picker with the app's
    /// message, as the window's own `.internal` does, and Esc goes back to
    /// the window.
    func listRefused(_ reply: ErrorReply, _ state: inout ShowState) async throws(ShowEnd) {
        guard let shown = state.shown, shown.lastFrame != nil else {
            return
        }

        let notice = PickerNotice.refusal(reply)
        guard reply.code != .permissionMissing else {
            try await backToPicker(from: shown, notice: notice, &state)
            return
        }
        guard !shown.waitsForFollow else {
            try await pickAfterClose(shown, &state)
            return
        }

        try await pickAfterFailure(shown, notice: notice, &state)
    }

    // Takes `shown`, which the app failed, off the pane and opens the
    // picker with `notice`; Esc there goes back to the window.
    private func pickAfterFailure(
        _ shown: ShownWindow, notice: PickerNotice, _ state: inout ShowState
    ) async throws(ShowEnd) {
        try await leaveWindow(shown, &state)
        try await openPicker(notice: notice, returnTo: shown.window, &state)
    }

    // Takes `shown`, which the app won't show, off the pane and opens the
    // picker with `notice`; Esc there closes the pane (quits in the
    // last).
    private func backToPicker(
        from shown: ShownWindow, notice: PickerNotice, _ state: inout ShowState
    ) async throws(ShowEnd) {
        try await leaveWindow(shown, &state)
        try await openPicker(notice: notice, returnTo: nil, &state)
    }

    // Takes `shown` off the pane: asks the app to stop sharing it, unless
    // another pane has its frames (`hideWindow(_:_:)`), forgets it so the
    // cleanup doesn't hide it again, keeps none of its frames
    // from then on, a late one included, while other panes' windows keep
    // theirs (`admitFrames(_:plus:)`, once it is forgotten), and deletes
    // the pane's images (`clearPaneImages(_:)`). A question another pane
    // asked about it goes (`dropStaleQuestions(_:)`). `hide` gets no
    // answer, so it can't be taken for a request's. After an error the
    // app has usually stopped sharing already, and the hide then does
    // nothing.
    private func leaveWindow(_ shown: ShownWindow, _ state: inout ShowState)
        async throws(ShowEnd)
    {
        await hideWindow(shown.window.window.id, &state)
        state.shown = nil
        await admitFrames(state)
        try await clearPaneImages(&state)
        try await dropStaleQuestions(&state)
    }
}
