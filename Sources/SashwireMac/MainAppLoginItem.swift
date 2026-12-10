import SashwireAppCore
import ServiceManagement

/// Sashwire.app's own login item, `SMAppService.mainApp`: once registered,
/// macOS opens the app at login. Each call asks the service afresh.
public struct MainAppLoginItem: LoginItemService {
    /// The running app's login item.
    public init() {}

    /// The service's status. A status macOS adds later reads as
    /// unavailable.
    public func status() -> LoginItemStatus {
        switch SMAppService.mainApp.status {
        case .enabled:
            return .enabled
        case .notRegistered:
            return .disabled
        case .requiresApproval:
            return .requiresApproval
        case .notFound:
            return .unavailable
        @unknown default:
            return .unavailable
        }
    }

    /// Registers the app. False when the service threw.
    public func register() -> Bool {
        do {
            try SMAppService.mainApp.register()
            return true
        } catch {
            return false
        }
    }

    /// Unregisters the app; it keeps running. False when the service
    /// threw.
    public func unregister() -> Bool {
        do {
            try SMAppService.mainApp.unregister()
            return true
        } catch {
            return false
        }
    }

    /// Opens System Settings › Login Items.
    public func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
