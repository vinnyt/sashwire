import SashwireAppCore

/// A `BackgroundUpdateChecking` that counts the checks asked of it. The
/// test sets whether checks are available.
@MainActor
public final class FakeUpdateChecks: BackgroundUpdateChecking {
    /// What `isAvailable` answers; the test may change it at any time.
    public var isAvailable: Bool

    /// How many background checks were asked for.
    public private(set) var checkCount = 0

    /// An updater whose checks are available as `isAvailable` says.
    public init(isAvailable: Bool) {
        self.isAvailable = isAvailable
    }

    /// Counts the check.
    public func checkInBackground() {
        checkCount += 1
    }
}
