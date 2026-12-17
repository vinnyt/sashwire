import SashwireCore

/// How a window that isn't on screen is tagged in the CLI: the tag's
/// words and where the picker draws them, and the ask before showing it.
enum PlaceText {
    /// Plain spaces between a title and its tag.
    static let tagGapCells = 2

    /// The keys that answer an ask, after its text.
    static let askKeys = " Enter: show · Esc: back"

    /// The cells a row's title may take, and the spaces before its tag.
    struct TagLayout: Equatable {
        let titleCells: Int
        let gapCells: Int
    }

    /// The tag for a window at `place`; our own copy, not another app's.
    static func tag(_ place: WindowPlace) -> String {
        switch place {
        case .dock:
            return "in Dock"

        case .hiddenApp:
            return "hidden"

        case .otherSpace:
            return "other Space"
        }
    }

    /// The header's ask before a window at `place` is shown: what showing
    /// it changes on the Mac, then `askKeys`. Our own copy; each fits an
    /// 80-column header whole.
    static func ask(_ place: WindowPlace) -> PickerNotice {
        let text: String
        switch place {
        case .dock:
            text = "Brings this window out of the Dock on the Mac."

        case .hiddenApp:
            text = "Unhides the app on the Mac: all its windows show."

        case .otherSpace:
            text = "Switches the Mac's screen to another Space."
        }
        return PickerNotice(text: text, suffix: askKeys)
    }

    /// Splits `free` cells of a row between its title and `tag`, so the
    /// tag shows whole and the title is cut first. A blank title
    /// (`titled` false) takes nothing, and the tag starts where titles do.
    static func layout(tag: String, titled: Bool, free: Int) -> TagLayout {
        if tag.isEmpty {
            return TagLayout(titleCells: free, gapCells: 0)
        }

        if !titled {
            return TagLayout(titleCells: 0, gapCells: 0)
        }

        let titleCells = max(free - tagGapCells - CellWidth.of(tag), 0)
        return TagLayout(titleCells: titleCells, gapCells: tagGapCells)
    }
}
