import SashwireAppCore
import Synchronization

/// A `PollSleeper` that never reads a clock. It records every duration it
/// is asked to sleep for.
///
/// After `limit` sleeps the next one throws `CancellationError`, so a
/// tracker that never ends stops rather than spinning a CPU until the
/// test's time limit.
public final class FakePollSleeper: PollSleeper {
    /// How each sleep ends.
    public enum Mode: Sendable {
        /// Returns at once, unless the task is cancelled.
        case immediate

        /// Waits until the task is cancelled, then throws
        /// `CancellationError`.
        case never

        /// Throws `Failure` at once.
        case failing

        /// Waits at `gate`, then returns. The gate decides what cancelling
        /// a waiting sleep does.
        case held(Gate)

        /// Waits until `advance()`, or until the task is cancelled, then
        /// throws `CancellationError`, counted as `.never` counts it. An
        /// `advance()` while no sleep waits lets the next sleep return at
        /// once.
        case stepped
    }

    /// The error a `.failing` sleeper throws.
    public struct Failure: Error {}

    /// Sleeps allowed by default: far more than any test's script.
    public static let defaultLimit = 100

    // A sleep waiting for `advance()`: its number, and what wakes it.
    private struct Parked {
        let number: Int
        let wake: AsyncStream<Void>.Continuation
    }

    // How a `.stepped` sleeper stands.
    private struct Steps {
        var advances = 0
        var unusedAdvances = 0
        var parkedCount = 0
        var parked: Parked?
    }

    private let mode: Mode
    private let limit: Int
    private let held: Duration?
    private let clock: FakeInputClock?
    private let durations = Mutex<[Duration]>([])
    private let cancellations = WaitableList<Void>()
    private let steps = Mutex(Steps())

    // For each sleep that waited, how many `advance()` calls came before.
    private let parks = WaitableList<Int>()

    /// A sleeper whose sleeps end as `mode` says, until `limit` of them.
    /// Sleeps for `held` go as `.never` says, whatever `mode`: a long wait,
    /// such as a launch's open limit, then ends only when cancelled while
    /// shorter sleeps return, fail or step. Each sleep that returns moves
    /// `clock`, if given, on by its duration.
    public init(
        _ mode: Mode, limit: Int = defaultLimit, holding held: Duration? = nil,
        advancing clock: FakeInputClock? = nil
    ) {
        self.mode = mode
        self.limit = limit
        self.held = held
        self.clock = clock
    }

    /// Every duration asked for, in order, including one refused for
    /// being over the limit.
    public var recorded: [Duration] {
        durations.withLock { $0 }
    }

    /// How many `.never` or `.stepped` sleeps ended because their task
    /// was cancelled.
    public var cancelledCount: Int {
        cancellations.elements.count
    }

    /// Returns once `count` `.never` or `.stepped` sleeps were cancelled,
    /// or the task is cancelled.
    public func waitForCancellations(_ count: Int) async {
        await cancellations.wait(forCount: count)
    }

    /// Records `duration`, then returns, waits or throws as the mode says.
    /// Throws `CancellationError` when the task is cancelled or the limit
    /// is used up.
    public func sleep(for duration: Duration) async throws {
        let count = durations.withLock { durations in
            durations.append(duration)
            return durations.count
        }
        guard count <= limit else {
            throw CancellationError()
        }

        switch duration == held ? .never : mode {
        case .immediate:
            try Task.checkCancellation()
        case .never:
            await Self.untilCancelled()
            cancellations.append(())
            throw CancellationError()
        case .failing:
            throw Failure()
        case .held(let gate):
            await gate.pass()
        case .stepped:
            try await waitForAdvance()
        }
        clock?.advance(by: duration)
    }

    /// Lets the sleep waiting now return, or the next one if none waits.
    public func advance() {
        let wake = steps.withLock { steps in
            steps.advances += 1
            guard let parked = steps.parked else {
                steps.unusedAdvances += 1
                return nil as AsyncStream<Void>.Continuation?
            }

            steps.parked = nil
            return parked.wake
        }
        wake?.finish()
    }

    /// Returns once a sleep waits that started after every `advance()`
    /// so far was used, or the task is cancelled: whoever sleeps has done
    /// all it does between two sleeps.
    public func waitForPark() async {
        let advances = steps.withLock { $0.advances }
        await parks.wait { $0.contains(advances) }
    }

    /// Returns once `count` sleeps have waited for `advance()` in all, or
    /// the task is cancelled.
    public func waitForParks(_ count: Int) async {
        await parks.wait(forCount: count)
    }

    // A `.stepped` sleep: returns on an unused or later `advance()`; throws
    // `CancellationError`, and counts it, if the task is cancelled first.
    private func waitForAdvance() async throws {
        let (wake, continuation) = AsyncStream<Void>.makeStream()
        let parking = steps.withLock { steps -> (number: Int, advances: Int)? in
            guard steps.unusedAdvances == 0 else {
                steps.unusedAdvances -= 1
                return nil
            }

            steps.parkedCount += 1
            steps.parked = Parked(number: steps.parkedCount, wake: continuation)
            return (steps.parkedCount, steps.advances)
        }
        guard let parking else {
            return
        }

        parks.append(parking.advances)
        for await _ in wake {}

        // Still parked: cancellation, not `advance()`, ended the wait.
        let cancelled = steps.withLock { steps in
            guard steps.parked?.number == parking.number else {
                return false
            }

            steps.parked = nil
            return true
        }
        if cancelled {
            cancellations.append(())
            throw CancellationError()
        }
    }

    // Returns once the task is cancelled. Nothing yields to or finishes
    // the stream, and iterating an `AsyncStream` ends when the iterating
    // task is cancelled.
    private static func untilCancelled() async {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        for await _ in stream {}
        continuation.finish()
    }
}
