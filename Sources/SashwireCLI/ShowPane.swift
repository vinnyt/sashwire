import SashwireCore

/// One pane of the session: the window it shows, or its picker. Where it
/// is drawn comes from the session's layout (`ShowState.layout`).
struct ShowPane {
    /// The id of the pane a session starts with.
    static let firstID = PaneID(1)

    /// The pane's id in the session's layout.
    let id: PaneID

    /// The image ids the pane draws its frames' tiles with, apart from
    /// every other pane's.
    let images: ImageBand

    /// The window the pane shows; nil while it shows none. The session
    /// sets it once the app is asked to share the window and drops it when
    /// the pane goes back to the picker; the cleanup hides one still set.
    var shown: ShownWindow?

    /// The window picker: the windows listed, the filter and the
    /// selection. The pane shows it while no window is shown.
    var picker = WindowPicker()

    /// The launch list, while the pane shows it in place of the window
    /// list; nil otherwise. A fresh one each time Launch… is chosen.
    var launcher: LaunchPicker?

    /// What the window list asks before it shows a window another pane
    /// shows; nil for none. While it is open the list's header asks it,
    /// and the list reads only its answer (ShowFlow+SameWindow).
    var question: SameWindowQuestion?

    /// How many of its band's tiles the pane has on screen, from tile 0:
    /// a whole draw sets it (`ShowFlow+Loop`), and a clear zeroes it
    /// (`ShowFlow.clearPaneImages(_:)`), as does deleting every image
    /// (`ShowFlow.openHelp(_:)`, `ShowFlow.redrawPanes(_:)`,
    /// `ShowFlow.clearAllImages(_:)`). Kept apart from `shown`, so the
    /// clear after a window leaves the pane still knows them.
    var placedTiles = 0

    /// How the pane deletes its images on `canvas`, its own, before it
    /// draws a frame whole or as it leaves its window: every image while
    /// it fills the terminal, as 1.1 does; else only the ids of the tiles
    /// it has on screen (`placedTiles`), none when it has none, so other
    /// panes' images stay.
    func clearing(on canvas: PaneCanvas) -> ImageClearing {
        guard !canvas.fillsTerminal else {
            return .all
        }

        return .ids(images.ids(tiles: placedTiles))
    }
}

// What the session shows is its current pane's (`PaneSet.current`), which
// is drawn where the layout puts it.
extension ShowState {
    /// The window the current pane shows (`ShowPane.shown`).
    var shown: ShownWindow? {
        get { panes.current.shown }
        set { panes.current.shown = newValue }
    }

    /// The current pane's window picker (`ShowPane.picker`).
    var picker: WindowPicker {
        get { panes.current.picker }
        set { panes.current.picker = newValue }
    }

    /// The current pane's launch list (`ShowPane.launcher`).
    var launcher: LaunchPicker? {
        get { panes.current.launcher }
        set { panes.current.launcher = newValue }
    }

    /// The mark the current pane's title row takes: none in one pane, as
    /// 1.1 draws it; `.focused` for the layout's focused pane beside
    /// others; else `.unfocused`.
    var titleMark: TitleMark {
        guard layout.panes.count > 1 else {
            return .unmarked
        }

        return panes.current.id == layout.focused ? .focused : .unfocused
    }

    /// Where the current pane is drawn in `terminal`: its frame in the
    /// layout. Nil only when the layout lacks the pane.
    func paneFrame(in terminal: TerminalSize) -> PaneFrame? {
        layout.frames(in: terminal).first { $0.id == panes.current.id }
    }

    /// The cells the current pane draws text on in `terminal`: its title
    /// row and content (`paneFrame(in:)`). Without a frame, a canvas of no
    /// cells.
    func canvas(in terminal: TerminalSize) -> PaneCanvas {
        guard let frame = paneFrame(in: terminal) else {
            let none = CellRect(column: 0, row: 0, columns: 0, rows: 0)
            return PaneCanvas(cells: none, in: terminal)
        }

        return PaneCanvas(frame, in: terminal)
    }

    /// The current pane's content size in pixels in `terminal`, which the
    /// window `windowID` is resized to match; nil when the pane can't show
    /// a window (`ShowGeometry.paneSize(windowID:in:)`).
    func paneSize(windowID: UInt32, in terminal: TerminalSize) -> PaneSize? {
        paneFrame(in: terminal).flatMap { ShowGeometry.paneSize(windowID: windowID, in: $0) }
    }
}
