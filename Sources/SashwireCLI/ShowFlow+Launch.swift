import SashwireCore

// The launch list in the pane, in place of the window list: the apps it
// asks for, the launch it sends and the app's answers.
//
//     Launch… -> stop the ticker, a fresh list, draw, ask for the apps
//     appsReply -> list the apps          error -> the refusal
//         refused for setup (permissionMissing) -> a ticker asks again
//         every WindowPicker.refreshInterval until the apps come
//     Enter -> launch; the banner and the row read Starting…
//         launchReply -> the first window, shown (ShowFlow+Switch)
//         error -> the message in the header; the list stays
//     Esc -> the window list, even while an app starts: that launch's
//            answer is dropped when it comes
//
// The session reads neither the ids replies carry nor an error's key:
// each answers the oldest request waiting (`PickerRequests`). While a
// launch waits nothing else is sent: every message the session sends goes
// through `send(_:_:)`, which holds it until the launch's answer, then
// lets it go in the order it came.
extension ShowFlow {
    /// Launch…: stops the window list's ticker, puts a fresh launch list
    /// up, draws it and asks the app for the installed apps. While a
    /// launch waits the request is held, and the list reads until it goes
    /// out and is answered. With an apps request already out, none is
    /// sent: that one's answer lists the apps here.
    func openLaunchList(_ state: inout ShowState) async throws(ShowEnd) {
        stopTicker(&state)
        state.launcher = LaunchPicker()
        try await drawPicker(&state)
        await ask(.apps, &state)
    }

    /// Does what the launch list's `outcome` of a command says. Esc drops
    /// the list, even while an app starts, and enters the window list;
    /// Enter on an app sends its launch, held while another waits; prefix
    /// `?` opens the help over the list (`openHelp(_:)`).
    func launchStep(_ outcome: LaunchOutcome, _ state: inout ShowState)
        async throws(ShowEnd) -> PickStep
    {
        switch outcome {
        case .redraw:
            return .changed
        case .quit:
            throw .quit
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

    /// Acts on the app's list of installed `apps` while the picker is up;
    /// it answers the oldest request waiting. The apps fill the launch
    /// list, unless none is up or an app starts in it, which has its list
    /// already.
    func appsListed(_ apps: [InstalledApp], _ state: inout ShowState) async throws(ShowEnd) {
        _ = await takeAnswer(&state)
        guard state.launcher?.startingTarget == nil else {
            return
        }

        state.launcher?.listed(apps)
        try await drawLaunchList(&state)
    }

    /// Acts on the started `app` while the picker is up; it answers the
    /// oldest request waiting, a launch. Its first window is shown when
    /// the launch list is starting the bundle that launch named;
    /// otherwise, as after Esc, it is dropped.
    func launched(_ app: AppEntry, _ state: inout ShowState) async throws(ShowEnd) {
        guard case .launch(let target)? = await takeAnswer(&state),
            state.launcher?.startingTarget == target, let window = app.windows.first
        else {
            return
        }

        try await showWindow(ResolvedWindow(app: app, window: window), origin: .picker, &state)
    }

    /// Acts on the app's error `reply` answering a request of `kind` that
    /// isn't a list request, while the picker is up. A refused apps list
    /// replaces the launch list's rows with the app's message, unless an
    /// app starts in it. Refused for setup (`.permissionMissing`), the
    /// list asks again on a ticker, as the window list does, until the
    /// apps come (`handleTick(_:_:)`). A failed launch, a setup refusal
    /// among them, shows the message in the header and the list stays,
    /// when the launch list is starting the bundle that launch named;
    /// otherwise it is dropped, as with none waiting.
    func launchRefused(
        _ reply: ErrorReply, answering kind: PickerRequests.Kind?,
        _ state: inout ShowState
    ) async throws(ShowEnd) {
        switch kind {
        case .apps?:
            guard state.launcher?.startingTarget == nil else {
                return
            }

            state.launcher?.refused(reply.message)
            // Launch… stopped the window list's ticker: one running is
            // this list's, started by an earlier refusal.
            if reply.code == .permissionMissing, state.ticker == nil {
                startTicker(every: WindowPicker.refreshInterval, &state)
            }
        case .launch(let target)?:
            guard state.launcher?.startingTarget == target else {
                return
            }

            state.launcher?.failed(reply.message)
        case .list?, nil:
            return
        }
        try await drawLaunchList(&state)
    }

    /// Asks the app for what `kind` names, through `send(_:_:)`: held
    /// while a launch waits; a list or apps request not at all while one
    /// of its kind is out, whose answer serves. Only a request that is
    /// sent or held takes the link's next id, so ids count those sent.
    func ask(_ kind: PickerRequests.Kind, _ state: inout ShowState) async {
        guard state.requests.admits(kind) else {
            return
        }

        let id = await link.nextRequestID()
        await send(kind.message(id), &state)
    }

    /// Sends `message` to the app, unless a launch waits: it is then held
    /// until the launch's answer (`PickerRequests`). A list or apps
    /// request isn't sent while one of its kind is out. Every message the
    /// running session sends goes through here. Queued, so a send stuck on
    /// an app that stopped reading never holds the session: Esc and
    /// Ctrl-C never wait on the link.
    func send(_ message: Message, _ state: inout ShowState) async {
        guard state.requests.send(message) else {
            return
        }

        await state.sender.queue(message)
    }

    /// Takes the oldest waiting request off as answered by the app's
    /// latest reply or error, and returns its kind, nil when none waits.
    /// When it was a launch, what was held behind it goes out now, oldest
    /// first, whatever the pane shows: a message left held would never be
    /// sent, and a request left waiting would stop the window list's
    /// ticker.
    func takeAnswer(_ state: inout ShowState) async -> PickerRequests.Kind? {
        let answer = state.requests.answered()
        for message in answer.release {
            await state.sender.queue(message)
        }
        return answer.kind
    }

    // Draws the launch list's page when it is up; with none up, nothing.
    private func drawLaunchList(_ state: inout ShowState) async throws(ShowEnd) {
        guard state.launcher != nil else {
            return
        }

        try await drawPicker(&state)
    }
}
