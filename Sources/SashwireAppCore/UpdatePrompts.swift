import Foundation

/// The update Sparkle found and the person hasn't installed or skipped,
/// which the menu offers, and whether a check shows Sparkle's window for
/// it (`UpdateReminder`).
///
/// Remind Me Later is remembered, with the time, in `memory`, so it holds
/// across relaunches. Install and Skip forget it, and the menu stops
/// offering the update. Cancelling the download of an update chosen for
/// install counts as Remind Me Later.
@MainActor
public final class UpdatePrompts {
    private let memory: any UpdateReminderMemory
    private let now: @Sendable () -> Date

    // The version the person chose to install, until another choice:
    // Sparkle doesn't say which download was cancelled.
    private var installingVersion: String?

    /// The version found and not yet installed or skipped, such as
    /// "0.2.1"; nil when none is waiting.
    public private(set) var waitingVersion: String?

    /// Prompts that keep Remind Me Later in `memory`, timed by `now`.
    public init(memory: any UpdateReminderMemory, now: @escaping @Sendable () -> Date) {
        self.memory = memory
        self.now = now
    }

    /// A check found `version`: it waits in the menu.
    public func found(_ version: String) {
        waitingVersion = version
    }

    /// A check found no update: nothing waits in the menu.
    public func noneFound() {
        waitingVersion = nil
    }

    /// Whether a `check` of that kind that found `version` shows Sparkle's
    /// window now.
    public func shouldShow(_ version: String, check: UpdateCheckKind) -> Bool {
        UpdateReminder.shows(found: version, check: check, putOff: memory.putOff(), now: now())
    }

    /// The person chose `choice` in Sparkle's window for `version`. Later
    /// remembers `version` and the time, and it stays waiting in the menu;
    /// Install and Skip forget what was put off, and nothing waits.
    public func chose(_ choice: UpdateChoice, version: String) {
        installingVersion = choice == .install ? version : nil
        switch choice {
        case .later:
            memory.remember(PutOffUpdate(version: version, date: now()))
        case .install, .skip:
            memory.remember(nil)
            waitingVersion = nil
        }
    }

    /// The person cancelled the download of the update they chose to
    /// install. It counts as Remind Me Later for that version, which waits
    /// in the menu again, so the next background check stays quiet. Does
    /// nothing unless Install was the last choice.
    public func cancelledDownload() {
        guard let version = installingVersion else {
            return
        }

        chose(.later, version: version)
        waitingVersion = version
    }
}
