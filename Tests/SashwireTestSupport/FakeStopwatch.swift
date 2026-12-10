import SashwireCLI
import Synchronization

/// The CLI's `Stopwatch` fake: it reads `.zero` until a test moves it on
/// with `advance(by:)`, and never moves by itself.
public final class FakeStopwatch: Stopwatch {
    private let elapsed = Mutex(Duration.zero)

    /// A stopwatch reading `.zero`.
    public init() {}

    /// The time the test has moved it on by.
    public func now() -> Duration {
        elapsed.withLock { $0 }
    }

    /// Moves the reading on by `duration`.
    public func advance(by duration: Duration) {
        elapsed.withLock { $0 += duration }
    }
}
