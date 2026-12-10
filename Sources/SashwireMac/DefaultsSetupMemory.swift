import Foundation
import SashwireAppCore

/// Keeps setup's record in Sashwire.app's defaults
/// (`org.vinnyt.sashwire`), under `SetupDeferredSteps`, `SetupProgress`
/// and `SetupAwaitingGrants`.
public struct DefaultsSetupMemory: SetupMemory {
    private static let deferredKey = "SetupDeferredSteps"
    private static let progressKey = "SetupProgress"
    private static let awaitingKey = "SetupAwaitingGrants"

    /// A memory that reads and writes the standard defaults each time.
    public init() {}

    /// The record as stored;
    /// `SetupRecord(storedDeferred:storedProgress:storedAwaiting:)` reads
    /// missing or unknown values.
    public func load() -> SetupRecord {
        let defaults = UserDefaults.standard
        return SetupRecord(
            storedDeferred: defaults.stringArray(forKey: Self.deferredKey) ?? [],
            storedProgress: defaults.string(forKey: Self.progressKey),
            storedAwaiting: defaults.stringArray(forKey: Self.awaitingKey) ?? [])
    }

    /// Whether any of the record's keys is stored, as 0.1.0 and later
    /// store them.
    public func wasSaved() -> Bool {
        let defaults = UserDefaults.standard
        return [Self.deferredKey, Self.progressKey, Self.awaitingKey].contains { key in
            defaults.object(forKey: key) != nil
        }
    }

    /// Stores `record`'s put-off steps, progress and awaited grants by
    /// name.
    public func save(_ record: SetupRecord) {
        let defaults = UserDefaults.standard
        defaults.set(record.storedDeferred, forKey: Self.deferredKey)
        defaults.set(record.storedProgress, forKey: Self.progressKey)
        defaults.set(record.storedAwaiting, forKey: Self.awaitingKey)
    }
}
