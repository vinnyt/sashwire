import SashwireCore

/// The permission that lets Sashwire.app post input and raise windows, in
/// the form this macOS gives it. macOS 27 renamed it, and 27.3 replaced
/// its switch with a choice between single apps and the entire Mac. The
/// code calls it Accessibility on every version.
public enum ControlPermission: Equatable, Sendable {
    /// macOS 26: a switch in a list, all or nothing.
    case accessibility

    /// macOS 27.0 to 27.2: the same switch under another name.
    case deviceControl

    /// macOS 27.3 and later: apps are added with +, for single apps or
    /// for the entire Mac, which is what Sashwire needs. The page macOS
    /// calls Accessibility there is for assistive apps only.
    case protectionOverride

    private static let renamed = (major: 27, minor: 0)
    private static let split = (major: 27, minor: 3)

    /// The form macOS `major`.`minor` gives it.
    public init(major: Int, minor: Int) {
        let version = (major, minor)
        if version >= Self.split {
            self = .protectionOverride
        } else if version >= Self.renamed {
            self = .deviceControl
        } else {
            self = .accessibility
        }
    }

    // Whether System Settings' lists take Sashwire's icon dragged in.
    // Where they don't, setup asks macOS for Screen Recording and rings
    // Sashwire's row, which needs this permission first.
    var takesDrag: Bool {
        self != .protectionOverride
    }

    /// Its name in System Settings.
    public var settingsName: String {
        switch self {
        case .accessibility:
            "Accessibility"
        case .deviceControl:
            "Device Control and Data Access"
        case .protectionOverride:
            "System & App Protection Override"
        }
    }
}

/// macOS 27.3's answer to whether Sashwire.app may control one app, or
/// every app.
public enum AllAppsTrust: Equatable, Sendable {
    /// This macOS has no such check: it grants all or nothing.
    case unavailable

    /// It may.
    case trusted

    /// It may not. For every app: single apps only, or none.
    case untrusted
}
