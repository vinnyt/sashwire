import SashwireAppCore
import Synchronization

/// A `LoginItemService` that keeps the item's status in memory and records
/// each call in order. A change it makes moves the status, as macOS would,
/// and it refuses as many changes as a test asks. Nothing reaches macOS.
public final class FakeLoginItemService: LoginItemService {
    /// A call made to the service. Status reads aren't recorded.
    public enum Call: Equatable, Sendable {
        /// `register()`, granted or refused.
        case register

        /// `unregister()`, granted or refused.
        case unregister

        /// `openSystemSettings()`.
        case openSystemSettings
    }

    // The item's status, the calls so far, and how many more changes are
    // refused.
    private struct State {
        var status: LoginItemStatus
        var calls: [Call] = []
        var refusals: Int
    }

    private let state: Mutex<State>

    /// A service whose item reads `status`, refusing its first `refusals`
    /// registers and unregisters, then granting every one.
    public init(_ status: LoginItemStatus, refusing refusals: Int = 0) {
        state = Mutex(State(status: status, refusals: refusals))
    }

    /// Every call so far, in order, refused changes included.
    public var calls: [Call] {
        state.withLock { $0.calls }
    }

    /// The item's status now.
    public func status() -> LoginItemStatus {
        state.withLock { $0.status }
    }

    /// Records the call. While refusals remain, uses one up and returns
    /// false; otherwise the item reads `.enabled`.
    public func register() -> Bool {
        change(.register, to: .enabled)
    }

    /// Records the call. While refusals remain, uses one up and returns
    /// false; otherwise the item reads `.disabled`.
    public func unregister() -> Bool {
        change(.unregister, to: .disabled)
    }

    /// Records the call.
    public func openSystemSettings() {
        state.withLock { $0.calls.append(.openSystemSettings) }
    }

    // Records `call`, then moves the status to `status` unless refused.
    private func change(_ call: Call, to status: LoginItemStatus) -> Bool {
        state.withLock { state in
            state.calls.append(call)
            guard state.refusals == 0 else {
                state.refusals -= 1
                return false
            }

            state.status = status
            return true
        }
    }
}

/// A `LoginItemMemory` kept in memory, starting with nothing offered.
public final class FakeLoginItemMemory: LoginItemMemory {
    private let offered = Mutex(false)

    /// Memory of a first launch: nothing offered yet.
    public init() {}

    /// Whether `markOffered()` was called.
    public func wasOffered() -> Bool {
        offered.withLock { $0 }
    }

    /// Remembers the offer.
    public func markOffered() {
        offered.withLock { $0 = true }
    }
}
