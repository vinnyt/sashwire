import Synchronization

/// When an update's install runs.
public enum InstallTiming: Equatable, Sendable {
    /// No CLI was connected: the install ran at once.
    case now

    /// A CLI is connected: the install runs once none is.
    case waiting
}

/// Decides when a downloaded update may install: only while no CLI is
/// connected, since installing relaunches the app and would cut off
/// anyone using it, in the picker or not.
///
/// An install asked for while a CLI is connected waits for the count of
/// connected CLIs to reach zero, then runs once. Only the newest waiting
/// install runs. Actions run outside the gate's lock, on the thread that
/// asked for the install or reported the count, so they may call back
/// into the gate. Safe to call from any thread, the main one included.
public final class UpdateGate: Sendable {
    private struct State {
        var connected = 0
        var waiting: (@Sendable () -> Void)?
    }

    private let state = Mutex(State())

    /// A gate with no CLI connected.
    public init() {}

    /// Records that `count` CLIs are connected now. At zero, runs the
    /// waiting install, if any.
    public func sessionsChanged(to count: Int) {
        let ready = state.withLock { state -> (@Sendable () -> Void)? in
            state.connected = count
            guard count == 0 else {
                return nil
            }

            defer { state.waiting = nil }
            return state.waiting
        }
        ready?()
    }

    /// Runs `action` now if no CLI is connected; otherwise keeps it, in
    /// place of any install already waiting, until none is.
    public func install(_ action: @escaping @Sendable () -> Void) -> InstallTiming {
        let timing = state.withLock { state in
            guard state.connected == 0 else {
                state.waiting = action
                return InstallTiming.waiting
            }

            return InstallTiming.now
        }
        if timing == .now {
            action()
        }
        return timing
    }

    /// Whether no CLI is connected.
    public func isIdle() -> Bool {
        state.withLock { $0.connected == 0 }
    }
}
