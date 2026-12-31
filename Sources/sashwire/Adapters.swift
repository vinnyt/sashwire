// The production side of SashwireCLI's seams. Each adapter translates
// calls to SashwirePOSIX, SashwireCodeSign and the clock; the decisions
// are in the gated modules, so nothing here needs a test of its own.

import Foundation
import SashwireCLI
import SashwireCodeSign
import SashwireCore
import SashwirePOSIX
import Synchronization
import os

/// Connects to Sashwire's socket.
struct SocketTransport: Transport {
    /// A connection to the listener on `SocketLocation`'s socket, and its
    /// server's end as XNU names it, read as the connection is made.
    /// Nothing listening is `.notRunning`; any other failure is `.failed`.
    func connect() async throws(ConnectFailure) -> ConnectedServer {
        let socket: UnixSocket
        do {
            let path = SocketLocation.socket(home: try SocketLocation.userHome())
            socket = try UnixSocket.connect(to: path)
        } catch ConnectError.notListening {
            throw .notRunning
        } catch {
            throw .failed
        }

        // At once, before any await: ConnectedServer reads the server's
        // end as it is made, and only then is it the listener's (see
        // Connector).
        return ConnectedServer(
            link: SocketLink(socket: MessageSocket(socket)), peer: SocketPeer(socket: socket))
    }
}

/// The process at the server's end of a socket. XNU looks up its audit
/// token when asked, not when connecting (see PeerCredentials).
struct SocketPeer: ServerPeer {
    /// The CLI's end of the connection.
    let socket: UnixSocket

    /// That process's audit token, user, and signature checked against
    /// Sashwire.app's requirement; nil if any can't be read.
    func reading() -> ServerReading? {
        guard let peer = try? socket.peerCredentials(),
            let signature = try? CodeSignature.check(
                auditToken: peer.auditToken.bytes,
                requirement: CodeRequirements.app
            )
        else {
            return nil
        }

        return ServerReading(
            auditToken: peer.auditToken.bytes,
            facts: ServerFacts(uid: peer.uid, signature: signature))
    }
}

/// Wire messages to and from Sashwire.app over its socket.
struct SocketLink: ServerLink {
    /// The connection.
    let socket: MessageSocket

    /// Sends `message`.
    func send(_ message: Message) async throws {
        try await socket.send(message)
    }

    /// The next message, or nil once the app closed the connection.
    func receive() async throws -> Message? {
        try await socket.receive()
    }

    /// Closes the socket.
    func close() async {
        socket.close()
    }
}

/// Runs programs, such as `open`, as `ChildProcess` does: detached from
/// our descriptors and signal state.
struct ProcessRunner: CommandRunner {
    /// `command`'s exit status; non-zero when it can't be run.
    func run(_ command: [String]) async -> Int32 {
        await ChildProcess.run(command)
    }
}

/// Standard output and error, written with `FinalOutput`, which reports a
/// failed write instead of aborting as `FileHandle.write` does.
struct ProcessStreams: StandardStreams {
    /// Writes `text` to `stream`'s descriptor.
    func write(_ text: String, to stream: StandardStream) async -> OutputDelivery {
        switch await FinalOutput.write(text, to: Self.descriptor(of: stream)) {
        case .written:
            .written
        case .readerGone:
            .readerGone
        case .notReady:
            .notReady
        case .failed:
            .failed
        }
    }

    private static func descriptor(of stream: StandardStream) -> Int32 {
        switch stream {
        case .output:
            STDOUT_FILENO
        case .error:
            STDERR_FILENO
        }
    }
}

/// Waits on the system clock.
struct ClockSleeper: Sleeper {
    /// Returns after `duration`; throws `CancellationError` when cancelled.
    func sleep(for duration: Duration) async throws {
        try await Task.sleep(for: duration)
    }
}

/// Reads the continuous clock, which only goes forward, from when it was
/// made.
struct ContinuousStopwatch: Stopwatch {
    private let start = ContinuousClock.now

    /// The time since the stopwatch was made.
    func now() -> Duration {
        start.duration(to: .now)
    }
}

/// Writes timing summaries to the unified log: subsystem
/// `org.vinnyt.sashwire.cli`, category `timings`, at debug level. macOS
/// captures nothing at that level unless debug logging is on for the
/// subsystem, as while `log stream --level debug` runs: the summaries can
/// be watched live, but by default never reach the disk, where they would
/// hint at when someone typed.
struct OSLogTimingLog: TimingLog {
    private static let category = "timings"

    private let logger = Logger(subsystem: CodeRequirements.cliIdentifier, category: category)

    /// Logs `summary.line` as public text: it is numbers and fixed words,
    /// never keys, titles, pixels or a count of inputs or keys.
    func record(_ summary: TimingSummary) {
        logger.debug("\(summary.line, privacy: .public)")
    }
}

/// The terminal on standard input and output.
final class StandardTerminal: TerminalIO {
    private let inputStream = FileDescriptorStream(
        fileDescriptor: STDIN_FILENO,
        ownership: .borrowed
    )
    private let outputStream = FileDescriptorStream(
        fileDescriptor: STDOUT_FILENO,
        ownership: .borrowed
    )

    // The mode to put back, from `enterRawMode()` until `restoreMode()`.
    private let mode = Mutex<RawTerminal?>(nil)

    /// Standard output's size.
    func windowSize() throws -> TerminalWindowSize {
        let size = try WindowSize.read(fileDescriptor: STDOUT_FILENO)
        return TerminalWindowSize(
            rows: size.rows,
            columns: size.columns,
            pixelWidth: size.pixelWidth,
            pixelHeight: size.pixelHeight
        )
    }

    /// Standard input in raw mode, both ends blocking, as
    /// `FileDescriptorStream` needs.
    func enterRawMode() throws {
        let entered = try RawTerminal.enter(input: STDIN_FILENO, output: STDOUT_FILENO)
        mode.withLock { $0 = entered }
    }

    /// Puts back what `enterRawMode()` changed.
    func restoreMode() {
        mode.withLock { $0.take() }?.restore()
    }

    /// Writes `bytes` to standard output.
    func write(_ bytes: Data) async throws {
        try await outputStream.write([bytes])
    }

    /// Standard input's bytes as they arrive, each read stamped as it
    /// returns.
    func input(stampedBy stopwatch: any Stopwatch) -> AsyncThrowingStream<TerminalRead, any Error> {
        inputStream.chunks { TerminalRead(bytes: $0, readAt: stopwatch.now()) }
    }

    /// The signals `SignalStream` watches, as terminal signals. Watching
    /// stops when the stream's consumer stops.
    func signals() -> AsyncStream<TerminalSignal> {
        SignalStream.start(as: Self.terminalSignal(for:))
    }

    private static func terminalSignal(for event: SignalEvent) -> TerminalSignal {
        switch event {
        case .terminate:
            .terminate
        case .windowChanged:
            .resize
        }
    }
}
