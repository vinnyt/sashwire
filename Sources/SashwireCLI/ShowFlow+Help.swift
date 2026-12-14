import SashwireCore

// The key help over every pane, whatever each shows: a picker or a
// window. It is read in the pane it opened from, the focused one.
//
//     prefix ? --> open: with any pane showing a window, every image
//         deleted; the help drawn
//     while open, each input:
//         Ctrl-C where it leaves the pane without the help --> close the
//             help, then the pane; in the last pane, quit
//             (the picker, a window before its first frame, the wait for
//             the app's new window)
//         a key going down, a modifier alone aside --> close: every pane
//             drawn again (`redrawPanes(_:)`); the key goes nowhere
//         Ctrl-], the prefix --> close, and the prefix is armed: Ctrl-] w,
//             q or ? after the help does what the help says
//         a key's or a button's release, focus lost --> the shown
//             window's forwarder, so what it sent down goes up
//         anything else --> dropped
//
// Underneath, the panes go on: frames, the app's answers and a window
// closing change what they show, and none of it is drawn until the help
// closes. A resize draws the help again.
extension ShowFlow {
    // What an input does while the help is open.
    private enum HelpInput {
        case leave
        case close
        case closeArming
        case release
        case dropped
    }

    /// Opens the help over every pane. When any pane shows a window,
    /// every image is deleted first, so no pane has tiles on screen or a
    /// frame to draw changes over until it is drawn again.
    func openHelp(_ state: inout ShowState) async throws(ShowEnd) {
        state.helpOpen = true
        if Self.showsWindow(state) {
            Self.forgetImages(&state)
            try await write(FrameDrawing.deleteImages)
        }
        try await drawHelp(state)
    }

    // Whether any pane shows a window, one before its first frame or
    // waiting for the app's new one included.
    private static func showsWindow(_ state: ShowState) -> Bool {
        state.panes.ids.contains { state.panes.pane($0)?.shown != nil }
    }

    // Every pane forgets its images, all deleted: its tiles on screen
    // (`ShowPane.placedTiles`) and the frame it drew. It ends acting on
    // the pane it started on.
    private static func forgetImages(_ state: inout ShowState) {
        let acting = state.panes.current.id
        for id in state.panes.ids where state.panes.act(on: id) {
            state.shown?.sent = nil
            state.panes.current.placedTiles = 0
        }
        _ = state.panes.act(on: acting)
    }

    /// Draws the help over the whole terminal, at the size `state` last
    /// measured, listing the pane keys when the run has splits.
    func drawHelp(_ state: ShowState) async throws(ShowEnd) {
        let size = state.terminal
        try await write(
            HelpText.screen(columns: size.columns, rows: size.rows, splits: state.splits))
    }

    /// Reads `inputs` while the help is open, as the diagram above says,
    /// and returns those after the key that closed it, for what the pane
    /// shows; none while it stays open. When that key is the prefix it is
    /// returned too, first: what reads it next, the picker's keys or the
    /// window's forwarder, arms on it and sends nothing.
    ///
    /// Ctrl-C leaves the pane where it would without the help: in the
    /// picker, over a window chosen there before its first frame, and
    /// while the session waits for the app's new window. The help closes
    /// first, then the pane (`closePane(_:)`), which in the last pane
    /// throws `.quit`; the inputs after it are returned, for the pane
    /// focused then. Elsewhere it is a key like any other. A Kitty-mode
    /// tap a stall left behind is no key (`KittyTaps`).
    func readHelp(_ inputs: [TerminalInput], _ state: inout ShowState)
        async throws(ShowEnd) -> [TerminalInput]
    {
        for (index, input) in inputs.enumerated() {
            let action = Self.helpInput(input, state)
            switch action {
            case .leave:
                // The help first: closing the pane draws every pane left,
                // which is done with the help closed (`redrawPanes(_:)`).
                state.helpOpen = false
                try await closePane(&state)
                return Array(inputs.dropFirst(index + 1))
            case .close, .closeArming:
                state.helpOpen = false
                try await redrawPanes(&state)
                // The prefix goes on to what reads next, to arm it there.
                let next = action == .closeArming ? index : index + 1
                return Array(inputs.dropFirst(next))
            case .release where state.shown != nil:
                // A release makes no forward action but ups.
                _ = try await forward([input], &state)
            case .release, .dropped:
                continue
            }
        }
        return []
    }

    // What `input` does while the help is open over what `state` shows.
    private static func helpInput(_ input: TerminalInput, _ state: ShowState) -> HelpInput {
        if isInterrupt(input) {
            return interruptQuits(state) ? .leave : .close
        }

        switch input {
        case .key(let press):
            return keyInput(press, keyboard: state.modes.keyboard)
        case .mouse(let report):
            guard case .release = report.action else {
                return .dropped
            }

            return .release
        case .focus(.lost):
            // The forwarder lets go of every key and button it holds.
            return .release
        case .focus(.gained), .paste, .graphicsReply, .deviceAttributes, .statusReport,
            .cellSize, .keyboardFlags, .modeReport:
            return .dropped
        }
    }

    // What `press` does while the help is open, read in `keyboard`'s
    // protocol: a Kitty-mode tap a stall left behind is no key.
    private static func keyInput(_ press: KeyPress, keyboard: KeyboardProtocol) -> HelpInput {
        guard let press = KittyTaps.admitted(press, keyboard: keyboard) else {
            return .dropped
        }

        if press.action == .release {
            return .release
        }
        if case .modifier = press.key {
            return .dropped
        }
        return armsPrefix(press, keyboard: keyboard) ? .closeArming : .close
    }

    // Whether `press` is the prefix: it arms a prefix that isn't armed,
    // as the help leaves the pane's prefix.
    private static func armsPrefix(_ press: KeyPress, keyboard: KeyboardProtocol) -> Bool {
        var prefix = PrefixKeys(keyboard: keyboard)
        _ = prefix.decide(press)
        return prefix.isArmed
    }

    // Whether Ctrl-C leaves the pane where the help is, as 1.1's quits:
    // in the picker, over a window chosen there before its first frame,
    // and while the session waits for the app's new window
    // (`forward(_:_:)`).
    private static func interruptQuits(_ state: ShowState) -> Bool {
        guard let shown = state.shown else {
            return true
        }

        return (shown.origin == .picker && shown.lastFrame == nil) || shown.waitsForFollow
    }
}
