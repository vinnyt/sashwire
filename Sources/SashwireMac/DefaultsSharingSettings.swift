import Foundation
import SashwireAppCore
import SashwireCore

/// Keeps the "Allow remote viewing" switch in Sashwire.app's defaults
/// (`org.vinnyt.sashwire`), under `allowRemoteViewing`, across launches.
/// `SharingSwitch` reads it once, at launch. How a stored value reads is
/// `RemoteViewing(stored:)`'s rule.
public struct DefaultsSharingSettings: SharingSettingsStore {
    private static let allowKey = "allowRemoteViewing"

    /// Settings that read and write the standard defaults each time.
    public init() {}

    /// The switch as `RemoteViewing(stored:)` reads the stored value.
    public func remoteViewing() -> RemoteViewing {
        RemoteViewing(stored: UserDefaults.standard.object(forKey: Self.allowKey))
    }

    /// Stores `value` as a Bool: true for `.allowed`.
    public func setRemoteViewing(_ value: RemoteViewing) {
        UserDefaults.standard.set(value == .allowed, forKey: Self.allowKey)
    }
}
