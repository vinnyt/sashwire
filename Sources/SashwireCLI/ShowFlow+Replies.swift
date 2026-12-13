import SashwireCore

// The app's replies and errors, whatever the pane shows. A reply answers
// the request whose id it carries; an error, the request or the window
// its key names:
//
//     listReply(id)   --answers a list request-->   shown, waiting for
//                     the app's new window: look for it (ShowFlow+Follow);
//                     shown: count the app's new windows for the hint;
//                     picker: list the windows
//     appsReply(id)   --answers an apps request-->  the launch list's apps
//     launchReply(id) --answers a launch-->         its first window
//                                                   (ShowFlow+Launch)
//     error(.request(id)) --refuses a list request--> shown: listRefused
//                     (ShowFlow+Switch); picker: the refusal in the rows
//                     --refuses an apps request or a launch-->
//                     launchRefused (ShowFlow+Launch)
//     error(.window(w)), w shown by a pane --> that pane, focused or not:
//                     handleServerError (ShowFlow+Switch)
//     error with neither id --> the run ends with its message
//
// A reply that answers a request of another kind takes it off all the
// same; one whose id names no waiting request, or an error about a
// window no pane shows, changes nothing: its pane moved on meanwhile.
extension ShowFlow {
    /// Acts on `message` from the app, as the table above says. A reply
    /// takes off the request its id names (`PickerRequests.answered(_:)`);
    /// it is then acted on when that request asked for what it brings, and
    /// dropped otherwise.
    /// After the handshake every error the app sends names a request or a
    /// window, so one with neither, from a broken app, ends the run: it is
    /// never taken as a window's. Other messages change nothing.
    func handleServerMessage(_ message: Message, _ state: inout ShowState)
        async throws(ShowEnd)
    {
        switch message {
        case .listReply(let id, let apps):
            guard state.requests.answered(id) == .list else {
                return
            }

            try await windowsListed(apps, &state)
        case .appsReply(let id, let apps):
            guard state.requests.answered(id) == .apps else {
                return
            }

            try await appsListed(apps, &state)
        case .launchReply(let id, let app):
            guard case .launch(let target)? = state.requests.answered(id) else {
                return
            }

            try await launched(app, for: target, &state)
        case .error(let reply):
            try await routeError(reply, &state)
        default:
            return
        }
    }

    // Acts on the app's error `reply` by its key: a refused request that
    // waits goes to what asked for it; an error about a window, to
    // `handleServerError(_:_:)` acting on the pane that shows it
    // (`PaneSet.showing(_:)`), even one that waits for the app's new
    // window since it closed. An unkeyed error ends the run.
    private func routeError(_ reply: ErrorReply, _ state: inout ShowState)
        async throws(ShowEnd)
    {
        switch reply.key {
        case .request(let id)?:
            guard let kind = state.requests.answered(id) else {
                return
            }

            try await requestRefused(reply, answering: kind, &state)
        case .window(let windowID)?:
            guard let id = state.panes.showing(windowID), state.panes.act(on: id) else {
                return
            }

            try await handleServerError(reply, &state)
        case nil:
            throw .failed(.server(reply))
        }
    }

    // Acts on the app's refusal `reply` of a request of `kind`, taken off
    // already. A list refused while a window is shown is the window's to
    // act on (`listRefused(_:_:)`); in the picker the refusal replaces the
    // window rows, drawn unless the launch list is up. The launch list's
    // requests go to `launchRefused(_:answering:_:)`.
    private func requestRefused(
        _ reply: ErrorReply, answering kind: PickerRequests.Kind, _ state: inout ShowState
    ) async throws(ShowEnd) {
        guard kind == .list else {
            try await launchRefused(reply, answering: kind, &state)
            return
        }
        guard state.shown == nil else {
            try await listRefused(reply, &state)
            return
        }

        state.picker.refused(reply.message)
        try await drawWindowList(&state)
    }

    // Acts on `apps`, the app's list, answering a list request. While the
    // session waits for the app's new window, it looks for it there
    // (`followNewWindow(in:_:)`); while a window is shown otherwise, it
    // counts the shown app's new windows for the hint. In the picker it is
    // listed, and drawn unless the launch list is up.
    private func windowsListed(_ apps: [AppEntry], _ state: inout ShowState)
        async throws(ShowEnd)
    {
        guard let shown = state.shown else {
            state.picker.listed(apps)
            try await drawWindowList(&state)
            return
        }
        guard !shown.waitsForFollow else {
            try await followNewWindow(in: apps, &state)
            return
        }

        try await countNewWindows(in: apps, &state)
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

    // Draws the window list's page, unless the launch list is up in its
    // place: that list's page shows the apps.
    private func drawWindowList(_ state: inout ShowState) async throws(ShowEnd) {
        guard state.launcher == nil else {
            return
        }

        try await drawPicker(&state)
    }
}
