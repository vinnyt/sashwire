/// How sure the injector must be that the shared window is focused before
/// it posts an event.
enum FocusCheck: Equatable {
    /// No check: a release, drag or move follows its press.
    case notNeeded

    /// One check, with no raise and no wait; if the window isn't focused
    /// the event is dropped. A key repeat: its key stays held.
    case once

    /// Check, raise and check again until the window is focused or time
    /// runs out. A press.
    case untilFocused
}

/// One step of confirming the window is focused.
enum FocusStep {
    /// Ask whether the window is focused.
    case check

    /// Raise the window.
    case raise

    /// Wait `InputInjector.focusInterval`.
    case pause
}

extension FocusCheck {
    /// A press's steps: check, raise, then `InputInjector.focusChecks` ×
    /// (pause, check).
    private static let pressSteps: [FocusStep] =
        [.check, .raise]
        + (0..<InputInjector.focusChecks).flatMap { _ in [FocusStep.pause, .check] }

    /// A repeat's one step: it never raises the window or waits.
    private static let repeatSteps: [FocusStep] = [.check]

    /// The focus steps this check takes; none when none are needed.
    var steps: [FocusStep] {
        switch self {
        case .notNeeded:
            []
        case .once:
            Self.repeatSteps
        case .untilFocused:
            Self.pressSteps
        }
    }
}
