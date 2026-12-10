/// The updater, as `UpdateChecker` reaches it.
@MainActor
public protocol BackgroundUpdateChecking {
    /// Whether a check may be asked for now: never in a build with no
    /// feed, nor while an update is under way.
    var isAvailable: Bool { get }

    /// Checks the feed in the background, as the updater's own schedule
    /// would.
    func checkInBackground()
}

/// Asks the updater for a background check every `checkInterval`, while
/// checks are available. Sashwire drives this itself because Sparkle's
/// own schedule never checks more often than once an hour.
@MainActor
public struct UpdateChecker {
    /// How often Sashwire checks for updates: every 5 minutes (the owner's
    /// choice, 2026-12-04).
    public static let checkInterval: Duration = .seconds(300)

    private let updates: any BackgroundUpdateChecking
    private let sleeper: any PollSleeper

    /// A checker that asks `updates`, waiting on `sleeper` between checks.
    public init(updates: any BackgroundUpdateChecking, sleeper: any PollSleeper) {
        self.updates = updates
        self.sleeper = sleeper
    }

    /// Waits `checkInterval`, asks for a check if one is available, and
    /// again, until the task is cancelled (as when the app quits) or a wait
    /// fails: retrying a failed wait at once could spin.
    public func run() async {
        while await waited() {
            if updates.isAvailable {
                updates.checkInBackground()
            }
        }
    }

    // Whether a whole interval passed.
    private func waited() async -> Bool {
        do {
            try await sleeper.sleep(for: Self.checkInterval)
            return true
        } catch {
            return false
        }
    }
}
