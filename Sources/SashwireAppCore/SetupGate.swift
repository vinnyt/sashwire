import SashwireCore

// Sashwire's setup at the Mac, as one session sees it: finished once
// Screen Recording and Accessibility are both granted. Each check reads
// the permissions afresh, so a grant or a revocation counts from the next
// request, with no restart.
//
// Every refusal for an unfinished setup is `setupNeeded`, noted first with
// `noteRefusal()`: setup brings its window forward for each
// `.permissionMissing` logged, and the picker asks every 2 seconds, so
// only the first refusal of a run is logged. The next run starts once a
// request of the session has succeeded (`SessionState.requestSucceeded()`).
struct SetupGate: Sendable {
    private let permissions: any PermissionReading
    private let state: SessionState
    private let log: any SessionLog

    init(permissions: any PermissionReading, state: SessionState, log: any SessionLog) {
        self.permissions = permissions
        self.state = state
        self.log = log
    }

    // Whether setup is finished now.
    var isFinished: Bool {
        missing() == nil
    }

    // Throws `setupNeeded` while setup isn't finished. Every request that
    // serves windows passes here first.
    func require() throws(Refusal) {
        guard isFinished else {
            throw Refusal(reply: SessionReplies.setupNeeded)
        }
    }

    // Logs the permission a `setupNeeded` refusal is for, if it is the
    // first refusal of its run: the first one setup still needs, Screen
    // Recording before Accessibility. When both read granted,
    // ScreenCaptureKit refused for want of Screen Recording all the same,
    // which setup then asks to reopen for.
    func noteRefusal() async {
        guard await state.claimMissingNotice() else {
            return
        }

        log.record(.permissionMissing(missing() ?? .screenRecording))
    }

    // The first permission setup still needs, Screen Recording before
    // Accessibility; nil once both are granted. Assumes
    // `InputSupport.current` is `.available`: were it ever `.unavailable`,
    // setup would hide the Accessibility step, so this must skip it.
    private func missing() -> PermissionKind? {
        if permissions.screenRecording() != .granted {
            return .screenRecording
        }

        return permissions.accessibility() == .granted ? nil : .accessibility
    }
}
