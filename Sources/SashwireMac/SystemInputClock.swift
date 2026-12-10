import SashwireAppCore

/// Tells the time on the continuous clock.
public struct SystemInputClock: InputClock {
    /// A clock reading the continuous clock.
    public init() {}

    /// The continuous clock's time now.
    public func now() -> ContinuousClock.Instant {
        ContinuousClock.now
    }
}
