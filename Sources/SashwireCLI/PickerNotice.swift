import SashwireCore

/// A line a picker's header shows in place of its title: `text`, then
/// `suffix`. `text` may come from another app, so it is fitted where it is
/// drawn, to the cells `suffix` leaves: the suffix shows whole whenever the
/// header has room for it.
struct PickerNotice: Equatable, Sendable {
    /// What a notice reports, which decides how long it lasts.
    enum Kind: Equatable, Sendable {
        /// The CLI's own words, a window that closed, or the app refusing
        /// or failing to show a window: it lasts until the next key.
        case standing

        /// The app refusing because setup at the Mac isn't finished: it
        /// lasts until the picker's next list answer too, as a refusal
        /// then says the same in place of the rows, and a list means setup
        /// is done.
        case setup
    }

    /// The app's message, the CLI's own, or a window's title.
    var text: String

    /// The CLI's own words after `text`, such as ` closed`; empty for none.
    var suffix = ""

    /// What the notice reports.
    var kind = Kind.standing

    /// The app's refusal `reply` as a notice: a setup notice for
    /// `.permissionMissing`, which means setup at the Mac isn't finished;
    /// a standing one for any other code.
    static func refusal(_ reply: ErrorReply) -> PickerNotice {
        let kind: Kind = reply.code == .permissionMissing ? .setup : .standing
        return PickerNotice(text: reply.message, kind: kind)
    }
}
