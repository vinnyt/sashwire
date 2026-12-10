import SashwireAppCore
import Synchronization

/// An `UpdateReminderMemory` that keeps the put-off record in memory.
public final class FakeUpdateReminderMemory: UpdateReminderMemory {
    private let record: Mutex<PutOffUpdate?>

    /// Memory that holds `putOff`, as an earlier launch left it; nil when
    /// nothing was put off.
    public init(putOff: PutOffUpdate? = nil) {
        record = Mutex(putOff)
    }

    /// The record last remembered, else the one given at init.
    public func putOff() -> PutOffUpdate? {
        record.withLock { $0 }
    }

    /// Keeps `putOff`; nil clears the record.
    public func remember(_ putOff: PutOffUpdate?) {
        record.withLock { $0 = putOff }
    }
}
