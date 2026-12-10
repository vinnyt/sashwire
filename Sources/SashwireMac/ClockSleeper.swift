import SashwireAppCore

/// Waits between polls on the continuous clock.
public struct ClockSleeper: PollSleeper {
    private let clock = ContinuousClock()

    /// A sleeper on the continuous clock.
    public init() {}

    /// Returns after `duration`; throws `CancellationError` when the task
    /// is cancelled first.
    public func sleep(for duration: Duration) async throws {
        try await clock.sleep(for: duration)
    }
}
