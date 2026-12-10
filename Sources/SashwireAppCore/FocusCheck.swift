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
