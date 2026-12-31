import SashwireCore

/// What the session has set up and learned, whatever its pane shows: the
/// picker or a window. Its steps update it; the cleanup reads it to undo
/// exactly what was set up.
///
/// The session's panes sit in `layout`, and what each shows in `panes`;
/// `shown`, `picker` and `launcher` are the current pane's (see
/// `ShowPane.swift`), the focused one as each event starts. A session
/// starts with one pane, filling the terminal; with splits on, pane keys
/// split and close panes (ShowFlow+Panes).
struct ShowState {
    /// How far setting up got, in order. The cleanup undoes every stage
    /// reached, newest first.
    enum Stage: Int, Comparable {
        /// Nothing changed yet.
        case started

        /// The terminal is in raw mode, and the readers run.
        case rawMode

        /// The session was entered, or entering it was tried.
        case session

        static func < (lhs: Stage, rhs: Stage) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    /// Where the readers post events for the session to handle.
    let inbox: ShowInbox

    /// Sends the session's messages to the app without making it wait.
    let sender: LinkSender

    /// How far setting up got.
    var stage = Stage.started

    /// The tasks that read the terminal's input and the app's messages.
    var readers: [Task<Void, Never>] = []

    /// The task that watches signals.
    var signalWatch: Task<Void, Never>?

    /// Reads what the terminal sends, keys and replies alike, across
    /// reads.
    var parser = TerminalInputParser()

    /// Drops the mouse, and keys but text (and Return and Tab, for the
    /// window only), from the parser's output, from each paste's end until
    /// reads pause (CAS-99).
    var pasteGuard = PasteGuard()

    /// Input that came after the probe's answer in the same read.
    var pendingInput: [TerminalInput] = []

    /// The input modes the probe found; turned on with the session and off
    /// when it is left.
    var modes = InputModes(keyboard: .legacy, mouse: .cells)

    /// How many reads of the terminal the loop has taken.
    var idleToken: UInt64 = 0

    /// Posts `.inputIdle` once the parser has waited for more bytes for
    /// as long as it waits.
    var idleTimer: Task<Void, Never>?

    /// Whether the session saw the terminal's input end or fail: the
    /// cleanup then doesn't wait for the terminal to answer.
    var inputEnded = false

    /// The cell size last measured or reported; 0 × 0 until known.
    var cell = CellSize(width: 0, height: 0)

    /// The terminal's size when it was last drawn in.
    var terminal = TerminalSize(columns: 0, rows: 0, cellWidth: 0, cellHeight: 0)

    /// Where the session's panes are drawn, and which has focus.
    var layout = PaneLayout(pane: ShowPane.firstID)

    /// The session's panes by id, and the one the flow acts on: at first
    /// the only pane, which draws with the lowest image ids, as 1.1 does.
    var panes = PaneSet()

    /// How a pane beside another deletes its images (`ImageDeletes`).
    var deletes = ImageDeletes.chosen

    /// Whether the run has splits, as its environment says
    /// (`SplitsSwitch`): the pane keys act only with `.on`.
    var splits = SplitsSwitch.off

    /// Turns what the terminal sends while the picker is up into picker
    /// commands. The session makes it for the input modes the probe found.
    var keys = PickerKeys(modes: InputModes(keyboard: .legacy, mouse: .cells))

    /// The requests that wait for the app's answer, by id.
    var requests = PickerRequests()

    /// The apps the latest list reply listed, whichever pane asked; nil
    /// until one comes.
    var latestList: [AppEntry]?

    /// How often each pane needs a tick, and which panes each tick is due
    /// for: every `WindowPicker.refreshInterval` while its window list is
    /// up, every `ShownWindow.hintInterval` while it shows a window, every
    /// `WindowFollow.interval` while it waits for the app's new one.
    var schedule = TickSchedule()

    /// Posts `.tick(tickToken)` every `schedule.interval`, the fastest
    /// need of any pane; nil while no pane needs ticks.
    var ticker: Task<Void, Never>?

    /// The running ticker's number: a tick of an earlier one is ignored.
    var tickToken: UInt64 = 0

    /// Whether the key help covers the pane. While it does, what the pane
    /// shows changes underneath without being drawn, until the next key
    /// closes it (`ShowFlow+Help`).
    var helpOpen = false

    /// What the session's pane did since the last timing summary.
    var timings: ShowTimings

    /// When the event being handled happened, a stopwatch reading: for
    /// input, when its terminal read returned; otherwise when the event
    /// reached the inbox, as a frame arrived.
    var eventPostedAt: Duration = .zero

    /// The status questions asked of the terminal, to time round trips.
    var roundTrip = RoundTripProbe()

    /// A session that has set nothing up yet. It sends through `sender`,
    /// and its inbox stamps events with `stopwatch`.
    init(sender: LinkSender, stopwatch: any Stopwatch) {
        self.sender = sender
        inbox = ShowInbox(stopwatch: stopwatch)
        timings = ShowTimings(start: stopwatch.now())
    }
}
