import SashwireAppCore
import SashwireCore
import os

/// Logs session events to the unified log: subsystem
/// `org.vinnyt.sashwire`, category `session`.
public struct OSLogSessionLog: SessionLog {
    private static let category = "session"

    private let logger = Logger(subsystem: CodeRequirements.appIdentifier, category: category)

    /// A log of Sashwire.app's session events.
    public init() {}

    /// Logs `event.description` only, as public text: it is fixed text,
    /// case names and numbers, never a string from another app or the
    /// peer. Nothing else is ever logged.
    public func record(_ event: SessionEvent) {
        logger.log("\(event.description, privacy: .public)")
    }
}
