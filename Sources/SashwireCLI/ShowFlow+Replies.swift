import SashwireCore

// The app's replies and errors, whatever the panes show. A reply answers
// the request whose id it carries; an error, the request or the window
// its key names. Each request was sent for a pane (`PickerRequests`):
//
//     listReply(id)   --answers a list request-->   every pane, in the
//                     layout's order: shown, waiting for the app's new
//                     window: look for it (ShowFlow+Follow); shown: count
//                     the app's new windows no other pane shows, for the
//                     hint; picker: list the windows
//     appsReply(id)   --answers an apps request-->  every launch list not
//                     starting an app: its apps
//     launchReply(id) --answers a launch-->         its pane: its first
//                                                   window (ShowFlow+Launch)
//     error(.request(id)) --refuses a list request--> its pane only:
//                     shown: listRefused (ShowFlow+Switch); picker: the
//                     refusal in the rows
//                     --refuses an apps request--> every launch list
//                     still without its apps: launchRefused
//                     (ShowFlow+Launch)
//                     --refuses a launch--> its pane: launchRefused
//     error(.window(w)), w shown by a pane --> that pane, focused or not:
//                     handleServerError (ShowFlow+Switch)
//     error with neither id --> the run ends with its message
//
// A reply that answers a request of another kind takes it off all the
// same; one whose id names no waiting request, or whose pane has closed,
// or an error about a window no pane shows, changes nothing: its pane
// moved on meanwhile. A refused list changes only the pane it was for,
// focused or not; every other pane is untouched (owner question 3).
extension ShowFlow {
    /// Acts on `message` from the app, as the table above says. A reply
    /// takes off the request its id names (`PickerRequests.answer(_:)`);
    /// it is then acted on, in the panes it is for, when that request
    /// asked for what it brings, and dropped otherwise.
    /// After the handshake every error the app sends names a request or a
    /// window, so one with neither, from a broken app, ends the run: it is
    /// never taken as a window's. Other messages change nothing.
    func handleServerMessage(_ message: Message, _ state: inout ShowState)
        async throws(ShowEnd)
    {
        switch message {
        case .listReply(let id, let apps):
            guard state.requests.answer(id)?.kind == .list else {
                return
            }

            try await listedInEveryPane(apps, &state)
        case .appsReply(let id, let apps):
            guard state.requests.answer(id)?.kind == .apps else {
                return
            }

            try await listedInLaunchLists(apps, &state)
        case .launchReply(let id, let app):
            guard let answer = state.requests.answer(id), case .launch(let target) = answer.kind,
                state.panes.act(on: answer.pane)
            else {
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
            guard let answer = state.requests.answer(id) else {
                return
            }

            try await requestRefused(reply, answering: answer, &state)
        case .window(let windowID)?:
            guard let id = state.panes.showing(windowID), state.panes.act(on: id) else {
                return
            }

            try await handleServerError(reply, &state)
        case nil:
            throw .failed(.server(reply))
        }
    }

    // Acts on the app's refusal `reply` of the request `answer` names,
    // taken off already. An apps request's refusal goes to every launch
    // list still without its apps (`unlisted(_:)`, then
    // `launchRefused(_:answering:_:)`); one that has them keeps them. A
    // launch's or a list request's goes to the pane that sent it, if that
    // pane is still there, and to no other: a launch's to its launch
    // list; a list refused while the pane shows a window is the window's
    // to act on (`listRefused(_:_:)`); in the pane's picker the refusal
    // replaces the window rows, drawn unless the launch list is up.
    private func requestRefused(
        _ reply: ErrorReply, answering answer: PickerRequests.Answer, _ state: inout ShowState
    ) async throws(ShowEnd) {
        guard answer.kind != .apps else {
            for pane in Self.unlisted(state) where state.panes.act(on: pane) {
                try await launchRefused(reply, answering: .apps, &state)
            }
            return
        }
        guard state.panes.act(on: answer.pane) else {
            return
        }
        guard answer.kind == .list else {
            try await launchRefused(reply, answering: answer.kind, &state)
            return
        }
        guard state.shown == nil else {
            try await listRefused(reply, &state)
            return
        }

        state.picker.refused(reply.message)
        try await drawWindowList(&state)
    }

    // Acts on `apps`, the app's list answering a list request, in every
    // pane, in the layout's order (`windowsListed(_:_:)`), and keeps it as
    // the latest list.
    private func listedInEveryPane(_ apps: [AppEntry], _ state: inout ShowState)
        async throws(ShowEnd)
    {
        state.latestList = apps
        for pane in state.layout.panes where state.panes.act(on: pane) {
            try await windowsListed(apps, &state)
        }
    }

    // Lists `apps`, the installed apps answering an apps request, in every
    // launch list not starting an app (`appsListed(_:_:)`).
    private func listedInLaunchLists(_ apps: [InstalledApp], _ state: inout ShowState)
        async throws(ShowEnd)
    {
        for pane in Self.launchLists(state) where state.panes.act(on: pane) {
            try await appsListed(apps, &state)
        }
    }

    // The panes, in the layout's order, whose launch list is up and isn't
    // starting an app: those an apps request's answer is for, whichever
    // asked.
    private static func launchLists(_ state: ShowState) -> [PaneID] {
        state.layout.panes.filter { id in
            guard let launcher = state.panes.pane(id)?.launcher else {
                return false
            }

            return launcher.startingTarget == nil
        }
    }

    // The panes, in the layout's order, whose launch list is up without
    // its apps: still reading, or refused them. An apps request's refusal
    // is for those only: a list that has its apps, filtered or not, or is
    // starting one, keeps its rows and its pace.
    private static func unlisted(_ state: ShowState) -> [PaneID] {
        state.layout.panes.filter { id in
            switch state.panes.pane(id)?.launcher?.status {
            case .reading?, .refused?:
                true
            case .listed?, .starting?, nil:
                false
            }
        }
    }

    // Acts on `apps`, the app's list, answering a list request, in the
    // current pane. While it waits for the app's new window, it looks for
    // it there (`followNewWindow(in:_:)`); while a window is shown
    // otherwise, it counts the shown app's new windows for the hint. In
    // the picker it is listed, and drawn unless the launch list is up.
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
    // those it had when the show started, passing over new ones other
    // panes show (`ShownWindow.newWindows(in:skipping:)`). Notes whether
    // Sashwire may control the app, too. When either changed the title row
    // is drawn again; while the help covers the pane, once it closes.
    private func countNewWindows(in apps: [AppEntry], _ state: inout ShowState)
        async throws(ShowEnd)
    {
        guard var shown = state.shown else {
            return
        }

        let elsewhere = state.panes.windows(besides: state.panes.current.id)
        let extra = shown.newWindows(in: apps, skipping: elsewhere)
        let known = shown.listedControl ?? shown.window.app.control
        let control = apps.first { $0.pid == shown.window.app.pid }?.control ?? known
        guard extra != shown.extraWindows || control != known else {
            return
        }

        shown.extraWindows = extra
        shown.listedControl = control
        state.shown = shown
        guard !state.helpOpen else {
            return
        }

        try await write(shown.titleRow(on: state.canvas(in: state.terminal), mark: state.titleMark))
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
