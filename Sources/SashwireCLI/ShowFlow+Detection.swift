import Foundation
import SashwireCore

// Detecting Kitty graphics, and the cell size when the terminal doesn't
// report its pixels.
extension ShowFlow {
    /// Writes the probe once, then reads the terminal's answers until it
    /// has a result. Returns the cell size to draw with, the one `size`'s
    /// pixels give or else the one the terminal reported, and the input
    /// modes the terminal can use.
    ///
    /// Ctrl-C quits. No answer within `KittyProbe.timeout` counts as no
    /// Kitty graphics; the timeout is cancelled once detection ends. Input
    /// after the answer in the same read is kept in `state.pendingInput`.
    /// Reads pass the paste guard first, stamped as the loop stamps them,
    /// as a paste's rest can forge the answer.
    func detect(_ size: TerminalWindowSize, _ state: inout ShowState) async throws(ShowEnd)
        -> (cell: CellSize, modes: InputModes)
    {
        let measured = Self.cellSize(of: size)
        var probe = KittyProbe(cellSize: measured == nil ? .ask : .skip)
        try await write(probe.query)

        let timeout = startTimeout(posting: state.inbox)
        defer { timeout.cancel() }
        guard case .supported(let features) = try await answer(to: &probe, &state) else {
            throw .failed(.noKittyGraphics)
        }

        guard let cell = measured ?? features.cellSize else {
            throw .failed(.noCellSize)
        }
        return (cell, features.modes)
    }

    // Handles events until `probe` has a result. Resizes are measured once
    // detection ends; the app sends nothing worth reading before `show`,
    // but an error reply ends the run, as no window is shown yet.
    private func answer(to probe: inout KittyProbe, _ state: inout ShowState)
        async throws(ShowEnd) -> ProbeResult
    {
        while true {
            guard let timed = await state.inbox.nextTimed() else {
                throw .ended
            }

            let event = timed.event
            if let end = Self.end(for: event) {
                throw end
            }

            state.eventPostedAt = timed.readAt ?? stopwatch.now() - timed.waited
            switch event {
            case .input(let bytes):
                if let result = try Self.read(bytes, into: &probe, &state) {
                    return result
                }
            case .timeout:
                return .unsupported
            case .server(.error(let reply)):
                try await handleServerError(reply, &state)
            default:
                continue
            }
        }
    }

    // Feeds what `bytes` hold, past the paste guard, to `probe` until it
    // has a result, which is returned; the input after it is kept for the
    // main loop. Ctrl-C quits.
    private static func read(
        _ bytes: Data, into probe: inout KittyProbe, _ state: inout ShowState
    ) throws(ShowEnd) -> ProbeResult? {
        let inputs = state.pasteGuard.read(
            state.parser.feed(bytes), at: state.eventPostedAt, for: .menu)
        for (index, input) in inputs.enumerated() {
            guard !isInterrupt(input) else {
                throw .quit
            }

            if let result = probe.handle(input) {
                state.pendingInput = Array(inputs[(index + 1)...])
                return result
            }
        }
        return nil
    }

    // A task that posts `.timeout` once `KittyProbe.timeout` has passed,
    // unless it is cancelled first.
    private func startTimeout(posting inbox: ShowInbox) -> Task<Void, Never> {
        let sleeper = sleeper
        return Task {
            do {
                try await sleeper.sleep(for: KittyProbe.timeout)
            } catch {
                return
            }

            await inbox.post(.timeout)
        }
    }
}

// The key that quits while the terminal is probed, and closes the pane,
// or in the last pane quits, in the picker and before the first frame of
// a window chosen there. Otherwise, while a window is shown, Ctrl-C goes
// to it.
extension ShowFlow {
    /// Ctrl-C's key, with control: raw mode delivers it as a byte (ETX),
    /// Kitty keys as a key event.
    static let interruptKey = TerminalKey.character("c")

    /// Whether `input` is Ctrl-C going down, pressed or tapped, with no
    /// other modifier held. Caps Lock and Num Lock don't count.
    static func isInterrupt(_ input: TerminalInput) -> Bool {
        guard case .key(let press) = input else {
            return false
        }

        let wentDown = press.action == .press || press.action == .tap
        let held = press.modifiers.subtracting(.locks)
        return wentDown && press.key == interruptKey && held == .control
    }
}
