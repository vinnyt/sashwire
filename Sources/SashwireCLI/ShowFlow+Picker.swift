import Foundation
import SashwireCore

// The window picker in the pane: its page, its keys, the list it asks the
// app for, and the ticker that asks again.
//
//     enter: draw the page -> ask for the list -> start the ticker
//     tick (no request waiting) -> ask for the list; in the launch list
//         refused for setup, for the apps (ShowFlow+Launch)
//         (while a window is shown, the hint's ticker asks once its first
//         frame came and no list request is out: ShowFlow+Switch)
//     listReply -> list the windows, draw      error -> refusal, draw
//     input --PickerKeys--> commands --WindowPicker--> redraw | quit
//         | show: the window in the pane (ShowFlow+Switch)
//         | Launch…: the launch list in its place (ShowFlow+Launch)
//         | help: the help covers the page (ShowFlow+Help)
//
// Nothing here waits for the app: requests go through the sender, so Esc
// and Ctrl-C quit whatever waits.

/// What carrying out one picker command did to the pane.
enum PickStep: Equatable, Sendable {
    /// The page changed; it is drawn once the read's commands are done.
    case changed

    /// A page, or the help over it, was drawn already.
    case drawn

    /// A window took the pane: the read's later commands are dropped.
    case left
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
        await state.inbox.showFrames(of: [])
        try await write(TerminalControl.enterSession + TerminalControl.enableInput(state.modes))
        await send(.clientInfo(client), &state)
        try await enterWindowList(&state)
    }

    /// Puts the window list up: draws its page, asks the app for the list
    /// and starts the ticker, which asks again every
    /// `WindowPicker.refreshInterval` while the list is up. With a list
    /// request already out, none is sent: that one's answer lists here.
    func enterWindowList(_ state: inout ShowState) async throws(ShowEnd) {
        try await drawPicker(&state)
        await ask(.list, &state)
        startTicker(every: WindowPicker.refreshInterval, &state)
    }

    /// Draws the page of the list that is up, the launch list or the
    /// window list, on the pane's canvas (`ShowState.canvas(in:)`),
    /// scrolled to show the selection. `PickerText` fits every string it
    /// draws. While the help is open nothing is drawn: closing it draws
    /// the page.
    func drawPicker(_ state: inout ShowState) async throws(ShowEnd) {
        guard !state.helpOpen else {
            return
        }

        let canvas = state.canvas(in: state.terminal)
        let page: PickerPage
        if let launchPage = state.launcher?.page(terminalRows: canvas.rows) {
            page = launchPage
        } else {
            page = state.picker.page(terminalRows: canvas.rows)
        }
        try await write(PickerText.screen(page, on: canvas))
    }

    /// Carries out the picker commands `inputs` make, in order, each in the
    /// list up when it comes, then draws the page once if any changed it.
    /// Quitting throws `.quit` at once. Enter on a window, or Esc back to
    /// one, shows it in the pane (`showWindow(_:origin:_:)`), dropping the
    /// commands after it; when it has no room the picker stays, drawn
    /// with the notice. Launch… puts the launch list up
    /// (`openLaunchList(_:)`), where the commands after it go. Prefix `?`
    /// opens the help over either list (`openHelp(_:)`) and returns the
    /// inputs after it, for the help to read; otherwise none.
    func pick(_ inputs: [TerminalInput], _ state: inout ShowState)
        async throws(ShowEnd) -> [TerminalInput]
    {
        var changed = false
        for (index, input) in inputs.enumerated() {
            for command in state.keys.commands(for: input, cell: state.cell) {
                switch try await pickStep(command, &state) {
                case .changed:
                    changed = true
                case .drawn:
                    changed = false
                case .left:
                    return []
                }
            }
            if state.helpOpen {
                return Array(inputs.dropFirst(index + 1))
            }
        }

        if changed {
            try await drawPicker(&state)
        }
        return []
    }

    /// Acts on `message` from the app while the picker is up. Each reply
    /// or error answers the oldest request waiting, and a launch's answer
    /// sends what was held behind it (`takeAnswer(_:)`). The list is
    /// listed, and drawn while the window list is up and the help isn't
    /// (`drawPicker(_:)`). A list request's refusal replaces the window
    /// rows with the app's message; the launch list's answers go to
    /// `appsListed(_:_:)`, `launched(_:_:)` and
    /// `launchRefused(_:answering:_:)`; an error with none waiting is
    /// dropped. Other messages change nothing.
    func handlePickerMessage(_ message: Message, _ state: inout ShowState) async throws(ShowEnd) {
        switch message {
        case .listReply(_, let apps):
            _ = await takeAnswer(&state)
            state.picker.listed(apps)
        case .error(let reply):
            let kind = await takeAnswer(&state)
            guard kind == .list else {
                try await launchRefused(reply, answering: kind, &state)
                return
            }

            state.picker.refused(reply.message)
        case .appsReply(_, let apps):
            try await appsListed(apps, &state)
            return
        case .launchReply(_, let app):
            try await launched(app, &state)
            return
        default:
            return
        }
        guard state.launcher == nil else {
            return
        }

        try await drawPicker(&state)
    }

    /// Asks for the list again when `token` is the running ticker's: in
    /// the picker when no request waits; while a window is shown, for the
    /// new-window hint, once the window's first frame came and when no
    /// list request waits or is held (`PickerRequests.asksForList`). In
    /// the launch list it asks for the apps instead, while they are
    /// refused and no request waits.
    /// Either way one list request waits at a time however slow the app
    /// is. Before the first frame the app may still refuse the `show`,
    /// and that refusal mustn't find a list request waiting to answer. A
    /// tick of an earlier ticker is ignored.
    func handleTick(_ token: UInt64, _ state: inout ShowState) async {
        guard token == state.tickToken, Self.asksOnTick(state) else {
            return
        }

        await ask(state.launcher == nil ? .list : .apps, &state)
    }

    /// Starts a ticker in place of the one running: a task that posts
    /// `.tick` with its token every `interval` on the session's sleeper,
    /// until it is cancelled.
    func startTicker(every interval: Duration, _ state: inout ShowState) {
        stopTicker(&state)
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

    /// Stops the running ticker, if any. A tick it already posted is
    /// ignored: the token moves on.
    func stopTicker(_ state: inout ShowState) {
        state.ticker?.cancel()
        state.ticker = nil
        state.tickToken += 1
    }

    // Whether a tick asks for the list in `state`, as `handleTick(_:_:)`
    // says.
    private static func asksOnTick(_ state: ShowState) -> Bool {
        if let launcher = state.launcher {
            guard case .refused = launcher.status else {
                return false
            }

            return state.requests.isEmpty
        }
        guard let shown = state.shown else {
            return state.requests.isEmpty
        }

        return shown.lastFrame != nil && !state.requests.asksForList
    }

    // Carries out `command` in the list up when it comes: the launch list,
    // or the window list.
    private func pickStep(_ command: PickerCommand, _ state: inout ShowState)
        async throws(ShowEnd) -> PickStep
    {
        // Read first: `launcher` forwards to the focused pane, so changing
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
            return .changed
        case .quit:
            throw .quit
        case .show(let window):
            try await showWindow(window, origin: .picker, &state)
            // No room: the page was drawn with the notice.
            return state.shown == nil ? .drawn : .left
        case .help:
            try await openHelp(&state)
            return .drawn
        case .openLaunchList:
            try await openLaunchList(&state)
            return .drawn
        }
    }
}
