import SashwireCore

// The launch list in the pane, in place of the window list: the apps it
// asks for, the launch it sends and the app's answers.
//
//     Launch… -> drop the pane's ticks, a fresh list, draw, ask for the
//         apps
//     appsReply -> list the apps          error -> the refusal
//         refused for setup (permissionMissing) -> the ticker asks again
//         every WindowPicker.refreshInterval until the apps come
//     Enter -> launch; the banner and the row read Starting…, but no
//              launch while this pane's launch of that app waits: its
//              answer serves; another pane's doesn't hold it
//         launchReply -> the first window, shown (ShowFlow+Switch)
//         error -> the message in the header; the list stays
//     Esc -> the window list, even while an app starts: that launch's
//            answer is dropped when it comes, unless a fresh launch
//            list is starting the app again
//     Ctrl-C -> the pane closes, or in the last pane the run ends
//            (ShowFlow+Panes); a launch's answer then finds no pane
//
// Each answer names the request it answers by id (`PickerRequests`,
// ShowFlow+Replies), so nothing waits on a launch: while one starts, the
// session sends as at any other time, a launch of another app included.
extension ShowFlow {
    /// Launch…: drops the window list's need of ticks (`stopTicker(_:)`),
    /// puts a fresh launch list up, draws it and asks the app for the
    /// installed apps, while a launch waits too. With an apps request already out, none is sent: that
    /// one's answer lists the apps here.
    func openLaunchList(_ state: inout ShowState) async throws(ShowEnd) {
        stopTicker(&state)
        state.launcher = LaunchPicker()
        try await drawPicker(&state)
        await ask(.apps, &state)
    }

    /// Does what the launch list's `outcome` of a command says. Esc drops
    /// the list, even while an app starts, and enters the window list;
    /// Enter on an app sends its launch, while another app's waits too,
    /// or the same app's from another pane, but not while this pane's
    /// launch of it waits: that launch's answer shows its window
    /// (`ask(_:by:_:)`); prefix `?` opens the help over the list
    /// (`openHelp(_:)`); Ctrl-C closes the pane (`closePane(_:)`), which
    /// in the last pane throws `.quit`.
    func launchStep(_ outcome: LaunchOutcome, _ state: inout ShowState)
        async throws(ShowEnd) -> PickStep
    {
        switch outcome {
        case .redraw:
            return .changed
        case .quit:
            throw .quit
        case .leave:
            try await closePane(&state)
            return .closed
        case .help:
            try await openHelp(&state)
            return .drawn
        case .back:
            state.launcher = nil
            try await enterWindowList(&state)
            return .drawn
        case .start(let app):
            await ask(.launch(app.target), &state)
            return .changed
        }
    }

    /// Acts on the app's list of installed `apps`, answering an apps
    /// request. The apps fill the launch list, unless none is up or an app
    /// starts in it, which has its list already.
    func appsListed(_ apps: [InstalledApp], _ state: inout ShowState) async throws(ShowEnd) {
        guard state.launcher?.startingTarget == nil else {
            return
        }

        state.launcher?.listed(apps)
        try await drawLaunchList(&state)
    }

    /// Acts on the started `app`, answering the launch of `target`. Its
    /// first window is shown when the launch list is starting that bundle;
    /// otherwise, as after Esc, it is dropped.
    func launched(_ app: AppEntry, for target: LaunchTarget, _ state: inout ShowState)
        async throws(ShowEnd)
    {
        guard state.launcher?.startingTarget == target, let window = app.windows.first else {
            return
        }

        try await showWindow(ResolvedWindow(app: app, window: window), origin: .picker, &state)
    }

    /// Acts on the app's error `reply` refusing a request of `kind` that
    /// isn't a list request. A refused apps list replaces the launch
    /// list's rows with the app's message, unless none is up or an app
    /// starts in it. Refused for setup (`.permissionMissing`), the list
    /// asks again on the ticker, as the window list does, until the apps
    /// come (`tickAsk(_:)`). A failed launch, a setup refusal among
    /// them, shows the message in the header and the list stays, when the
    /// launch list is starting the bundle that launch named; otherwise it
    /// is dropped. A list request's refusal isn't this list's: nothing.
    func launchRefused(
        _ reply: ErrorReply, answering kind: PickerRequests.Kind, _ state: inout ShowState
    ) async throws(ShowEnd) {
        switch kind {
        case .apps:
            guard state.launcher?.startingTarget == nil else {
                return
            }

            state.launcher?.refused(reply.message)
            // Launch… dropped the window list's need of ticks: a need the
            // pane has is this list's, set by an earlier refusal. Other
            // panes' needs don't count.
            let pane = state.panes.current.id
            if reply.code == .permissionMissing, state.schedule.need(of: pane) == nil {
                startTicker(every: WindowPicker.refreshInterval, &state)
            }
        case .launch(let target):
            guard state.launcher?.startingTarget == target else {
                return
            }

            state.launcher?.failed(reply.message)
        case .list:
            return
        }
        try await drawLaunchList(&state)
    }

    /// Asks the app for what `kind` names, for pane `pane`, the current
    /// one when nil, through `send(_:_:)`; not at all while a request of
    /// its kind waits, whose answer serves, a launch of the same bundle
    /// from that pane included (`PickerRequests.admits(_:by:)`). Only a
    /// request that goes out takes the link's next id, so ids count those
    /// sent; it waits for its answer from then on, as `pane`'s.
    func ask(_ kind: PickerRequests.Kind, by pane: PaneID? = nil, _ state: inout ShowState)
        async
    {
        let asker = pane ?? state.panes.current.id
        guard state.requests.admits(kind, by: asker) else {
            return
        }

        let id = await link.nextRequestID()
        state.requests.sent(id, as: kind, by: asker)
        await send(kind.message(id), &state)
    }

    /// Sends `message` to the app. Every message the running session
    /// sends goes through here; requests come through `ask(_:by:_:)`.
    /// Queued, so a send stuck on an app that stopped reading never holds
    /// the session: Esc and Ctrl-C never wait on the link.
    func send(_ message: Message, _ state: inout ShowState) async {
        await state.sender.queue(message)
    }

    // Draws the launch list's page when it is up; with none up, nothing.
    private func drawLaunchList(_ state: inout ShowState) async throws(ShowEnd) {
        guard state.launcher != nil else {
            return
        }

        try await drawPicker(&state)
    }
}
