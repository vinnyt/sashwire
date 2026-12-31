import Foundation
import SashwireCore

// The protocols the CLI's logic uses to reach the system. The `sashwire`
// executable adapts them to sockets, processes, the clock and the
// terminal; tests use the fakes in SashwireTestSupport.

/// The CLI's connection to Sashwire.app, as wire messages.
public protocol ServerLink: Sendable {
    /// Sends `message`. Throws when it can't be sent, as when the app has
    /// gone (`EPIPE`, `ENOTCONN`, `ECONNRESET`).
    func send(_ message: Message) async throws

    /// The next message from the app, or nil once it closed the connection
    /// between messages. Throws `WireError` for bytes that break the
    /// protocol, and other errors when reading fails.
    func receive() async throws -> Message?

    /// Closes the connection. A `receive()` waiting on it returns nil or
    /// throws.
    func close() async
}

/// A connection to the program listening on Sashwire's socket, a way to
/// ask the system who is at its end, and who that was as it was made.
public struct ConnectedServer: Sendable {
    /// The connection.
    public let link: any ServerLink

    /// The process at the server's end of `link`.
    public let peer: any ServerPeer

    /// `peer`'s reading as this was made: the listener, or whatever last
    /// used it. nil when it couldn't be read.
    public let connected: ServerReading?

    /// A connection over `link`, whose server's end `peer` reads; it is
    /// read once now. Make it at once after connecting, before any
    /// `await`, so that the reading is the listener's (see `Connector`).
    public init(link: any ServerLink, peer: any ServerPeer) {
        self.link = link
        self.peer = peer
        connected = peer.reading()
    }
}

/// The process at the server's end of a connection, as the system names
/// it when asked: the one that last used that end, by writing, reading or
/// a write that failed. Before the server has written anything, that is
/// the listener; once a message has arrived, whoever wrote it.
public protocol ServerPeer: Sendable {
    /// That process's audit token, user and signature now; nil when they
    /// can't be read, as once the server's end is closed.
    func reading() -> ServerReading?
}

/// Why connecting to Sashwire's socket failed.
public enum ConnectFailure: Error, Equatable, Sendable {
    /// Nothing listens on the socket: Sashwire.app isn't running.
    case notRunning

    /// Connecting failed for another reason.
    case failed
}

/// Connects to Sashwire's socket.
public protocol Transport: Sendable {
    /// A new connection to the socket's listener, with the facts the
    /// system gives about it.
    func connect() async throws(ConnectFailure) -> ConnectedServer
}

/// Runs other programs.
public protocol CommandRunner: Sendable {
    /// Runs `command`, its executable's path then its arguments, waits for
    /// it to exit and returns its exit status. A command that can't be run
    /// returns a non-zero status.
    func run(_ command: [String]) async -> Int32
}

/// Waits.
public protocol Sleeper: Sendable {
    /// Returns after `duration`. Throws `CancellationError` when the task
    /// is cancelled.
    func sleep(for duration: Duration) async throws
}

/// Gives the wait before each pair of status questions the session asks
/// the terminal.
public protocol QuestionLead: Sendable {
    /// The wait before the next pair, from zero to 20 ms, both included.
    func next() -> Duration
}

/// Reads a clock that only goes forward, to time what the session does.
public protocol Stopwatch: Sendable {
    /// The time since a start that stays fixed for the run.
    func now() -> Duration
}

/// Where a session's timing summaries go: numbers only, never keys,
/// titles or pixels.
public protocol TimingLog: Sendable {
    /// Records one period's summary.
    func record(_ summary: TimingSummary)
}

/// A terminal's size in character cells and in pixels.
public struct TerminalWindowSize: Equatable, Sendable {
    /// Rows of character cells.
    public let rows: Int

    /// Columns of character cells.
    public let columns: Int

    /// The text area's width in pixels, or 0 when the terminal doesn't
    /// say.
    public let pixelWidth: Int

    /// The text area's height in pixels, or 0 when the terminal doesn't
    /// say.
    public let pixelHeight: Int

    /// A size of `rows` by `columns` cells covering `pixelWidth` by
    /// `pixelHeight` pixels.
    public init(rows: Int, columns: Int, pixelWidth: Int, pixelHeight: Int) {
        self.rows = rows
        self.columns = columns
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}

/// One read of the terminal's input, and when it returned.
public struct TerminalRead: Equatable, Sendable {
    /// The bytes read.
    public let bytes: Data

