import Foundation
import SashwireCLI
import SashwirePOSIX
import Synchronization

/// A `TerminalIO` with a scripted size and failures, whose input and
/// signals a test sends. It records every write and mode change, and can
/// hold writes so a test can act while one is under way.
public final class FakeTerminal: TerminalIO {
    /// The error a failing size read, mode change or input throws.
    public struct Failure: Error, Equatable {
        /// The failure.
        public init() {}
    }

    /// What `windowSize()` answers.
    public enum Size: Sendable {
        /// This size.
        case size(TerminalWindowSize)

        /// Standard input or output isn't a terminal: it throws `Failure`.
        case notATerminal
    }

    /// Whether a call works or throws `Failure`.
    public enum Outcome: Sendable {
        /// It works.
        case succeeds

        /// It throws `Failure`.
        case fails
    }

    /// A call made to the terminal, other than a write.
    public enum Call: Equatable, Sendable {
        /// `windowSize()`.
        case windowSize

        /// `enterRawMode()`.
        case enterRawMode

        /// `restoreMode()`.
        case restoreMode

        /// `input(stampedBy:)`.
        case input

        /// `signals()`.
        case signals
    }

    /// What writes do.
    public enum Writing: Sendable {
        /// Every write succeeds.
        case succeeds

        /// The first `count` writes succeed; later ones throw `EIO`, as
        /// once the SSH connection is gone.
        case failsAfter(Int)

        /// The first `count` writes go through at once; later ones wait
        /// until `releaseWrites()`.
        case heldAfter(Int)
    }

    private struct State {
        var size: Size
        var rawModeCount = 0
        var restoreCount = 0
        var attemptCount = 0
        var typedCount = 0
        var typedBeforeRestore: Int?

        // The stopwatch `input(stampedBy:)` was last given.
        var stopwatch: (any Stopwatch)?
    }

    private let rawMode: Outcome
    private let writing: Writing
    private let state: Mutex<State>
    private let writeGate = Gate(.held)
    private let attempts = WaitableList<Data>()
    private let writes = WaitableList<Data>()

    // How many writes had succeeded each time the signal stream ended.
    private let signalStops = WaitableList<Int>()

    // Every call other than a write, in order.
    private let journal = WaitableList<Call>()
    private let inputStream: AsyncThrowingStream<TerminalRead, any Error>
    private let inputFeed: AsyncThrowingStream<TerminalRead, any Error>.Continuation
    private let signalStream: AsyncStream<TerminalSignal>
    private let signalFeed: AsyncStream<TerminalSignal>.Continuation

    /// A terminal of `size` whose raw mode and writes do as `rawMode` and
    /// `writing` say.
    public init(_ size: Size, rawMode: Outcome = .succeeds, writing: Writing = .succeeds) {
        self.rawMode = rawMode
        self.writing = writing
        state = Mutex(State(size: size))
        (inputStream, inputFeed) = AsyncThrowingStream.makeStream()
        (signalStream, signalFeed) = AsyncStream.makeStream()

        // The signal stream ends when its consumer stops watching (or the
        // test ends it): note how many writes had succeeded by then.
        let writes = writes
        let signalStops = signalStops
        signalFeed.onTermination = { _ in
            signalStops.append(writes.elements.count)
        }
    }

    /// The bytes written successfully, one element per write, in order.
    public var written: [Data] {
        writes.elements
    }

    /// How many writes have started, including ones held or failed.
    public var writeAttempts: Int {
        state.withLock { $0.attemptCount }
    }

    /// How many times `enterRawMode()` was called.
    public var rawModeCount: Int {
        state.withLock { $0.rawModeCount }
    }

    /// How many times `restoreMode()` was called.
    public var restoreCount: Int {
        state.withLock { $0.restoreCount }
    }

    /// How many times the person had typed when the mode was first
    /// restored, or nil while it hasn't been.
    public var typedBeforeRestore: Int? {
        state.withLock { $0.typedBeforeRestore }
    }

    /// How many writes had succeeded when the signal stream ended, or nil
    /// while it hasn't.
    public var writesBeforeSignalsStopped: Int? {
        signalStops.elements.first
    }

