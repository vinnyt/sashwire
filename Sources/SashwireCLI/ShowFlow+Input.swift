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
//
// The paste guard (`PasteGuard`) drops the mouse, and keys but text (and
// Return and Tab, for the window only), from a paste's end until no read
// came for its window, ahead of the help, the picker and the forwarder
// alike, and of the probe (ShowFlow+Detection): a paste whose text holds
// the end marker can't press shortcuts, the prefix or the mouse, or
// choose in the picker. A read is judged by when it reached the inbox, a
// flush by when its read did, and both for what reads them then
// (`pasteReader(_:)`).
//
// Opening or closing the help hands the read's later inputs to what reads
// them next: the help, then the window or the picker.
//
// Before the first frame of a window chosen in the picker, Esc and Ctrl-C
// are taken ahead of the forwarder: Esc -> the picker, Ctrl-C -> quit.
//
// While the session waits for the app's new window (ShowFlow+Follow)
// there is no window to send to: Esc and prefix w -> the picker with the
// closed notice; Ctrl-C and prefix q -> quit; the rest is dropped.
//
// A read that leaves the parser waiting for more bytes (a lone ESC, half
// a sequence, an open paste) starts an idle timer; once the wait is over
// it posts `.inputIdle` with the read's number, and the parser's
// `flush()` ends what waits.
extension ShowFlow {
    /// Forwards what one read of the terminal holds, past the paste guard
    /// as read at `eventPostedAt`, then, while the parser waits for more
    /// bytes, starts the idle timer for this read.
    func read(_ bytes: Data, _ state: inout ShowState) async throws(ShowEnd) {
        let inputs = state.parser.feed(bytes)
        let reader = Self.pasteReader(state)
        try await take(state.pasteGuard.read(inputs, at: state.eventPostedAt, for: reader), &state)
    }

    /// What the paste guard judges a read for: the help or the picker, as
    /// `deliver(_:_:)` picks them, else the window. Judged once, before the
    /// read: keys that open the help or the picker are dropped while
    /// guarding, so only keys ahead of a paste's end in the same read can
    /// change what reads.
    static func pasteReader(_ state: ShowState) -> PasteGuard.Reader {
        state.helpOpen || state.shown == nil ? .menu : .window
    }

    /// Hands `inputs`, parsed from one read and past the paste guard, to
    /// what the pane shows: the read is counted in `idleToken`, then,
    /// while the parser waits for more bytes, the old idle timer is
    /// cancelled and a new one posts `.inputIdle(idleToken)` once the
    /// parser's `flushDelay` has passed.
    func take(_ inputs: [TerminalInput], _ state: inout ShowState) async throws(ShowEnd) {
        state.idleToken += 1
        try await deliver(inputs, &state)
        guard let delay = state.parser.flushDelay else {
            return
        }

        state.idleTimer?.cancel()
        state.idleTimer = startIdleTimer(after: delay, posting: state.idleToken, to: state.inbox)
    }

    /// Ends the parser's wait and hands what it held to what the pane
    /// shows, past the paste guard as of that read, when `token` is the
    /// latest read's: an idle timer of an earlier read is stale, as more
    /// bytes came since.
    func handleIdle(_ token: UInt64, _ state: inout ShowState) async throws(ShowEnd) {
        guard token == state.idleToken else {
            return
        }

        let reader = Self.pasteReader(state)
        try await deliver(state.pasteGuard.flushed(state.parser.flush(), for: reader), &state)
    }

