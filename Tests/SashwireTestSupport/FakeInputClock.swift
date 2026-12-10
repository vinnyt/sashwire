import SashwireAppCore
import Synchronization

/// An `InputClock` that moves only when a test advances it.
public final class FakeInputClock: InputClock {
    private let instant = Mutex(ContinuousClock.now)

    /// A clock stopped at the moment it is made.
    public init() {}

    /// The clock's time.
    public func now() -> ContinuousClock.Instant {
        instant.withLock { $0 }
    }

    /// Moves the clock on by `duration`.
    public func advance(by duration: Duration) {
        instant.withLock { $0 += duration }
    }
}
