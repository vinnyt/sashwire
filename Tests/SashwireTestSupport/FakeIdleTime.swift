import SashwireAppCore
import Synchronization

/// An `IdleTimeReading` whose idle time the test sets.
public final class FakeIdleTime: IdleTimeReading {
    private let seconds: Mutex<Double>

    /// A reader that answers `seconds` until the test sets another.
    public init(seconds: Double = 0) {
        self.seconds = Mutex(seconds)
    }

    /// Makes `idleTime()` answer `seconds` from now on.
    public func set(seconds: Double) {
        self.seconds.withLock { $0 = seconds }
    }

    /// The seconds set last.
    public func idleTime() -> Duration {
        .seconds(seconds.withLock { $0 })
    }
}
