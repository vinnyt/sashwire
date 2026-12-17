import SashwireCore

/// How a window that isn't on screen is tagged in the CLI: the tag's
/// words and where the picker draws them.
enum PlaceText {
    /// Plain spaces between a title and its tag.
    static let tagGapCells = 2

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
