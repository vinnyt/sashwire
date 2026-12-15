import Foundation
import SashwireCore

// The running session: input, frames, ticks and resizes, until something
// ends it.
extension ShowFlow {
    /// Handles events until one ends the session, starting with input
    /// left over from the probe's last read, past the paste guard there.
    ///
    /// Keys and mouse reports go to what the pane shows: the window, where
    /// prefix `q` quits (see `forward(_:_:)`), or the picker (see
    /// `pick(_:_:)`), or the key help while it is open (see
    /// `readHelp(_:_:)`); the terminal's replies are read and dropped. A
    /// frame is drawn letterboxed in the content, or skipped while it
    /// can't be; under the help it is kept, to draw once the help closes.
    /// A resize measures the terminal again and redraws what changed.
    /// The ticker's ticks ask for the list (`tick(_:_:)`): the picker's,
    /// or while a window is shown the hint's, or while the session waits
    /// for the app's new window the follow's. While the picker
    /// is up, the app's messages go to it (`handlePickerMessage(_:_:)`);
    /// while a window is shown, to `handleWindowMessage(_:_:)`, which
    /// answers requests still waiting first, then can take the pane back
    /// to the picker. A probe timeout that fired after the answer changes
    /// nothing. Each event's wait in the inbox goes into `state.timings`,
    /// and so do the frames written since the last event (`FrameOutput`
    /// writes them while the loop goes on); after each event a summary
    /// that is due goes to the timing log.
    func loop(_ state: inout ShowState) async throws(ShowEnd) -> Never {
        let leftover = state.pendingInput
        state.pendingInput = []
        state.eventPostedAt = stopwatch.now()
        try await take(leftover, &state)
        while true {
            guard let timed = await state.inbox.nextTimed() else {
                throw .ended
            }

            state.timings.taken(timed)
            state.eventPostedAt = stopwatch.now() - timed.waited
            try await handle(timed.event, &state)
            await addWrittenFrames(to: &state.timings)
            await askRoundTrip(&state)
            await logDueTimings(&state)
        }
    }

    /// Adds the frames written since the last call to `timings`.
    func addWrittenFrames(to timings: inout ShowTimings) async {
        for frame in await output.takeWritten() {
            timings.frameDrawn(frame)
        }
    }

    // Sends the timing summary to the log once a period of
    // `ShowTimings.interval` is over, if anything happened in it.
    private func logDueTimings(_ state: inout ShowState) async {
        let counts = await state.inbox.counts
        if let summary = state.timings.dueSummary(at: stopwatch.now(), counts: counts) {
            timingLog.record(summary)
        }
    }

    // Handles one event, whatever the pane shows. An event that ends the
    // session because the terminal's input ended is noted for the cleanup.
    private func handle(_ event: ShowEvent, _ state: inout ShowState) async throws(ShowEnd) {
        if let end = Self.end(for: event) {
            state.inputEnded = Self.endsInput(event)
            throw end
        }

        switch event {
        case .input(let bytes):
            try await read(bytes, &state)
        case .inputIdle(let token):
            try await handleIdle(token, &state)
        case .frame(let frame):
            // Read first: `shown` forwards to the focused pane, so writing
            // through it holds all of `state`, which can't be read then.
            let arrivedAt = state.eventPostedAt
            state.shown?.lastFrame = frame
            state.shown?.lastFrameArrivedAt = arrivedAt
            try await draw(frame, arrivedAt: arrivedAt, &state)
        case .signal(.resize):
            try await resize(&state)
        case .tick(let token):
            try await tick(token, &state)
        case .server(let message) where state.shown == nil:
            try await handlePickerMessage(message, &state)
        case .server(let message):
            try await handleWindowMessage(message, &state)
        default:
            break
        }
    }

