import Foundation
import SashwireCore

// Switching what the pane shows, the picker or a window, in place, and
// the new-window hint while a window is shown.
//
//     picker --Enter, Esc back, or a launch's first window--> showWindow
//         no room -> the picker stays: the window list's notice, or the
//                    launch list's failure, which ends its start
//         room -> window: title row, show (held while a launch waits),
//                 the hint's ticker in place of the picker's
//     window --prefix w--> leave: hide, frames off --> picker, Esc back
//     window from the picker, before its first frame --Esc--> leave -->
//         picker, Esc quits
//     window, after its first frame --tick, no list request out-->
//         ask for the list
//     window --the app's reply--> answers the oldest request waiting; a
//         list reply answering a list request counts the app's new
//         windows, and the title row is drawn again when the count changed;
//         while the session waits for the app's new window, it looks for
//         one there instead (ShowFlow+Follow)
//     window --the app's error, after the first frame, a list request
//         the oldest waiting--> by its code:
//             permissionMissing -> answers it; picker, the message, Esc
//                 quits: setup at the Mac isn't finished, waiting for
//                 the app's new window or not
//             internal -> answers it; picker, the message, Esc back;
//                 while waiting for the app's new window, picker,
//                 "<title> closed" (ShowFlow+Follow)
//             any other -> the window's (below); the list waits
//     window --any other error--> answers the oldest request waiting;
//         with none waiting, the window's:
//         before its first frame: from the picker -> picker, the message
//                                 from sashwire show -> the run ends
//         after it: noSuchWindow -> wait for the app's new window, then
//                       show it, or the picker, "<title> closed"
//                       (ShowFlow+Follow)
//                   permissionMissing -> picker, the message, Esc quits
//                   internal -> picker, the message, Esc back
//                   anything else -> the run ends
//         while waiting for the app's new window: noSuchWindow,
//             permissionMissing, internal -> the closed window's, nothing;
//             anything else -> the run ends (ShowFlow+Follow)
//
// Every open of the picker is the window list's entry: draw, ask for the
// list, start the ticker.
extension ShowFlow {
    /// Shows `window` in the pane in place of the picker; `origin` says
    /// where it came from. With no usable pane (`ShowState.paneSize`
    /// nil) the picker stays, with `WindowPicker.tooSmall` in its header:
    /// the launch list's start, whose app's window it was, ends with it.
    ///
    /// Otherwise the launch list goes, the inbox keeps only the window's
    /// frames, the pane is cleared under its title row (once the help
    /// closes, when a launch's answer comes under it), and the app is
    /// asked to share it at the pane's size through `send(_:_:)`, so
    /// nothing waits for the app. While a launch waits, the `show` is held
    /// until the launch's answer, and the window just waits longer for its
    /// first frame. Picker requests already sent keep waiting: the app
    /// answers them before it reads `show`, and `handleWindowMessage(_:_:)`
    /// takes those answers off. Input to the window waits for its first
    /// frame, as at the start of `sashwire show`. The picker's ticker
    /// gives way to the hint's, every `ShownWindow.hintInterval`; the
    /// hint's count starts at 0. A window followed to after the shown one
    /// closed has `followNotice` (`WindowFollow`) as its title row from
    /// the start, until the notice ends.
    func showWindow(
        _ window: ResolvedWindow, origin: ShowOrigin, followNotice: String? = nil,
        _ state: inout ShowState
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

        state.launcher = nil
        await state.inbox.showFrames(of: [windowID])
        let forwarder = InputForwarder(windowID: windowID, keyboard: state.modes.keyboard)
        var shown = ShownWindow(window: window, origin: origin, forwarder: forwarder, pane: pane)
        shown.follow = followNotice.map { .followed(notice: $0, ticks: 0) }
        if !state.helpOpen {
            let canvas = state.canvas(in: state.terminal)
            try await write(canvas.clear + shown.titleRow(on: canvas))
        }
        await send(.show(pane), &state)
        state.shown = shown
        startTicker(every: ShownWindow.hintInterval, &state)
    }

