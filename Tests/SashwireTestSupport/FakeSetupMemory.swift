import SashwireAppCore
import Synchronization

/// A `SetupMemory` that keeps the record in memory and lists every save.
public final class FakeSetupMemory: SetupMemory {
    private struct State {
        var record: SetupRecord
        var stored: Bool
        var saved: [SetupRecord] = []
    }

    private let state: Mutex<State>

    /// Memory that holds `record`, as an earlier launch saved it, until
    /// the first save. Without one, nothing was ever saved, and it loads
    /// `SetupRecord.fresh`.
    public init(_ record: SetupRecord? = nil) {
        state = Mutex(State(record: record ?? .fresh, stored: record != nil))
    }

    /// Every record saved, in order.
    public var saved: [SetupRecord] {
        state.withLock { $0.saved }
    }

    /// The record last saved, else the one given at init.
    public func load() -> SetupRecord {
        state.withLock { $0.record }
    }

    /// Keeps `record` and lists the save.
    public func save(_ record: SetupRecord) {
        state.withLock { state in
            state.record = record
            state.stored = true
            state.saved.append(record)
        }
    }

    /// Whether a record was given at init or saved since.
    public func wasSaved() -> Bool {
        state.withLock { $0.stored }
    }
}
