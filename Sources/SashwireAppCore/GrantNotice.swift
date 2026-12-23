// Permissions the person was sent to grant that are now on, which the page
// announces until another step is current. The coordinator also drops it
// when the person presses a button.
//
// Screen Recording takes effect only once Sashwire reopens. The window
// then comes back on its step, held there for a moment as finished, before
// it moves on and shows the notice.
struct GrantNotice: Equatable, Sendable {
    // Nothing to announce.
    static let empty = GrantNotice(kinds: [], step: nil)

    // The permissions to announce.
    let kinds: Set<PermissionKind>

    // The step current when a page first showed the notice; nil until then.
    let step: SetupStep?

    // The step the window is held on, whose card says its permission is on;
    // nil once it moved on, or when it had no step to come back to.
    var held: SetupStep?

    // Whether no page has shown it yet: the next one shows it first.
    var isUnshown: Bool {
        held == nil && step == nil && !kinds.isEmpty
    }

    // This notice at a launch: held on Screen Recording's step if that is
    // among what came on.
    var heldAtLaunch: GrantNotice {
        var notice = self
        notice.held = kinds.contains(.screenRecording) ? .screenRecording : nil
        return notice
    }

    // This notice once the window moves on.
    var released: GrantNotice {
        GrantNotice(kinds: kinds, step: step)
    }

    // The notice as a page whose current step is `current` leaves it: tied
    // to that step the first time, kept while it stays current, empty
    // once another step is. A held notice waits as it is.
    func shown(on current: SetupStep) -> GrantNotice {
        guard held == nil else {
            return self
        }

        guard !kinds.isEmpty, step == nil || step == current else {
            return .empty
        }

        return GrantNotice(kinds: kinds, step: current)
    }
}
