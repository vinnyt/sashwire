import SashwireAppCore
import SashwireCore
import Synchronization

/// A `PermissionReading` whose permissions a test sets, as when the owner
/// turns one on in System Settings while Sashwire.app runs.
public final class FakePermissions: PermissionReading {
    // The permissions as they are now.
    private struct Readings {
        var screenRecording: Permission
        var accessibility: Permission

        // The bundle IDs of the apps the person chose; nil for every app.
        var chosen: Set<String>?
    }

    private let readings: Mutex<Readings>

    /// Screen Recording is `screenRecording` and Accessibility is
    /// `accessibility` until a test sets them.
    public init(screenRecording: Permission = .granted, accessibility: Permission = .granted) {
        readings = Mutex(Readings(screenRecording: screenRecording, accessibility: accessibility))
    }

    /// Makes `kind` read `permission` from now on.
    public func set(_ kind: PermissionKind, _ permission: Permission) {
        readings.withLock { state in
            switch kind {
            case .screenRecording:
                state.screenRecording = permission
            case .accessibility:
                state.accessibility = permission
            }
        }
    }

    /// The Screen Recording permission as set.
    public func screenRecording() -> Permission {
        readings.withLock { $0.screenRecording }
    }

    /// Lets Sashwire control only the apps `bundleIDs`, from now on.
    public func choose(_ bundleIDs: Set<String>) {
        readings.withLock { $0.chosen = bundleIDs }
    }

    /// Lets Sashwire control every app, from now on.
    public func chooseEveryApp() {
        readings.withLock { state in
            state.accessibility = .granted
            state.chosen = nil
        }
    }

    /// No app while Accessibility is denied, else those chosen, or every
    /// app.
    public func reach() -> ControlReach {
        readings.withLock { state in
            guard state.accessibility == .granted else {
                return .noApps
            }
            return state.chosen == nil ? .everyApp : .chosenApps
        }
    }

    /// Whether `bundleID` is within `reach()`.
    public func control(of bundleID: String) -> Permission {
        readings.withLock { state in
            let isChosen = state.chosen?.contains(bundleID) ?? true
            return state.accessibility == .granted && isChosen ? .granted : .denied
        }
    }
}
