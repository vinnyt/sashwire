/// One list line of a picker: a first column, such as an app name, and
/// an optional second one, such as a window title.
///
/// Both columns come from other apps, so they are fitted where they are
/// drawn.
struct PickerLine: Equatable, Sendable {
    /// How a line is drawn.
    enum Style: Equatable, Sendable {
        /// Plain text.
        case plain

        /// The second column dim, as the bundle details of an app whose
        /// name another app shares.
        case dimDetail

        /// The whole line dim.
        case dim
    }

    /// The first column, such as an app name.
    var primary: String

    /// The second column, such as a window title; empty for none.
    var secondary: String

    var style: Style

    /// Where the window is when it isn't on screen, such as "in Dock",
    /// drawn dim after the title; empty for none. Our own copy.
    var tag = ""
}

/// Everything a picker shows, whatever list it comes from.
///
/// The notice, the query, the banner, the refusal and the lines may hold
/// text from other apps or the user's paste, so `PickerText` fits every
/// string it draws, the CLI's own text included.
struct PickerPage: Equatable, Sendable {
    var title: String

    /// The counts at the right of the header; empty for none.
    var counts: String

    /// Shown in place of the title and counts when set.
    var notice: PickerNotice?

    /// The filter's typed text.
    var query: String

    /// A dim status line above the lines, such as "Reading windows…".
    var banner: String?

    /// Sashwire.app's refusal of the list, drawn dim in the rows the lines
    /// leave, wrapped at spaces, so a message longer than a row shows
    /// whole; nil for none.
    var refusal: String?

    var lines: [PickerLine]

    /// The index in `lines` of the selected line.
    var selected: Int?

    /// The index in `lines` of the first line on screen.
    var top: Int

    /// The key hint on the last row.
    var footer: String
}
