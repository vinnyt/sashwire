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
    /// frame goes to the pane that has its window's frames, focused or not
    /// (`frameArrived(_:_:)`), and is drawn letterboxed in its content, or
    /// skipped while it can't be; under the help it is kept, to draw once
    /// the help closes.
    /// A resize measures the terminal again and redraws every pane.
    /// The ticker's ticks ask for the list (`tick(_:_:)`): the picker's,
    /// or while a window is shown the hint's, or while the session waits
    /// for the app's new window the follow's. The app's messages go to
    /// `handleServerMessage(_:_:)`, whatever the pane shows: a reply
    /// answers the request its id names, and an error the request or
    /// window its key names. A probe timeout that fired after the answer
    /// changes nothing. Each event's wait in the inbox goes into `state.timings`,
    /// and so do the frames written since the last event (`FrameOutput`
    /// writes them while the loop goes on); after each event a summary
    /// that is due goes to the timing log.
    func loop(_ state: inout ShowState) async throws(ShowEnd) -> Never {
        let leftover = state.pendingInput
        state.pendingInput = []
        state.eventPostedAt = stopwatch.now()
        // The probe judged the leftover for the picker (`.menu`).
        try await take(leftover, judged: .menu, &state)
        while true {
            guard let timed = await state.inbox.nextTimed() else {
                throw .ended
            }

            state.timings.taken(timed)
            state.eventPostedAt = timed.readAt ?? stopwatch.now() - timed.waited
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

    // Handles one event, whatever the pane shows, starting on the focused
    // pane (`PaneSet.act(on:)`). An event that ends the session because
    // the terminal's input ended is noted for the cleanup.
    private func handle(_ event: ShowEvent, _ state: inout ShowState) async throws(ShowEnd) {
        _ = state.panes.act(on: state.layout.focused)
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
            try await frameArrived(frame, &state)
        case .signal(.resize):
            try await resize(&state)
        case .tick(let token):
            try await tick(token, &state)
        case .server(let message):
            try await handleServerMessage(message, &state)
        default:
            break
        }
    }

    // Acts on `frame` in the pane that has its window's frames
    // (`PaneSet.framing(_:)`), wherever focus is: it becomes the window's
    // last frame and is drawn. A frame no pane has, such as a late one of
    // a window that left its pane or closed and waits for the app's new
    // one, is dropped.
    private func frameArrived(_ frame: Frame, _ state: inout ShowState) async throws(ShowEnd) {
        guard let id = state.panes.framing(frame.windowID), state.panes.act(on: id) else {
            return
        }

        // Read first: `shown` forwards to the current pane, so writing
        // through it holds all of `state`, which can't be read then.
        let arrivedAt = state.eventPostedAt
        state.shown?.lastFrame = frame
        state.shown?.lastFrameArrivedAt = arrivedAt
        try await draw(frame, arrivedAt: arrivedAt, &state)
    }

    // Draws `frame` of the shown window letterboxed in the pane's content
    // with the pane's image ids (`ShowPane.images`), sending only the
    // tiles that changed since the frame drawn before, or else the whole
    // frame after clearing the pane's images (`paneClearing(_:)`, which
    // may draw the other panes' images again first), and maps the mouse
    // over it from then on. A whole frame's tiles are the pane's on
    // screen from then on (`ShowPane.placedTiles`). A frame is skipped
    // while no window is shown, while the help covers the pane, while the
    // pane is too small to use, when no tile changed, or when it can't be
    // encoded.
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

        let band = state.panes.current.images
        let isWhole = Self.drawsWhole(frame, at: placement, over: shown.sent)
        // Only a whole draw deletes images; changed tiles replace theirs.
        var clearing = ImageClearing.ids(band.ids(tiles: 0))
        if isWhole {
            clearing = try await paneClearing(&state)
        }
        // After the clearing, which may delete every image and draw the
        // other panes again: none of that is this frame's encoding.
        let drawnAt = stopwatch.now()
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
        let sent = SentFrame(frame: frame, placement: placement)
        shown.sent = sent
        shown.pointer = PointerGeometry(
            placement: placement, cell: state.cell, frameWidth: Int(frame.width),
            frameHeight: Int(frame.height), encoding: state.modes.mouse)
        state.shown = shown
        // Tiles drawn over the last frame replace its images in place.
        if isWhole {
            state.panes.current.placedTiles = sent.tileCount
        }
    }

    // The bytes that draw `frame` at `placement` over `sent` with `band`'s
    // ids: the tiles that changed since, or the whole frame, after
    // `clearing`, when there is nothing to compare with
    // (`drawsWhole(_:at:over:)`). Nil when no tile changed, or the frame
    // can't be encoded.
    private static func drawing(
        _ frame: Frame, at placement: Placement, over sent: SentFrame?, band: ImageBand,
        clearing: ImageClearing
    ) -> Data? {
        guard !drawsWhole(frame, at: placement, over: sent), let sent else {
            return FrameDrawing.whole(frame, at: placement, band: band, clearing: clearing)
        }

        let tiles = TileGrid.tiles(
            frameWidth: Int(frame.width), frameHeight: Int(frame.height), placement: placement)
        let changed = TileDiff.changed(tiles, in: frame, since: sent.frame)
        guard !changed.isEmpty else {
            return nil
        }

        return FrameDrawing.tiles(changed, of: frame, band: band)
    }

    // Whether `frame` at `placement` is drawn whole: with nothing on
    // screen to compare it with (`sent` nil, as before the first frame or
    // after the images were deleted), or when `sent` was another size or
    // placed elsewhere (`SentFrame.base(for:at:)`).
    private static func drawsWhole(_ frame: Frame, at placement: Placement, over sent: SentFrame?)
        -> Bool
    {
        sent?.base(for: frame, at: placement) == nil
    }

    /// Deletes every image in place of a pane's delete by id, where that
    /// fails (`ImageDeletes.wholeTerminal`), and draws every other pane's
    /// images again; text stays. First every pane forgets its images
    /// (`forgetAllImages(_:)`). Then each other pane with a last frame, in
    /// the layout's reading order, draws it whole again in its own
    /// content, with none of its images left to delete, so none of these
    /// draws comes back here. It ends acting on the pane it started on,
    /// which has nothing on screen until it draws again.
    ///
    /// Reached only with the help closed: under the help no pane has tiles
    /// on screen (`openHelp(_:)`), so no clear needs it. Called there, it
    /// would draw nothing, as `draw` skips frames under the help, and
    /// leave every pane with no tiles on screen and no frame drawn, as
    /// opening the help does.
    func clearAllImages(_ state: inout ShowState) async throws(ShowEnd) {
        let acting = state.panes.current.id
        try await write(FrameDrawing.deleteImages)
        Self.forgetAllImages(&state)

        for id in state.layout.panes where id != acting && state.panes.act(on: id) {
            if let shown = state.shown, let frame = shown.lastFrame {
                try await draw(frame, arrivedAt: shown.lastFrameArrivedAt, &state)
            }
        }
        _ = state.panes.act(on: acting)
    }

    /// Draws every pane again over the whole terminal, at the size last
    /// measured, as a resize, the help closing, a split and a close do.
    /// With one pane it is `drawContent(_:)`, 1.1's redraw. Beside other panes, every image is
    /// deleted and the screen cleared in one write; then each pane, in the
    /// layout's reading order, is drawn on its blank cells
    /// (`drawPane(_:before:)`), with none of its tiles on screen until its
    /// frame is drawn whole again. It ends acting on the focused pane.
    /// Called with the help closed.
    func redrawPanes(_ state: inout ShowState) async throws(ShowEnd) {
        guard state.layout.panes.count > 1 else {
            try await drawContent(&state)
            return
        }

        try await write(FrameDrawing.deleteImages + TerminalControl.clearScreen)
        for id in state.layout.panes where state.panes.act(on: id) {
            state.panes.current.placedTiles = 0
            try await drawPane(&state)
        }
        _ = state.panes.act(on: state.layout.focused)
    }

    /// Draws what the pane shows again over the whole terminal, at the
    /// size last measured: the picker's whole page, or, after deleting
    /// every image and clearing the screen in the title row's write, the
    /// shown window (`drawPane(_:before:)`).
    func drawContent(_ state: inout ShowState) async throws(ShowEnd) {
        guard state.shown != nil else {
            try await drawPicker(&state)
            return
        }

        // Every image goes: none of the pane's tiles is on screen until its
        // frame is drawn whole again.
        state.panes.current.placedTiles = 0
        try await drawPane(&state, before: FrameDrawing.deleteImages + TerminalControl.clearScreen)
    }

    // Measures the terminal again. When its size changed, the terminal is
    // drawn again at the new size: the help while it is open, whose close
    // draws every pane; else every pane (`redrawPanes(_:)`). A size that
    // didn't change, as in a storm of signals, does nothing.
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

        try await redrawPanes(&state)
    }

    /// Draws the current pane in place, its cells taken as blank, with
    /// `before` at the front of its first write. A picker or launch list:
    /// its page. A window: `before` and its title row
    /// (`ShownWindow.titleRow(on:mark:)`), with its mark, in one write; the
    /// app told the pane's size if it changed and is usable, unless another
    /// pane has the window's frames, as when this pane only waits on it
    /// since it closed (`PaneSet.framedElsewhere(_:)`): that pane's size
    /// counts; then the last frame drawn whole where it now fits, as the
    /// app sends nothing while the window doesn't change. Until a frame is
    /// drawn again, nothing maps the mouse. Called with the help closed.
    func drawPane(_ state: inout ShowState, before: String = "") async throws(ShowEnd) {
        guard let shown = state.shown else {
            try await drawPicker(&state, before: before)
            return
        }

        let size = state.terminal
        state.shown?.sent = nil
        state.shown?.pointer = nil
        try await write(before + shown.titleRow(on: state.canvas(in: size), mark: state.titleMark))

        let windowID = shown.window.window.id
        let pane = state.paneSize(windowID: windowID, in: size)
        if let pane, pane != shown.pane, !state.panes.framedElsewhere(windowID) {
            await send(.resize(pane), &state)
        }
        state.shown?.pane = pane

        if let frame = shown.lastFrame {
            try await draw(frame, arrivedAt: shown.lastFrameArrivedAt, &state)
        }
    }
}
