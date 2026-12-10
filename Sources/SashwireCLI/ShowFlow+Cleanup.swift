import Foundation
import SashwireCore

// Ending a show: undoing what was set up, once, newest first.
extension ShowFlow {
    /// The longest the cleanup waits for the terminal to answer the DA1
    /// query it sends as it leaves the session.
    static let drainTimeout: Duration = .milliseconds(500)

    /// The longest the cleanup waits for the hide to be written before it
    /// closes the link anyway.
    static let hideTimeout: Duration = .milliseconds(250)

    /// Undoes what `state` says was set up:
    ///
    ///     stop the ticker, watching signals, the idle timer and sending
    ///     -> hide the shown window (if there is one, the link is open,
    ///        no send is under way and no launch waits), waiting at most
    ///        `hideTimeout`
    ///     -> close the link (unless a terminate signal already did)
    ///     -> wait for the frame and questions being written, if any
    ///     -> log the timings' last summary (if anything happened)
    ///     -> turn the input modes off and leave the session (if entered),
    ///        then drain the terminal's input (unless it ended)
    ///     -> close the inbox, stop the readers
    ///     -> restore the mode (if raw)
    ///
    /// Signals stop being watched before anything that could block: while
    /// they are watched, SIGTERM and SIGHUP are ignored, so a write stuck
    /// on a stalled SSH terminal would leave nothing able to end the CLI.
    /// Stopping the sender drops what waits to be sent. A send still under
    /// way means the app may have stopped reading, and the hide would wait
    /// behind it, so it isn't sent: closing the link ends the session, and
    /// the app stops sharing then. Even with no send under way, an app
    /// that stopped reading can leave the socket full, so the hide is
    /// given up after `hideTimeout`: quitting never waits on the socket,
    /// and closing the link ends the stuck write. While a launch waits,
    /// the shown window's `show` is still held, so there is no share to
    /// stop, and nothing is sent: the held messages are dropped.
    /// The frame being written, and any status question after it, are
    /// waited for only once signals end the CLI again and the app has
    /// stopped sharing, so a frame stuck on a
    /// stalled terminal holds nothing else up; once it is written it goes
    /// into the last summary, and the session is left after it.
    /// The input reader runs until the drain is done, as the drain reads
    /// through the inbox. The inbox is closed, never its reader cancelled:
    /// `ShowInbox.next()` doesn't end on cancellation.
    func cleanUp(_ state: ShowState) async {
        state.ticker?.cancel()
        if let watch = state.signalWatch {
            watch.cancel()
            await watch.value
        }
        state.idleTimer?.cancel()

        let sending = await state.sender.stop()
        if let shown = state.shown, !sending, !state.requests.holds {
            await hide(shown.window.window.id)
        }
        await link.close()

        await output.idle()
        var timings = state.timings
        await addWrittenFrames(to: &timings)
        let counts = await state.inbox.counts
        if let summary = timings.finalSummary(at: stopwatch.now(), counts: counts) {
            timingLog.record(summary)
        }

        if state.stage >= .session {
            await leaveSession(state)
        }
        await state.inbox.close()
        for reader in state.readers {
            reader.cancel()
        }
        if state.stage >= .rawMode {
            terminal.restoreMode()
        }
    }

    /// Reads and drops what the terminal sends until it answers DA1, its
    /// input ends or fails, or `drainTimeout` passes, whichever is first.
    ///
    /// A terminal answers DA1 after what it sent before the query, so key
    /// releases and mouse or focus reports sent before it took the input
    /// modes off are read here, not left for the shell once its mode is
    /// restored. `parser` carries the show's framing over, so a sequence
    /// split by the last read still frames. Other events are dropped.
    static func drain(_ inbox: ShowInbox, parser: TerminalInputParser, sleeper: any Sleeper) async {
        let deadline = Task {
            do {
                try await sleeper.sleep(for: drainTimeout)
            } catch {
                return
            }

            // Ends the wait below: a closed inbox's `next()` returns nil.
            await inbox.close()
        }
        defer { deadline.cancel() }

        var parser = parser
        while let event = await inbox.next() {
            if case .input(let bytes) = event, parser.feed(bytes).contains(.deviceAttributes) {
                return
            }
            if endsInput(event) {
                return
            }
        }
    }

    // Sends `.hide` for `windowID`, waiting until it is written or
    // `hideTimeout` has passed, whichever is first. The send runs on a
    // task of its own, so a write stuck on a full socket can't hold the
    // cleanup: the link's close, next, shuts the socket down, which ends
    // the write with EPIPE.
    private func hide(_ windowID: UInt32) async {
        let (over, finish) = AsyncStream<Void>.makeStream()
        let link = link
        let sleeper = sleeper
        Task {
            await link.send(.hide(windowID: windowID))
            finish.finish()
        }
        let timer = Task {
            // Cancelled once the hide is written; finishing again does
            // nothing.
            try? await sleeper.sleep(for: Self.hideTimeout)
            finish.finish()
        }

        for await _ in over {}
        timer.cancel()
    }

    // Turns the modes off in reverse, popping the Kitty keyboard flags
    // while still on the alternate screen, then deletes every image and
    // leaves the session, in one write. While the terminal's input is open
    // the write ends with a DA1 query, and the input is drained up to its
    // answer. A failed write is ignored and nothing is drained: the
    // terminal is gone, so there is nothing left to restore on it or read
    // from it.
    private func leaveSession(_ state: ShowState) async {
        let leave = TerminalControl.disableInput(state.modes) + FrameDrawing.endSession
        let query = state.inputEnded ? "" : TerminalControl.deviceAttributesQuery
        do {
            try await terminal.write(Data((leave + query).utf8))
        } catch {
            return
        }

        guard !state.inputEnded else {
            return
        }

        await Self.drain(state.inbox, parser: state.parser, sleeper: sleeper)
    }
}
