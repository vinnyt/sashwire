import Foundation
import SashwireCore

// How one read of the terminal reaches what reads it: the parser, the
// paste guard, then the help (ShowFlow+Help), the picker
// (ShowFlow+Picker) or the shown window (ShowFlow+Input), each pass on
// the focused pane.
//
// The paste guard (`PasteGuard`) drops the mouse, and keys but text (and
// Return and Tab, for the window only), from a paste's end until no read
// came for its window, ahead of the help, the picker and the forwarder
// alike, and of the probe (ShowFlow+Detection): a paste whose text holds
// the end marker can't press shortcuts, the prefix or the mouse, or
// choose in the picker. A read is judged by when it reached the inbox, a
// flush by when its read did, and both for what reads them then
// (`pasteReader(_:)`). What a pane key hands to another pane is judged
// again, at the same read's time, when the read was judged for a window
// and that pane reads as the picker or the help: Return and Tab right
// behind a paste's end choose in no pane's picker. Erring safe, a key
// typed in that read between the pane key and a paste may be dropped.
//
// Opening or closing the help, or a pane key, hands the read's later
// inputs to what reads them next (`deliver(_:judged:_:)`).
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
        let admitted = state.pasteGuard.read(inputs, at: state.eventPostedAt, for: reader)
        try await take(admitted, judged: reader, &state)
    }

    /// What the paste guard judges a read for: the help or the picker, as
    /// `deliver(_:_:)` picks them, else the window. Judged once, before the
    /// read: keys that open the help or the picker are dropped while
    /// guarding, so only keys ahead of a paste's end in the same read can
    /// change what reads. A pane key is one: what it hands on is judged
    /// again for the pane it reaches (`deliver(_:judged:_:)`).
    static func pasteReader(_ state: ShowState) -> PasteGuard.Reader {
        state.helpOpen || state.shown == nil ? .menu : .window
    }

    /// Hands `inputs`, parsed from one read and past the paste guard as
    /// judged for `reader`, to what the pane shows: the read is counted in
    /// `idleToken`, then, while the parser waits for more bytes, the old
    /// idle timer is cancelled and a new one posts `.inputIdle(idleToken)`
    /// once the parser's `flushDelay` has passed.
    func take(
        _ inputs: [TerminalInput], judged reader: PasteGuard.Reader, _ state: inout ShowState
    ) async throws(ShowEnd) {
        state.idleToken += 1
        try await deliver(inputs, judged: reader, &state)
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
        let admitted = state.pasteGuard.flushed(state.parser.flush(), for: reader)
        try await deliver(admitted, judged: reader, &state)
    }

    // Hands `inputs` to the help while it is open, else to the focused
    // pane's shown window's forwarder, or with no window shown to its
    // picker's keys, once the status reports among them are timed.
    // Opening or closing the help, or a pane key, hands what is left to
    // whichever reads it now; each pass starts on the focused pane again,
    // so the inputs after a pane key reach the pane focused then. The
    // paste guard judged `inputs` for `reader`; what a pane key hands to
    // a pane that reads as a menu, from a read judged for a window, it
    // judges again for the menu (`PasteGuard.flushed(_:for:)`), at the
    // same read's time, so Return and Tab behind a paste's end don't pass.
    private func deliver(
        _ inputs: [TerminalInput], judged reader: PasteGuard.Reader, _ state: inout ShowState
    ) async throws(ShowEnd) {
        var judged = reader
        var reading = state.layout.focused
        var rest = await takeStatusReports(inputs, &state)
        while !rest.isEmpty {
            _ = state.panes.act(on: state.layout.focused)
            let moved = state.layout.focused != reading
            reading = state.layout.focused
            if moved, judged == .window, Self.pasteReader(state) == .menu {
                rest = state.pasteGuard.flushed(rest, for: .menu)
                judged = .menu
            }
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
