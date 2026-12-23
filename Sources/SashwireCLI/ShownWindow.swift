import SashwireCore

/// Where the window a session's pane shows came from.
enum ShowOrigin: Equatable, Sendable {
    /// `sashwire show <target>` started the session with it.
    case command

    /// The picker: Enter chose it, or Esc went back to it.
    case picker
}

/// One window the session's pane shows, and what showing it has set up:
/// how input reaches it, the pane size the app was told, the frame on
/// screen and the new-window hint. The session holds one while a window
/// is shown (`ShowState.shown`); each show starts a new one.
struct ShownWindow {
    /// How often the session asks for the list while a window is shown,
    /// to count the shown app's new windows (`extraWindows`).
    static let hintInterval: Duration = .seconds(3)

    /// The window shown.
    let window: ResolvedWindow

    /// Where the window came from. An error before its first frame takes
    /// one from the picker back to the picker, but ends a run that
    /// `sashwire show` started with it.
    let origin: ShowOrigin

    /// Turns what the terminal sends into input for the window, in the
    /// keyboard protocol the probe found.
    var forwarder: InputForwarder

    /// Where the frame on screen is drawn, to map the mouse with; nil
    /// while none is.
    var pointer: PointerGeometry?

    /// The pane size the app was last told, or nil while the pane is too
    /// small to use.
    var pane: PaneSize?

    /// The window's latest frame, drawn again after a resize: the app
    /// sends nothing while the window doesn't change.
    var lastFrame: Frame?

    /// When `lastFrame` reached the inbox, a stopwatch reading. Drawn
    /// again, it answers no key typed since.
    var lastFrameArrivedAt: Duration = .zero

    /// The last frame handed to the terminal, which the next one is
    /// compared with; nil before the first frame and whenever its images
    /// were deleted, so the next one is drawn whole.
    var sent: SentFrame?

    /// How many windows the shown app has, in the list the show came from.
    var startWindows: Int {
        window.app.windows.count
    }

    /// How many windows more than `startWindows` the shown app had in the
    /// latest list, less the new ones other panes show
    /// (`newWindows(in:skipping:)`); never below 0. The title row's hint
    /// counts them.
    var extraWindows = 0

    /// How many windows more than `startWindows` the shown app has in
    /// `apps`, by its pid, none once it is gone, less those in
    /// `shownElsewhere`, the windows other panes show, that it didn't have
    /// at the start; never below 0. With none elsewhere, 1.1's count.
    ///
    ///     start 42, 43; now 42, 43, 50; 50 shown elsewhere -> 0
    func newWindows(in apps: [AppEntry], skipping shownElsewhere: Set<UInt32>) -> Int {
        let windows = apps.first { $0.pid == window.app.pid }?.windows ?? []
        let started = Set(window.app.windows.map(\.id))
        let elsewhere = windows.filter {
            shownElsewhere.contains($0.id) && !started.contains($0.id)
        }
        return max(0, windows.count - startWindows - elsewhere.count)
    }

    /// A note that the title row shows in place of the title, such as
    /// `PaneText.noRoom` or why the app refused input, until the hint tick
    /// at which `WindowFollow.noticeEnds(atTick:)` holds, or the window
    /// closes; one set while the session waits for the app's new window,
    /// in place of the closed notice until the wait ends. Nil for none.
    var note: TitleNote?

    /// Whether Sashwire may control the shown app, as the latest list with
    /// the app in it says; nil until one comes after the show's own.
    var listedControl: Permission?

    /// Where the show stands with following the app's new window: waiting
    /// for one since the window closed, or followed to with its notice;
    /// nil for neither.
    var follow: FollowStage?

    /// Whether the window closed and the session waits for the app's new
    /// window (`WindowFollow`).
    var waitsForFollow: Bool {
        guard case .waiting? = follow else {
            return false
        }

        return true
    }

    /// The title row, drawn on the first row of `canvas`, the pane's. It is
    /// the first of these there is: the note (`note`), while the session
    /// waits for the app's new window too; the closed notice while it
    /// waits, its `closed` never cut; the follow notice; the window's title
    /// with the hint (`WindowTitle.row`). Each is fitted to the canvas's
    /// columns, less ●'s cells beside other panes, and takes `mark`
    /// (`PaneTitle`): none in one pane, 1.1's row.
    func titleRow(on canvas: PaneCanvas, mark: TitleMark = .unmarked) -> String {
        let text = PaneTitle.row({ titleText(columns: $0) }, mark: mark, columns: canvas.columns)
        return PaneTitle.drawn(text, mark: mark, on: canvas)
    }

    /// The title row's text at `columns`, as `titleRow(on:mark:)` says.
    private func titleText(columns: Int) -> String {
        if let note {
            return TerminalText.fitted(note.text, toCells: columns)
        }
        if waitsForFollow {
            return WindowTitle.row(
                window.title, suffix: WindowPicker.closedSuffix, columns: columns)
        }
        if case .followed(let followNotice, _)? = follow {
            return TerminalText.fitted(followNotice, toCells: columns)
        }

        return WindowTitle.row(
            window.title, extra: extraWindows, control: listedControl ?? window.app.control,
            columns: columns)
    }
}

/// A note on a window's title row, and the hint ticks counted since it was
/// set.
struct TitleNote: Equatable {
    /// What the title row says.
    let text: String

    /// The hint ticks since the note was set.
    var ticks = 0
}

/// A frame handed to the terminal, and where it was placed.
struct SentFrame: Equatable {
    /// The frame.
    let frame: Frame

    /// Where it was placed.
    let placement: Placement

    /// How many tiles it was drawn as, each an image of its pane's band
    /// (`TileGrid`).
    var tileCount: Int {
        TileGrid.tiles(
            frameWidth: Int(frame.width), frameHeight: Int(frame.height), placement: placement
        ).count
    }

    /// This frame, to compare `next` with, if `next` is the same size and
    /// goes in the same place; else nil, and `next` is drawn whole, as its
    /// tiles may cover other cells.
    func base(for next: Frame, at nextPlacement: Placement) -> Frame? {
        guard nextPlacement == placement, next.width == frame.width, next.height == frame.height
        else {
            return nil
        }

        return frame
    }
}
