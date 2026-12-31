// How setup waits between two readings of the permissions while its window
// is open.
enum SetupPolling {
    // How long the window stays on the step it came back to, finished:
    // long enough to read that it is on.
    private static let hold = Duration.milliseconds(1200)

    // How long to wait while `step` is current. Less on a permission's
    // step: a grant ticks off, and the setup window makes way for System
    // Settings, almost at once. While `notice` holds the window, the next
    // reading moves it on.
    static func interval(on step: SetupStep?, notice: GrantNotice) -> Duration {
        guard notice.held == nil else {
            return hold
        }

        switch step {
        case .screenRecording, .accessibility:
            return .milliseconds(250)
        case .reopen, .remoteLogin, .commandLineTool, .done, nil:
            return .seconds(1)
        }
    }

    // Sleeps `interval`: true when the next reading is due, false once the
    // sleep throws.
    static func due(after interval: Duration, on sleeper: any PollSleeper) async -> Bool {
        do {
            try await sleeper.sleep(for: interval)
            return true
        } catch {
            return false
        }
    }
}
