import Foundation

/// An update the person put off with Remind Me Later in Sparkle's window,
/// and when.
public struct PutOffUpdate: Equatable, Sendable {
    /// The version put off, as Sparkle shows it, such as "0.2.1".
    public let version: String

    /// When it was put off.
    public let date: Date

    /// `version`, put off at `date`.
    public init(version: String, date: Date) {
        self.version = version
        self.date = date
    }
}

/// What started a check for updates.
public enum UpdateCheckKind: Equatable, Sendable {
    /// The person chose "Check for Updates…" or "Install Update X.Y.Z…".
    case fromMenu

    /// A scheduled check, with nobody asking.
    case background
}

/// What the person chose in Sparkle's update window.
public enum UpdateChoice: Equatable, Sendable {
    /// Install Update.
    case install

    /// Remind Me Later.
    case later

    /// Skip This Version; Sparkle remembers skipped versions itself.
    case skip
}

/// Keeps the update put off last, between launches.
public protocol UpdateReminderMemory: Sendable {
    /// The update put off last; nil when there is none.
    func putOff() -> PutOffUpdate?

    /// Keeps `putOff` for later checks; nil clears the record.
    func remember(_ putOff: PutOffUpdate?)
}

/// Whether a found update shows Sparkle's window now. After Remind Me
/// Later, a background check stays quiet about the same version for
/// `quietPeriod`; any other version, or a check from the menu, shows at
/// once.
enum UpdateReminder {
    /// How long Remind Me Later keeps the same version quiet: 24 hours.
    static let quietPeriod: TimeInterval = 86_400

    /// Whether `found` shows Sparkle's window at `now`, for a `check` of
    /// that kind, with `putOff` remembered from Remind Me Later. Versions
    /// are compared as text: only the same text stays quiet, for
    /// `quietPeriod`, so a newer version shows at once. A record dated
    /// after `now` (the clock was set back) doesn't hold.
    static func shows(
        found: String, check: UpdateCheckKind, putOff: PutOffUpdate?, now: Date
    ) -> Bool {
        guard check == .background, let putOff, putOff.date <= now else {
            return true
        }

        return found != putOff.version || now.timeIntervalSince(putOff.date) >= quietPeriod
    }
}
