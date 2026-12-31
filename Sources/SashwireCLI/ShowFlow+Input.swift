import Foundation
import SashwireCore

// Typing and clicking in the shown window. What the terminal sends goes
// through the parser and the forwarder; the input it makes is queued for
// the app. While no window is shown the inputs go to the picker instead
// (`pick(_:_:)`), and while the key help is open to it (`readHelp(_:_:)`).
//
//     read --parser--> inputs --paste guard--> inputs --forwarder-->
//         actions --coalesced-->
//         .send: queued for the app (after the first frame)
//         .quit: the show ends
//         .windows: the window is hidden, the picker opens
//         .help: the help covers the window (ShowFlow+Help)
//         .pane: focus moves, or a pane splits or closes (ShowFlow+Panes)
//
// Opening or closing the help hands the read's later inputs to what reads
// them next: the help, then the window or the picker. So does a pane key
// (with splits on): the inputs after it go to the pane focused then, never
// to the one it left, whichever reader read it.
//
// Before the first frame of a window chosen in the picker, Esc and Ctrl-C
// are taken ahead of the forwarder: Esc -> the picker, Ctrl-C -> the pane
// closes (ShowFlow+Panes), or in the last pane the run ends.
//
// While the session waits for the app's new window (ShowFlow+Follow)
// there is no window to send to: Esc and prefix w -> the picker with the
// closed notice; Ctrl-C -> the pane closes, or in the last pane the run
// ends; prefix q -> quit; a pane key -> it acts; the rest is dropped.
//
// Closing the pane hands the read's later inputs to the pane focused
// then, as a pane key does.
//
// How a read reaches these readers, past the paste guard, and its idle
// timer: ShowFlow+InputReads.
extension ShowFlow {
    /// Sends the input `inputs` make to the shown window, wheel steps
    /// summed, mapping the mouse over its `pointer`. Prefix `q` throws
    /// `.quit`; prefix `w` hides the window and opens the picker
    /// (`pickAnother(_:)`), dropping what the read held after it; prefix
    /// `?` opens the help (`openHelp(_:)`); a pane key acts
    /// (`paneCommand(_:_:)`). Returns the inputs after the one that opened
    /// the help, for the help to read, or after the pane key, for the pane
    /// focused then; none otherwise.
    ///
    /// Until a frame of the window has arrived, input is dropped: the
    /// window isn't on screen yet, and the app can refuse input only once
    /// it has sent a frame. The forwarder still reads it, so the prefix
    /// keys work. With no window shown everything is dropped, prefix
    /// included: the picker's input goes through `pick(_:_:)` instead.
    ///
    /// Before the first frame of a window chosen in the picker, nothing of
    /// it is on screen, so Esc goes back to the picker (`cancelShow(_:_:)`)
    /// and Ctrl-C closes the pane (`closePane(_:)`), even after the prefix;
    /// in the last pane that throws `.quit`. The inputs before the key are
    /// forwarded first; those after Esc are dropped, and those after Ctrl-C
    /// returned, for the pane focused then. When those before
    /// it open the help, the help reads the key and what follows; when
    /// they hold a pane key, the pane focused then reads what follows it,
    /// the key included: when focus moved, another pane, so the key never
    /// closes or cancels this one; when focus stayed, as after an arrow at
    /// an edge or a split with no room, this pane, where the key acts.
    ///
    /// While the session waits for the app's new window, nothing is sent
    /// (`whileWaiting(_:after:_:)`).
    func forward(_ inputs: [TerminalInput], _ state: inout ShowState)
        async throws(ShowEnd) -> [TerminalInput]
    {
        if let closed = state.shown, closed.waitsForFollow {
            return try await whileWaiting(inputs, after: closed, &state)
        }

        let keyboard = state.modes.keyboard
        guard let shown = state.shown, shown.origin == .picker, shown.lastFrame == nil,
            let index = inputs.firstIndex(where: {
                Self.isInterrupt($0) || Self.isEscape($0, keyboard: keyboard)
            })
        else {
            return try await sendToWindow(inputs, &state)
        }

        let acting = state.panes.current.id
        let rest = try await sendToWindow(Array(inputs[..<index]), &state)
        // The help opened, or a pane key stopped the read: the help, or
        // the pane focused then (this one, when focus stayed), reads on.
        if state.helpOpen || state.panes.current.id != acting || !rest.isEmpty {
            return rest + inputs[index...]
        }
        guard state.shown != nil else {
            // Prefix w took the pane back already.
            return []
        }
        if Self.isInterrupt(inputs[index]) {
            try await closePane(&state)
            return Array(inputs.dropFirst(index + 1))
        }

        try await cancelShow(shown, &state)
        return []
    }

