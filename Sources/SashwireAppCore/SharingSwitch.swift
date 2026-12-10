import SashwireCore
import Synchronization

/// The "Allow remote viewing" switch, which sessions read for each
/// request. It is read from the store once, when made at launch, and kept
/// in memory: only `set(_:)`, from the menu, changes it. A change written
/// to the store behind its back, such as from an SSH shell, waits for the
/// next launch. Turning it off also stops every share.
public final class SharingSwitch: SharingSettings {
    private let store: any SharingSettingsStore
    private let registry: ShareRegistry
    private let current: Mutex<RemoteViewing>

    /// A switch read from `store` now, which stores each change there and
    /// stops `registry`'s shares when turned off.
    public init(store: any SharingSettingsStore, registry: ShareRegistry) {
        self.store = store
        self.registry = registry
        current = Mutex(store.remoteViewing())
    }

    /// The switch now.
    public func remoteViewing() -> RemoteViewing {
        current.withLock { $0 }
    }

    /// Makes the switch `value`, so every request from now on reads it,
    /// and stores it for the next launch. Turning the switch off then
    /// stops every share, and each CLI is told with the remote viewing
    /// reply; a show still starting checks the switch again once its share
    /// is installed.
    ///
    /// Returns when every listed share has been stopped or handed its
    /// stop: one not yet installed stops, and its CLI is told, once it
    /// starts. A CLI that stopped reading can hold it up, so callers on
    /// the main actor run this in a `Task` rather than wait.
    public func set(_ value: RemoteViewing) async {
        // Memory and the store change under one lock, so two sets at once
        // can't leave them apart: off in memory and on for the next launch.
        current.withLock { viewing in
            viewing = value
            store.setRemoteViewing(value)
        }
        guard value == .disallowed else {
            return
        }

        await registry.stopAll(.remoteViewingOff)
    }
}

extension RemoteViewing {
    /// The switch from the value stored for it, as the store read it.
    /// Nothing stored is on, so a fresh install works. A Bool is the
    /// switch, and so is the number 0 or 1, which Swift reads as a Bool:
    /// `true` or 1 is on, `false` or 0 off. The menu only ever stores a
    /// Bool, so any other value was written behind its back and is off.
    public init(stored value: Any?) {
        guard let value else {
            self = .allowed
            return
        }

        self = value as? Bool == true ? .allowed : .disallowed
    }
}
