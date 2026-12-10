import Foundation
import SashwireAppCore

/// Keeps the update put off last in Sashwire.app's defaults
/// (`org.vinnyt.sashwire`), under `updatePutOffVersion` and
/// `updatePutOffDate`.
public struct DefaultsUpdateReminderMemory: UpdateReminderMemory {
    private static let versionKey = "updatePutOffVersion"
    private static let dateKey = "updatePutOffDate"

    /// A memory that reads and writes the standard defaults each time.
    public init() {}

    /// The stored update; nil unless both its version and its date are
    /// stored.
    public func putOff() -> PutOffUpdate? {
        let defaults = UserDefaults.standard
        guard let version = defaults.string(forKey: Self.versionKey),
            let date = defaults.object(forKey: Self.dateKey) as? Date
        else {
            return nil
        }

        return PutOffUpdate(version: version, date: date)
    }

    /// Stores `putOff`'s version and date; nil removes both.
    public func remember(_ putOff: PutOffUpdate?) {
        let defaults = UserDefaults.standard
        guard let putOff else {
            defaults.removeObject(forKey: Self.versionKey)
            defaults.removeObject(forKey: Self.dateKey)
            return
        }

        defaults.set(putOff.version, forKey: Self.versionKey)
        defaults.set(putOff.date, forKey: Self.dateKey)
    }
}