    // Whether `input` is Esc going down, read as the picker reads it
    // (`PickerKeys`): a Kitty-mode tap a stall left behind is no key. A
    // Kitty repeat isn't either, as for Ctrl-C (`isInterrupt(_:)`): the
    // Esc that chose the window, still held, would go back.
    private static func isEscape(_ input: TerminalInput, keyboard: KeyboardProtocol) -> Bool {
        guard case .key(let press) = input,
            let press = KittyTaps.admitted(press, keyboard: keyboard)
        else {
            return false
        }

        let wentDown = press.action == .press || press.action == .tap
        return wentDown && press.key == .named(.escape)
    }

    // Reads `inputs` while the session waits for the app's new window,
    // after `closed` closed. Ctrl-C closes the pane (`closePane(_:)`), or
    // in the last pane quits, and Esc going down opens the picker with
    // the closed notice, ahead of the prefix. The forwarder
    // reads the rest for the prefix alone: q quits, w opens that picker,
    // a pane key acts. Nothing reaches the app: the new window may
    // already be raised under the pane. A release of a key or button
    // pressed before the close is dropped too, as the app let go of the
    // share's keys and buttons when the share stopped. Returns the inputs
    // after a pane key or the Ctrl-C that closed the pane, for the pane
    // focused then; none otherwise.
    private func whileWaiting(
        _ inputs: [TerminalInput], after closed: ShownWindow, _ state: inout ShowState
    ) async throws(ShowEnd) -> [TerminalInput] {
        let keyboard = state.modes.keyboard
        for (index, input) in inputs.enumerated() {
            if Self.isInterrupt(input) {
                try await closePane(&state)
                return Array(inputs.dropFirst(index + 1))
            }
            let actions = state.shown?.forwarder.forward(input, pointer: nil) ?? []
            if actions.contains(.quit) {
                throw .quit
            }
            if Self.isEscape(input, keyboard: keyboard) || actions.contains(.windows) {
                try await pickAfterClose(closed, &state)
                return []
            }
            if let command = actions.lazy.compactMap(\.paneCommand).first {
                try await paneCommand(command, &state)
                return Array(inputs.dropFirst(index + 1))
            }
        }
        return []
    }

    // Hands `inputs` to the shown window's forwarder and acts on what it
    // makes, as `forward(_:_:)` describes. The forwarder stops at the
    // input that opens the help or makes a pane key: those after it are
    // returned, unread.
    private func sendToWindow(_ inputs: [TerminalInput], _ state: inout ShowState)
        async throws(ShowEnd) -> [TerminalInput]
    {
        var actions: [ForwardAction] = []
        var rest: [TerminalInput] = []
        let pointer = state.shown?.pointer
        for (index, input) in inputs.enumerated() {
            let made = state.shown?.forwarder.forward(input, pointer: pointer) ?? []
            actions += made
            if made.contains(where: \.handsOn) {
                rest = Array(inputs.dropFirst(index + 1))
                break
            }
        }

        for action in ForwardAction.coalesced(actions) {
            switch action {
            case .quit:
                throw .quit
            case .windows:
                try await pickAnother(&state)
                return []
            case .help:
                try await openHelp(&state)
                return rest
            case .pane(let command):
                try await paneCommand(command, &state)
                return rest
            case .send(let event):
                await sendInput(event, &state)
            }
        }
        return []
    }

    /// Lets go of what the current pane holds as focus leaves it, so
    /// nothing held there acts in the pane focused next: the shown
    /// window's forwarder reads focus lost, which sends the ups of the
    /// keys and buttons it sent down (`sendToWindow(_:_:)`) and disarms
    /// its prefix, and the pickers' shared prefix is disarmed. A window
    /// waiting for the app's new one only disarms: its share has ended,
    /// and the app let go of its keys and buttons then, so the ups are
    /// dropped, as `whileWaiting(_:after:_:)` drops releases.
    func releaseHeld(_ state: inout ShowState) async throws(ShowEnd) {
        state.keys.disarm()
        guard let shown = state.shown else {
            return
        }
        guard !shown.waitsForFollow else {
            _ = state.shown?.forwarder.forward(.focus(.lost), pointer: nil)
            return
        }

        _ = try await sendToWindow([.focus(.lost)], &state)
    }

    // Sends `event` to the shown window once its first frame has arrived,
    // as `forward(_:_:)` describes; drops it before. A key going down is
    // timed from the read.
    private func sendInput(_ event: InputEvent, _ state: inout ShowState) async {
        guard state.shown?.lastFrame != nil else {
            return
        }

        if case .key(let key) = event, key.phase == .down {
            let now = stopwatch.now()
            state.timings.keySent(readAt: state.eventPostedAt, sentAt: now)
            state.roundTrip.keySent(at: now)
        }
        await send(.input(event), &state)
    }
}

extension ForwardAction {
    // Whether the forwarder's read stops at this action, handing the
    // inputs after it on (`sendToWindow(_:_:)`): the help opening, or a
    // pane key.
    fileprivate var handsOn: Bool {
        self == .help || paneCommand != nil
    }

    // The pane key this action is, if it is one.
    fileprivate var paneCommand: PaneCommand? {
        guard case .pane(let command) = self else {
            return nil
        }

        return command
    }
}
