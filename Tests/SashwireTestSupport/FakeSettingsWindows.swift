import SashwireAppCore
import SashwireCore
import Synchronization

/// A `SettingsWindowFinding` whose answers a test sets, as when System
/// Settings or macOS's permission alert opens or closes.
public final class FakeSettingsWindows: SettingsWindowFinding {
    private let window: Mutex<SettingsWindow>
    private let alerts = Mutex<[Rect]>([])

    /// Answers `window` until a test sets another.
    public init(_ window: SettingsWindow = .closed) {
        self.window = Mutex(window)
    }

    /// Answers `window` from now on.
    public func set(_ window: SettingsWindow) {
        self.window.withLock { $0 = window }
    }

    /// Shows `alerts`, in window-list space, from now on.
    public func setAlerts(_ alerts: [Rect]) {
        self.alerts.withLock { $0 = alerts }
    }

    /// The alerts as set; none until then.
    public func permissionAlerts() -> [Rect] {
        alerts.withLock { $0 }
    }

    /// The answer as set.
    public func settingsWindow() -> SettingsWindow {
        window.withLock { $0 }
    }
}