    /// Every call other than a write, in the order made.
    public var calls: [Call] {
        journal.elements
    }

    /// The person types `text`, read as of the stopwatch last passed to
    /// `input(stampedBy:)`, or `.zero` before that.
    public func type(_ text: String) {
        let stopwatch = state.withLock { $0.stopwatch }
        type(text, readAt: stopwatch?.now() ?? .zero)
    }

    /// The person types `text`, read as of `readAt`.
    public func type(_ text: String, readAt: Duration) {
        state.withLock { $0.typedCount += 1 }
        inputFeed.yield(TerminalRead(bytes: Data(text.utf8), readAt: readAt))
    }

    /// The terminal's input ends, as when the SSH connection closes.
    public func endInput() {
        inputFeed.finish()
    }

    /// Reading the terminal's input fails with `Failure`.
    public func failInput() {
        inputFeed.finish(throwing: Failure())
    }

    /// The process receives `signal`.
    public func raise(_ signal: TerminalSignal) {
        signalFeed.yield(signal)
    }

    /// No more signals will come: the signal stream ends.
    public func endSignals() {
        signalFeed.finish()
    }

    /// The terminal becomes `size`, then the process receives `.resize`.
    public func resize(to size: Size) {
        state.withLock { $0.size = size }
        raise(.resize)
    }

    /// Lets held writes, and every later write, go through.
    public func releaseWrites() {
        writeGate.release()
    }

    /// Lets one held write go through, the oldest, or else the next one
    /// held; later ones are still held.
    public func releaseNextWrite() {
        writeGate.releaseOne()
    }

    /// Returns once `count` writes have succeeded, or the task is
    /// cancelled.
    public func waitForWrites(_ count: Int) async {
        await writes.wait(forCount: count)
    }

    /// Returns once a write that `matches` has succeeded, or the task is
    /// cancelled.
    public func waitForWrite(where matches: @escaping @Sendable (Data) -> Bool) async {
        await writes.wait { $0.contains(where: matches) }
    }

    /// Returns once `count` writes have started, including ones held or
    /// failed, or the task is cancelled.
    public func waitForWriteAttempts(_ count: Int) async {
        await attempts.wait(forCount: count)
    }

    /// The scripted size, or `Failure` when this isn't a terminal.
    public func windowSize() throws -> TerminalWindowSize {
        journal.append(.windowSize)
        switch state.withLock({ $0.size }) {
        case .size(let current):
            return current
        case .notATerminal:
            throw Failure()
        }
    }

    /// Counts the call; throws `Failure` if raw mode fails.
    public func enterRawMode() throws {
        journal.append(.enterRawMode)
        state.withLock { $0.rawModeCount += 1 }
        guard rawMode == .succeeds else {
            throw Failure()
        }
    }

    /// Counts the call, noting how many times the person had typed by the
    /// first one.
    public func restoreMode() {
        journal.append(.restoreMode)
        state.withLock { state in
            state.restoreCount += 1
            if state.typedBeforeRestore == nil {
                state.typedBeforeRestore = state.typedCount
            }
        }
    }

    /// Records `bytes`, after waiting while writes are held; throws
    /// `SystemError` `EIO` once writes fail.
    public func write(_ bytes: Data) async throws {
        let attempt = state.withLock { state in
            state.attemptCount += 1
            return state.attemptCount
        }
        attempts.append(bytes)

        switch writing {
        case .succeeds:
            break
        case .failsAfter(let count) where attempt > count:
            throw SystemError(call: "write", code: EIO)
        case .failsAfter:
            break
        case .heldAfter(let count) where attempt > count:
            await writeGate.pass()
        case .heldAfter:
            break
        }

        writes.append(bytes)
    }

    /// The one stream of typed input. There is a single consumer. Notes
    /// `stopwatch` for `type(_:)` to stamp with.
    public func input(stampedBy stopwatch: any Stopwatch) -> AsyncThrowingStream<
        TerminalRead, any Error
    > {
        state.withLock { $0.stopwatch = stopwatch }
        journal.append(.input)
        return inputStream
    }

    /// The one stream of signals. There is a single consumer.
    public func signals() -> AsyncStream<TerminalSignal> {
        journal.append(.signals)
        return signalStream
    }
}