    // Draws `frame` of the shown window letterboxed in the pane's content
    // with the pane's image ids (`ShowPane.images`), sending only the
    // tiles that changed since the frame drawn before, or else the whole
    // frame after clearing the pane's images (`ShowPane.clearing(on:)`),
    // and maps the mouse over it from then on. A frame is skipped while no
    // window is shown, while the help covers the pane, while the pane is
    // too small to use, when no tile changed, or when it can't be encoded.
    // `arrivedAt` is when the frame reached the inbox, which decides the
    // keys it answers.
    // The write goes on while the loop handles what comes next (see
    // `FrameOutput`); the timings get the frame once it is written.
    private func draw(_ frame: Frame, arrivedAt: Duration, _ state: inout ShowState)
        async throws(ShowEnd)
    {
        guard
            !state.helpOpen,
            var shown = state.shown,
            let pane = state.paneFrame(in: state.terminal),
            let placement = ShowGeometry.placement(
                frameWidth: Int(frame.width), frameHeight: Int(frame.height), in: pane)
        else {
            return
        }

        let drawnAt = stopwatch.now()
        let band = state.focusedPane.images
        let clearing = state.focusedPane.clearing(on: state.canvas(in: state.terminal))
        guard
            let bytes = Self.drawing(
                frame, at: placement, over: shown.sent, band: band, clearing: clearing)
        else {
            return
        }

        let drawing = FrameDraw(
            width: Int(frame.width), height: Int(frame.height), arrivedAt: arrivedAt,
            drawnAt: drawnAt)
        await output.start(bytes, drawing: drawing, holding: state.inbox)
        shown.sent = SentFrame(frame: frame, placement: placement)
        shown.pointer = PointerGeometry(
            placement: placement, cell: state.cell, frameWidth: Int(frame.width),
            frameHeight: Int(frame.height), encoding: state.modes.mouse)
        state.shown = shown
    }

    // The bytes that draw `frame` at `placement` over `sent` with `band`'s
    // ids: the tiles that changed since, or the whole frame, after
    // `clearing`, when there is nothing to compare with. Nil when no tile
    // changed, or the frame can't be encoded.
    private static func drawing(
        _ frame: Frame, at placement: Placement, over sent: SentFrame?, band: ImageBand,
        clearing: ImageClearing
    ) -> Data? {
        guard let base = sent?.base(for: frame, at: placement) else {
            return FrameDrawing.whole(frame, at: placement, band: band, clearing: clearing)
        }

        let tiles = TileGrid.tiles(
            frameWidth: Int(frame.width), frameHeight: Int(frame.height), placement: placement)
        let changed = TileDiff.changed(tiles, in: frame, since: base)
        guard !changed.isEmpty else {
            return nil
        }

        return FrameDrawing.tiles(changed, of: frame, band: band)
    }

    /// Draws what the pane shows again over the whole terminal, at the
    /// size last measured: the picker's whole page, or the shown window's
    /// title row and last frame, telling the app the pane's size if it
    /// changed. Closing the help draws the pane with it.
    func drawContent(_ state: inout ShowState) async throws(ShowEnd) {
        guard let shown = state.shown else {
            try await drawPicker(&state)
            return
        }

        try await redraw(shown, &state)
    }

    // Measures the terminal again. When its size changed, what the pane
    // shows is drawn again at the new size: the help while it is open, the
    // pane once it closes; else the shown window, or the picker's whole
    // page. A size that didn't change, as in a storm of signals, does
    // nothing.
    private func resize(_ state: inout ShowState) async throws(ShowEnd) {
        let size = try measure(&state)
        guard size != state.terminal else {
            return
        }

        state.terminal = size
        guard !state.helpOpen else {
            try await drawHelp(state)
            return
        }

        try await drawContent(&state)
    }

    // Draws `shown` again in the resized terminal: deletes every image,
    // clears the screen and redraws the title row
    // (`ShownWindow.titleRow(on:)`); tells the app the pane's new
    // size if it changed and is usable; then draws the last frame again
    // where it now fits, as the app sends nothing while the window doesn't
    // change. Until a frame is drawn again, nothing maps the mouse.
    private func redraw(_ shown: ShownWindow, _ state: inout ShowState) async throws(ShowEnd) {
        let size = state.terminal
        state.shown?.sent = nil
        state.shown?.pointer = nil
        try await write(
            FrameDrawing.deleteImages + TerminalControl.clearScreen
                + shown.titleRow(on: state.canvas(in: size)))

        let pane = state.paneSize(windowID: shown.window.window.id, in: size)
        if let pane, pane != shown.pane {
            await send(.resize(pane), &state)
        }
        state.shown?.pane = pane

        if let frame = shown.lastFrame {
            try await draw(frame, arrivedAt: shown.lastFrameArrivedAt, &state)
        }
    }
}