    /// Sends the input `inputs` make to the shown window, wheel steps
    /// summed, mapping the mouse over its `pointer`. Prefix `q` throws
    /// `.quit`; prefix `w` hides the window and opens the picker
    /// (`pickAnother(_:)`), dropping what the read held after it; prefix
    /// `?` opens the help (`openHelp(_:)`). Returns the inputs after the
    /// one that opened the help, for the help to read; none otherwise.
    ///
    /// Until a frame of the window has arrived, input is dropped: the
    /// window isn't on screen yet, and the app can refuse input only once
    /// it has sent a frame. The forwarder still reads it, so the prefix
    /// keys work. With no window shown everything is dropped, prefix
    /// included: the picker's input goes through `pick(_:_:)` instead.
    ///
    /// Before the first frame of a window chosen in the picker, nothing of
    /// it is on screen, so Esc goes back to the picker (`cancelShow(_:_:)`)
    /// and Ctrl-C quits, even after the prefix. The inputs before the key
    /// are forwarded first; those after it are dropped. When those before
    /// it open the help, the help reads the key and what follows.
    ///
    /// While the session waits for the app's new window, nothing is sent
    /// (`whileWaiting(_:after:_:)`).
    func forward(_ inputs: [TerminalInput], _ state: inout ShowState)
        async throws(ShowEnd) -> [TerminalInput]
    {
        if let closed = state.shown, closed.waitsForFollow {
            try await whileWaiting(inputs, after: closed, &state)
            return []
        }

        let keyboard = state.modes.keyboard
        guard let shown = state.shown, shown.origin == .picker, shown.lastFrame == nil,
            let index = inputs.firstIndex(where: {
                Self.isInterrupt($0) || Self.isEscape($0, keyboard: keyboard)
            })
        else {
            return try await sendToWindow(inputs, &state)
        }

        let rest = try await sendToWindow(Array(inputs[..<index]), &state)
        if state.helpOpen {
            return rest + inputs[index...]
        }
        guard state.shown != nil else {
            // Prefix w took the pane back already.
            return []
        }
        if Self.isInterrupt(inputs[index]) {
            throw .quit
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
    // after `closed` closed. Ctrl-C quits and Esc going down opens the
    // picker with the closed notice, ahead of the prefix. The forwarder
    // reads the rest for the prefix alone: q quits, w opens that picker.
    // Nothing reaches the app: the new window may already be raised under
    // the pane. A release of a key or button pressed before the close is
    // dropped too, as the app let go of the share's keys and buttons when
    // the share stopped.
    private func whileWaiting(
        _ inputs: [TerminalInput], after closed: ShownWindow, _ state: inout ShowState
    ) async throws(ShowEnd) {
        let keyboard = state.modes.keyboard
        for input in inputs {
            if Self.isInterrupt(input) {
                throw .quit
            }
            let actions = state.shown?.forwarder.forward(input, pointer: nil) ?? []
            if actions.contains(.quit) {
                throw .quit
            }
            if Self.isEscape(input, keyboard: keyboard) || actions.contains(.windows) {
                try await pickAfterClose(closed, &state)
                return
            }
        }
    }

    // Hands `inputs` to the shown window's forwarder and acts on what it
    // makes, as `forward(_:_:)` describes. The forwarder stops at the
    // input that opens the help: those after it are returned, unread.
    private func sendToWindow(_ inputs: [TerminalInput], _ state: inout ShowState)
        async throws(ShowEnd) -> [TerminalInput]
    {
        var actions: [ForwardAction] = []
        var rest: [TerminalInput] = []
        let pointer = state.shown?.pointer
        for (index, input) in inputs.enumerated() {
            let made = state.shown?.forwarder.forward(input, pointer: pointer) ?? []
            actions += made
            if made.contains(.help) {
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
            case .send(let event):
                await sendInput(event, &state)
            }
        }
        return []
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

    // Hands `inputs` to the help while it is open, else to the focused
    // pane's shown window's forwarder, or with no window shown to its
    // picker's keys, once the status reports among them are timed.
    // Opening or closing the help hands what is left to whichever reads
    // it now; each pass starts on the focused pane again.
    private func deliver(_ inputs: [TerminalInput], _ state: inout ShowState)
        async throws(ShowEnd)
    {
        var rest = await takeStatusReports(inputs, &state)
        while !rest.isEmpty {
            _ = state.panes.act(on: state.layout.focused)
            if state.helpOpen {
                rest = try await readHelp(rest, &state)
            } else if state.shown == nil {
                rest = try await pick(rest, &state)
            } else {
                rest = try await forward(rest, &state)
            }
        }
    }

    // A task that posts `.inputIdle(token)` once `delay` has passed,
    // unless it is cancelled first.
    private func startIdleTimer(
        after delay: Duration, posting token: UInt64, to inbox: ShowInbox
    ) -> Task<Void, Never> {
        let sleeper = sleeper
        return Task {
            do {
                try await sleeper.sleep(for: delay)
            } catch {
                return
            }

            await inbox.post(.inputIdle(token))
        }
    }
}
