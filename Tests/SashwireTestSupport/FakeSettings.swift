import SashwireAppCore
import SashwireCore
import Synchronization

/// An "Allow remote viewing" switch a test sets. As `SharingSettings`, a
/// session reads it, and setting it is the owner flipping the menu's
/// switch while Sashwire.app runs. As a `SharingSettingsStore` under a
/// `SharingSwitch`, setting it is a change to the stored value behind the
/// app's back. It records each value stored through it.
public final class FakeSettings: SharingSettings, SharingSettingsStore {
    private let setting: Mutex<RemoteViewing>
    private let stores = Mutex<[RemoteViewing]>([])

    /// The switch is `setting` until a test sets it.
    public init(remoteViewing setting: RemoteViewing = .allowed) {
        self.setting = Mutex(setting)
    }

    /// Every value `setRemoteViewing(_:)` stored, in order.
    public var stored: [RemoteViewing] {
        stores.withLock { $0 }
    }

    /// Makes the switch read `setting` from now on, without recording a
    /// store.
    public func set(_ setting: RemoteViewing) {
        self.setting.withLock { $0 = setting }
    }

    /// The setting as set.
    public func remoteViewing() -> RemoteViewing {
        setting.withLock { $0 }
    }

    /// Records `value`, then makes the switch read it from now on.
    public func setRemoteViewing(_ value: RemoteViewing) {
        stores.withLock { $0.append(value) }
        set(value)
    }
}
