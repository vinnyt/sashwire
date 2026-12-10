import SashwireCore

// The key help over the pane, whatever it shows: the picker or a window.
//
//     prefix ? --> open: a window's images deleted, the help drawn
//     while open, each input:
//         Ctrl-C where it quits without the help --> quit
//             (the picker, a window before its first frame, the wait for
//             the app's new window)
//         a key going down, a modifier alone aside --> close: what the
//             pane shows drawn again; the key goes nowhere
//         Ctrl-], the prefix --> close, and the prefix is armed: Ctrl-] w,
//             q or ? after the help does what the help says
//         a key's or a button's release, focus lost --> the shown
//             window's forwarder, so what it sent down goes up
//         anything else --> dropped
//
// Underneath, the pane goes on: frames, the app's answers and a window
// closing change what it shows, and none of it is drawn until the help
// closes. A resize draws the help again.
extension ShowFlow {
    // What an input does while the help is open.
    private enum HelpInput {
        case quit
        case close
        case closeArming
        case release
        case dropped
    }

    /// Opens the help over what the pane shows; over a window its images
    /// are deleted first.
    func openHelp(_ state: inout ShowState) async throws(ShowEnd) {
        state.helpOpen = true
        if state.shown != nil {
            state.shown?.sent = nil
            try await write(FrameDrawing.deleteImages)
        }
        try await drawHelp(state)
    }

    /// Draws the help over the whole terminal, at the size `state` last
    /// measured.
    func drawHelp(_ state: ShowState) async throws(ShowEnd) {
        let size = state.terminal
        try await write(HelpText.screen(columns: size.columns, rows: size.rows))
    }

    /// Reads `inputs` while the help is open, as the diagram above says,
    /// and returns those after the key that closed it, for what the pane
    /// shows; none while it stays open. When that key is the prefix it is
    /// returned too, first: what reads it next, the picker's keys or the
    /// window's forwarder, arms on it and sends nothing.
    ///
    /// Ctrl-C quits where it would without the help: in the picker, over a
    /// window chosen there before its first frame, and while the session
    /// waits for the app's new window. Elsewhere it is a key like any
    /// other. A Kitty-mode tap a stall left behind is no key
    /// (`KittyTaps`).
    func readHelp(_ inputs: [TerminalInput], _ state: inout ShowState)
        async throws(ShowEnd) -> [TerminalInput]
    {
        for (index, input) in inputs.enumerated() {
            let action = Self.helpInput(input, state)
            switch action {
            case .quit:
                throw .quit
            case .close, .closeArming:
                state.helpOpen = false
                try await drawContent(&state)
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
            return interruptQuits(state) ? .quit : .close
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

    // Whether Ctrl-C quits where the help is: in the picker, over a
    // window chosen there before its first frame, and while the session
    // waits for the app's new window (`forward(_:_:)`).
    private static func interruptQuits(_ state: ShowState) -> Bool {
        guard let shown = state.shown else {
            return true
        }

        return (shown.origin == .picker && shown.lastFrame == nil) || shown.waitsForFollow
    }
}
