import Synchronization

/// How many CLIs are connected to the app server: each counts from the
/// moment it is accepted until its session ends, including while its
/// peer is checked.
///
/// `onChange` gets the new count on every change, in the order the
/// changes happened. It runs while the count is held, so a later change
/// waits for it; it must not call back into the activity.
public final class SessionActivity: Sendable {
    private let connected = Mutex(0)
    private let onChange: @Sendable (Int) -> Void

    /// An activity, starting at no CLIs, that reports each new count to
    /// `onChange`.
    public init(onChange: @escaping @Sendable (Int) -> Void) {
        self.onChange = onChange
    }

    /// How many CLIs are connected now.
    public func count() -> Int {
        connected.withLock { $0 }
    }

    // A CLI was accepted.
    func enter() {
        change(by: 1)
    }

    // A CLI's session ended.
    func leave() {
        change(by: -1)
    }

    // Reporting under the lock keeps the reports in order: a count of 0
    // never arrives after the 1 that followed it.
    private func change(by delta: Int) {
        connected.withLock { count in
            count += delta
            onChange(count)
        }
    }
}
