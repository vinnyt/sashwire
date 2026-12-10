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

    /// The Accessibility permission as set.
    public func accessibility() -> Permission {
        readings.withLock { $0.accessibility }
    }
}
