import SashwireCore

/// What the session has set up and learned, whatever its pane shows: the
/// picker or a window. Its steps update it; the cleanup reads it to undo
/// exactly what was set up.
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

    /// The window the pane shows; nil while it shows none. The session
    /// sets it once the app is asked to share the window and drops it when
    /// the pane goes back to the picker; the cleanup hides one still set.
    var shown: ShownWindow?

    /// The window picker: the windows listed, the filter and the
    /// selection. The pane shows it while no window is shown.
    var picker = WindowPicker()

    /// Turns what the terminal sends while the picker is up into picker
    /// commands. The session makes it for the input modes the probe found.
    var keys = PickerKeys(modes: InputModes(keyboard: .legacy, mouse: .cells))

    /// The launch list, while the pane shows it in place of the window
    /// list; nil otherwise. A fresh one each time Launch… is chosen.
    var launcher: LaunchPicker?

    /// The requests that wait for the app's answer, and what the session
    /// holds back while a launch waits.
    var requests = PickerRequests()

    /// Posts `.tick(tickToken)` every `WindowPicker.refreshInterval` while
    /// the window list is up, and every `ShownWindow.hintInterval` while a
    /// window is shown; nil while none runs.
    var ticker: Task<Void, Never>?

    /// The running ticker's number: a tick of an earlier one is ignored.
    var tickToken: UInt64 = 0

    /// Whether the key help covers the pane. While it does, what the pane
    /// shows changes underneath without being drawn, until the next key
    /// closes it (`ShowFlow+Help`).
    var helpOpen = false

    /// What the session's pane did since the last timing summary.
    var timings: ShowTimings

    /// When the event being handled reached the inbox, a stopwatch
    /// reading: when a key was read, or a frame arrived.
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