    /// The stopwatch's reading as the read returned, which can be well
    /// before the session takes the bytes.
    public let readAt: Duration

    /// `bytes`, read at `readAt`.
    public init(bytes: Data, readAt: Duration) {
        self.bytes = bytes
        self.readAt = readAt
    }
}

/// The terminal the CLI runs in.
public protocol TerminalIO: Sendable {
    /// The terminal's current size. Throws when standard input or output
    /// isn't a terminal.
    func windowSize() throws -> TerminalWindowSize

    /// Turns off echo and line editing, so each key arrives as typed.
    func enterRawMode() throws

    /// Puts back the mode `enterRawMode()` changed.
    func restoreMode()

    /// Writes `bytes` to the terminal.
    func write(_ bytes: Data) async throws

    /// The bytes typed, as they arrive, each read stamped with
    /// `stopwatch`'s reading as the read returned. Ends when the input
    /// ends.
    func input(stampedBy stopwatch: any Stopwatch) -> AsyncThrowingStream<TerminalRead, any Error>

    /// The signals the CLI acts on, as they arrive.
    func signals() -> AsyncStream<TerminalSignal>
}

/// One of the process's standard streams.
public enum StandardStream: Equatable, Sendable {
    /// Standard output.
    case output

    /// Standard error.
    case error
}

/// How writing text to a standard stream went.
public enum OutputDelivery: Equatable, Sendable {
    /// All of it was written, or there was nothing to write.
    case written

    /// Nobody is left to read it: the terminal hung up, or the pipe's
    /// reader closed.
    case readerGone

    /// The stream is non-blocking and wasn't ready for more.
    case notReady

    /// Writing failed otherwise, as on a full disk: the text is incomplete.
    case failed
}

/// The process's standard output and error, which a run's outcome is
/// printed to as the process ends.
public protocol StandardStreams: Sendable {
    /// Writes `text` to `stream`, never stopping the process.
    func write(_ text: String, to stream: StandardStream) async -> OutputDelivery
}

/// Everything a run of the CLI reaches outside itself.
public struct CLIEnvironment: Sendable {
    /// Connects to Sashwire's socket.
    public let transport: any Transport

    /// Runs programs, such as `open` to start Sashwire.app.
    public let runner: any CommandRunner

    /// Waits between attempts.
    public let sleeper: any Sleeper

    /// Times the limit on each answer from Sashwire.app (`AnswerLimit`).
    /// A sleeper of its own, so tests can time that limit apart from the
    /// session's waits.
    public let answerTimer: any Sleeper

    /// Times the waits of the status questions a session asks the
    /// terminal in pairs: before a pair, and between its questions.
    public let questionTimer: any Sleeper

    /// Gives the wait before each pair.
    public let questionLead: any QuestionLead

    /// Times what a session does, for its timing log.
    public let stopwatch: any Stopwatch

    /// Takes a session's timing summaries.
    public let timingLog: any TimingLog

    /// The terminal the CLI runs in.
    public let terminal: any TerminalIO

    /// The `SSH_CONNECTION` variable, if set.
    public let sshConnection: String?

    /// The CLI's own executable path with symlinks resolved, if known.
    public let resolvedExecutable: String?

    /// The user the CLI runs as.
    public let userID: UInt32

    /// Whether the run has splits (`SplitsSwitch`).
    let splits: SplitsSwitch

    /// The environment of one run, with splits off unless `splits` says.
    public init(
        transport: any Transport,
        runner: any CommandRunner,
        sleeper: any Sleeper,
        answerTimer: any Sleeper,
        questionTimer: any Sleeper,
        questionLead: any QuestionLead,
        stopwatch: any Stopwatch,
        timingLog: any TimingLog,
        terminal: any TerminalIO,
        sshConnection: String?,
        resolvedExecutable: String?,
        userID: UInt32,
        splits: SplitsSwitch = .off
    ) {
        self.transport = transport
        self.runner = runner
        self.sleeper = sleeper
        self.answerTimer = answerTimer
        self.questionTimer = questionTimer
        self.questionLead = questionLead
        self.stopwatch = stopwatch
        self.timingLog = timingLog
        self.terminal = terminal
        self.sshConnection = sshConnection
        self.resolvedExecutable = resolvedExecutable
        self.userID = userID
        self.splits = splits
    }
}
