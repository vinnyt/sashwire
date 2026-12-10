// Permissions the person was sent to grant that are now on, which the page
// announces until another step is current. The coordinator also drops it
// when the person presses a button.
struct GrantNotice: Equatable, Sendable {
    // Nothing to announce.
    static let empty = GrantNotice(kinds: [], step: nil)

    // The permissions to announce.
    let kinds: Set<PermissionKind>

    // The step current when a page first showed the notice; nil until then.
    let step: SetupStep?

    // Whether no page has shown it yet: the next one shows it first.
    var isUnshown: Bool {
        step == nil && !kinds.isEmpty
    }

    // The notice as a page whose current step is `current` leaves it: tied
    // to that step the first time, kept while it stays current, empty
    // once another step is.
    func shown(on current: SetupStep) -> GrantNotice {
        guard !kinds.isEmpty, step == nil || step == current else {
            return .empty
        }

        return GrantNotice(kinds: kinds, step: current)
    }
}
