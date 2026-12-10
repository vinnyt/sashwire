/// Whether Sashwire.app opens at login, as macOS reports it.
public enum LoginItemStatus: Equatable, Sendable {
    /// Registered and allowed: the app opens at login.
    case enabled

    /// Not registered, or unregistered since.
    case disabled

    /// Registered, but the person must allow it in System Settings ›
    /// Login Items.
    case requiresApproval

    /// macOS can't find the app as a login item.
    case unavailable
}

/// Sashwire.app's own login item in macOS.
public protocol LoginItemService: Sendable {
    /// The item's status now.
    func status() -> LoginItemStatus

    /// Makes the app open at login. False when macOS refused.
    func register() -> Bool

    /// Stops the app opening at login. False when macOS refused.
    func unregister() -> Bool

    /// Opens System Settings › Login Items.
    func openSystemSettings()
}

/// Remembers, across launches, that the login item was offered: the app
/// registered it or found it already there, or the person changed it from
/// the menu. After that the app leaves it alone.
public protocol LoginItemMemory: Sendable {
    /// Whether the item was offered on an earlier launch.
    func wasOffered() -> Bool

    /// Remembers the offer.
    func markOffered()
}

/// Opens Sashwire.app at login: it registers itself once, on its first
/// launch, and after that only the person changes it, from the menu.
public final class LoginItemController: Sendable {
    private let service: any LoginItemService
    private let memory: any LoginItemMemory

    /// A controller of `service`'s item that keeps its first-launch offer
    /// in `memory`.
    public init(service: any LoginItemService, memory: any LoginItemMemory) {
        self.service = service
        self.memory = memory
    }

    /// Registers the item on the first launch, and remembers it once macOS
    /// accepted, so a later launch leaves the person's choice alone. A
    /// refused registration is tried again on the next launch.
    ///
    /// An item that is already enabled or awaiting approval exists, as
    /// after a reinstall: it counts as offered, and isn't registered again.
    public func launched() {
        guard !memory.wasOffered() else {
            return
        }

        switch service.status() {
        case .enabled, .requiresApproval:
            memory.markOffered()
        case .disabled, .unavailable:
            if service.register() {
                memory.markOffered()
            }
        }
    }

    /// The item's status now, which the menu's checkmark shows.
    public func status() -> LoginItemStatus {
        service.status()
    }

    /// The person's choice from the menu: turns an enabled item off, and a
    /// disabled or unavailable one on. macOS can report the item missing,
    /// as after `unregister()`, so registering is the only way back on. An
    /// item awaiting approval opens System Settings › Login Items instead.
    ///
    /// A change macOS accepted is remembered as the offer, so a launch
    /// after a refused first registration doesn't undo it.
    public func toggle() {
        let changed: Bool
        switch service.status() {
        case .enabled:
            changed = service.unregister()
        case .disabled, .unavailable:
            changed = service.register()
        case .requiresApproval:
            service.openSystemSettings()
            return
        }

        if changed {
            memory.markOffered()
        }
    }
}
