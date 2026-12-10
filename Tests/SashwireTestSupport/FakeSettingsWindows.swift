import SashwireAppCore
import Synchronization

/// A `SettingsWindowFinding` whose answer a test sets, as when System
/// Settings opens or closes.
public final class FakeSettingsWindows: SettingsWindowFinding {
    private let window: Mutex<SettingsWindow>

    /// Answers `window` until a test sets another.
    public init(_ window: SettingsWindow = .closed) {
        self.window = Mutex(window)
    }

    /// Answers `window` from now on.
    public func set(_ window: SettingsWindow) {
        self.window.withLock { $0 = window }
    }

    /// The answer as set.
    public func settingsWindow() -> SettingsWindow {
        window.withLock { $0 }
    }
}