    /// Opens the window picker in the pane, with `notice` in its header
    /// until the next key (a setup notice also ends at the next list
    /// answer, `WindowPicker.notice`), and Esc going back to `returnTo`,
    /// or quitting when it is nil. The picker keeps what it listed, its
    /// filter and its selection; it is drawn, asks for the list and starts
    /// its ticker.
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
    /// picker with `WindowPicker.closedNotice(_:)`; Esc there quits.
    func pickAfterClose(_ closed: ShownWindow, _ state: inout ShowState) async throws(ShowEnd) {
        let notice = WindowPicker.closedNotice(closed.window.title)
        try await backToPicker(from: closed, notice: notice, &state)
    }

    /// Shows `window`, the app's new window, in place of `closed`, which
    /// closed: `closed` leaves the pane, and `window` is shown as Enter in
    /// the picker shows one, the follow notice its title row. With no room
    /// for it the picker opens with `WindowPicker.tooSmall`; Esc there
    /// quits.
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
    /// picker: hides it and opens the picker, where Esc quits, as no window
    /// was ever on screen to go back to.
    func cancelShow(_ shown: ShownWindow, _ state: inout ShowState) async throws(ShowEnd) {
        try await leaveWindow(shown, &state)
        try await openPicker(notice: nil, returnTo: nil, &state)
    }

    /// Acts on `message` from the app while a window is shown. The
    /// session reads neither the ids replies carry nor an error's key; the
    /// app answers requests in order, so a reply answers the oldest request
    /// still waiting: one the picker sent before the window was shown, or
    /// the hint's or the follow's list request. A list reply answering a
    /// list request counts the shown app's new windows for the hint, or,
    /// while the session waits for the app's new window, looks for it
    /// there (`followNewWindow(in:_:)`); any other reply is
    /// dropped, a launch's answer after Esc among them. What a launch's
    /// answer releases is sent all the same (`takeAnswer(_:)`). Other
    /// messages change nothing.
    ///
    /// An error can't be matched by order alone: the app sends a share's
    /// end and input refusals apart from its answers, so one can come
    /// while the hint's list request waits. So after the window's first
    /// frame, while the oldest request waiting is a list request, an error
    /// is classed by its code, as the app refuses a list only with
    /// `.permissionMissing` or `.internal`:
    ///
    ///     .permissionMissing -> answers the list request: setup at the
    ///                           Mac isn't finished, true in either
    ///                           reading. The window leaves the pane and
    ///                           the picker opens with its message; Esc
    ///                           there quits
    ///     .internal -> answers the list request, and is taken as the
    ///                  window's too (`handleServerError(_:_:)`): the
    ///                  picker opens with its message, and Esc goes back
    ///                  to the window
    ///     any other (.noSuchWindow, .notAllowed, …) -> the window's
    ///                  (`handleServerError(_:_:)`); the list waits
    ///
    /// While the session waits for the app's new window, the list request
    /// is the wait's, and either code answers it and ends the wait.
    /// `.internal` opens the picker with the closed notice
    /// (`pickAfterClose(_:_:)`); `.permissionMissing` opens it with its
    /// message, as above, since finishing setup is what the person can
    /// act on.
    ///
    /// An `.internal` that was the list's refusal and left it waiting
    /// would hold the picker's refresh and the hint for good, as no answer
    /// would come; one that was the window's only leaves the list's real
    /// reply to come unmatched, and the picker lists that like any other.
    ///
    /// Otherwise an error answers the oldest request waiting and is
    /// dropped, and with none waiting it is the window's. Before the first
    /// frame no hint request is out (`handleTick(_:_:)`): only picker
    /// requests sent before the `show` can wait, and the app answers those
    /// before it reads it.
    func handleWindowMessage(_ message: Message, _ state: inout ShowState)
        async throws(ShowEnd)
    {
        switch message {
        case .listReply(_, let apps):
            guard await takeAnswer(&state) == .list else {
                return
            }

            if state.shown?.waitsForFollow == true {
                try await followNewWindow(in: apps, &state)
            } else {
                try await countNewWindows(in: apps, &state)
            }
        case .appsReply, .launchReply:
            _ = await takeAnswer(&state)
        case .error(let reply):
            try await windowError(reply, &state)
        default:
            return
        }
    }

