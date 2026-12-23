import SashwireCore

/// Which apps macOS lets Sashwire.app control. Before macOS 27.3 it is
/// every app or none.
public enum ControlReach: Equatable, Sendable {
    /// Every app, and the Open and Save panels macOS runs for them.
    case everyApp

    /// Only apps the person chose. Which ones, macOS says one at a time
    /// (`PermissionReading.control(of:)`).
    case chosenApps

    /// None.
    case noApps

    /// The reach macOS's two checks give: `trusted`, which from macOS 27.3
    /// is true once even one app is allowed, and `allApps`.
    public init(trusted: Bool, allApps: AllAppsTrust) {
        switch allApps {
        case .trusted:
            self = .everyApp
        case .unavailable:
            self = trusted ? .everyApp : .noApps
        case .untrusted:
            self = trusted ? .chosenApps : .noApps
        }
    }

    /// Whether Sashwire.app may control any app at all.
    public var permission: Permission {
        self == .noApps ? .denied : .granted
    }

    // Whether setup is done asking for control: with every app, or with
    // chosen apps once the person put full access off.
    func settled(_ deferred: Set<DeferrableStep>) -> Permission {
        switch self {
        case .everyApp:
            .granted
        case .chosenApps:
            deferred.contains(.fullAccess) ? .granted : .denied
        case .noApps:
            .denied
        }
    }
}
