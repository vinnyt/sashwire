/// How long since the person last typed, clicked or moved the mouse,
/// anywhere on the Mac.
public protocol IdleTimeReading: Sendable {
    /// The time since the last keyboard or mouse event.
    func idleTime() -> Duration
}

/// When the window for an update a background check found may come
/// forward: only once nobody has typed or moved the mouse for
/// `idleThreshold`, so a stray Return can't install it (the owner's
/// choice, 2026-12-04), and never while Remind Me Later holds that version
/// back. Until then the menu offers the update.
///
/// ```
/// found ─▶ showsNow? ─ yes ─▶ Sparkle shows it, in front
///             │ no
///             ▼
///          start: every idlePollInterval, showsNow? ─ yes ─▶ show, once
///             ▲                    │ no                ▲
///             └────────────────────┘          stop() ends it first
/// ```
@MainActor
public final class UpdateWindowWait {
    /// How long without input before the window comes forward: 10 seconds.
    public static let idleThreshold: Duration = .seconds(10)

    /// How often a wait checks again: every 2 seconds.
    public static let idlePollInterval: Duration = .seconds(2)

    private let prompts: UpdatePrompts
    private let idle: any IdleTimeReading
    private let sleeper: any PollSleeper

    // The wait under way, if any.
    private(set) var watching: Task<Void, Never>?

    /// Waits that ask `prompts` whether a version is held back, read the
    /// time since the last input from `idle`, and poll on `sleeper`.
    public init(prompts: UpdatePrompts, idle: any IdleTimeReading, sleeper: any PollSleeper) {
        self.prompts = prompts
        self.idle = idle
        self.sleeper = sleeper
    }

    /// Whether the window for `version`, which a background check found,
    /// may come forward now.
    public func showsNow(_ version: String) -> Bool {
        prompts.shouldShow(version, check: .background) && idle.idleTime() >= Self.idleThreshold
    }

    /// Checks every `idlePollInterval` until `showsNow(version)`, then runs
    /// `show`, once. A wait already under way ends first. A poll that
    /// fails ends the wait without showing: retrying at once could spin.
    public func start(_ version: String, then show: @escaping @MainActor () -> Void) {
        watching?.cancel()
        watching = Task { [weak self] in
            await self?.waitToShow(version, then: show)
        }
    }

    /// Ends the wait under way, if any: its `show` never runs after this.
    public func stop() {
        watching?.cancel()
        watching = nil
    }

    // Polls until the window may come forward, then shows it. Returns
    // without showing once cancelled, or when a poll fails.
    private func waitToShow(_ version: String, then show: @MainActor () -> Void) async {
        repeat {
            do {
                try await sleeper.sleep(for: Self.idlePollInterval)
            } catch {
                return
            }

            // `stop()` may have come while the poll was ending.
            if Task.isCancelled {
                return
            }
        } while !showsNow(version)

        show()
    }
}