    /// Acts on the app's error reply `reply` while the terminal is probed
    /// or a window is shown. While none is shown, it ends the run with the
    /// app's message.
    ///
    /// Before the shown window's first frame the app refused to show it
    /// (answers to earlier picker requests were taken off already):
    /// one chosen in the picker goes back to the picker with the app's
    /// message in its header; one `sashwire show` started with ends the
    /// run, as no picker was up. After it, `.noSuchWindow` means the window
    /// closed: the session waits for the app's new window
    /// (`waitForNewWindow(after:_:)`), and while it waits, an error that
    /// answered no list request goes to `waitError(_:)`. A missing
    /// permission means setup at the Mac isn't finished, as when a
    /// permission was turned off during the show and the app refused its
    /// input: the window leaves the pane and the picker opens with the
    /// app's message, and Esc there quits, as no window can be shown
    /// until setup is done. `.internal` is the app failing, as when
    /// the window moved to another display or capture stopped: the picker
    /// opens with its message, and Esc goes back to the window, whatever
    /// opened it. Anything else ends the run.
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
            try await leaveWindow(shown, &state)
            let notice = PickerNotice.refusal(reply)
            try await openPicker(notice: notice, returnTo: shown.window, &state)
        default:
            throw .failed(.server(reply))
        }
    }

    // Acts on the app's error `reply` while a window is shown, as
    // `handleWindowMessage(_:_:)` says.
    private func windowError(_ reply: ErrorReply, _ state: inout ShowState)
        async throws(ShowEnd)
    {
        guard let shown = state.shown, shown.lastFrame != nil, state.requests.oldest == .list
        else {
            guard await takeAnswer(&state) == nil else {
                return
            }

            try await handleServerError(reply, &state)
            return
        }

        // The codes a list is refused with answer it; any other leaves it
        // waiting. While the session waits for the app's new window, the
        // list was the wait's: none will find the window, so a failure
        // opens the picker with the closed notice. Setup unfinished is
        // the window's in either case: the picker opens with its message.
        switch reply.code {
        case .permissionMissing:
            _ = await takeAnswer(&state)
            try await backToPicker(from: shown, notice: PickerNotice.refusal(reply), &state)
        case .internal:
            _ = await takeAnswer(&state)
            if shown.waitsForFollow {
                try await pickAfterClose(shown, &state)
            } else {
                try await handleServerError(reply, &state)
            }
        default:
            try await handleServerError(reply, &state)
        }
    }

    // Counts the shown app's windows in `apps`, the app's list, beyond
    // those it had when the show started: by its pid, none once it is
    // gone. When the count changed the title row is drawn again; while
    // the help covers the pane, once it closes.
    private func countNewWindows(in apps: [AppEntry], _ state: inout ShowState)
        async throws(ShowEnd)
    {
        guard var shown = state.shown else {
            return
        }

        let windows = apps.first { $0.pid == shown.window.app.pid }?.windows.count ?? 0
        let extra = max(0, windows - shown.startWindows)
        guard extra != shown.extraWindows else {
            return
        }

        shown.extraWindows = extra
        state.shown = shown
        guard !state.helpOpen else {
            return
        }

        try await write(shown.titleRow(on: state.canvas(in: state.terminal)))
    }

    // Takes `shown`, which the app won't show, off the pane and opens the
    // picker with `notice`; Esc there quits.
    private func backToPicker(
        from shown: ShownWindow, notice: PickerNotice, _ state: inout ShowState
    ) async throws(ShowEnd) {
        try await leaveWindow(shown, &state)
        try await openPicker(notice: notice, returnTo: nil, &state)
    }

    // Takes `shown` off the pane: asks the app to stop sharing it, keeps
    // none of its frames from then on, a late one included, forgets it so
    // the cleanup doesn't hide it again, and deletes its images as the
    // pane clears them (`ShowPane.clearing(on:)`). `hide` gets no answer,
    // so it can't be taken for a request's; while a launch waits it is
    // held, behind the window's held `show`. After an error the app has
    // usually stopped sharing already, and the hide then does nothing.
    private func leaveWindow(_ shown: ShownWindow, _ state: inout ShowState)
        async throws(ShowEnd)
    {
        await send(.hide(windowID: shown.window.window.id), &state)
        await state.inbox.showFrames(of: [])
        let clearing = state.focusedPane.clearing(on: state.canvas(in: state.terminal))
        state.shown = nil
        try await write(clearing.command)
    }
}
