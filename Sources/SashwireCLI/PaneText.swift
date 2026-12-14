/// The CLI's own words about panes, which the title row and the picker's
/// header show.
enum PaneText {
    /// A split that would leave a pane smaller than `PaneLimits`.
    static let noRoom = "No room to split"

    /// What ends the focused pane's title row beside other panes
    /// (`PaneTitle`): its 2 cells are kept free before the text is cut.
    static let mark = " ●"

    /// What follows the app's name in the picker's header when the window
    /// chosen is in another pane (`SameWindowQuestion`).
    static let otherPane = " is in another pane."

    /// The answer keys after `otherPane`, where they fit.
    static let answerHere = " Show here? [y/n]"

    /// The answer keys alone, where `answerHere` doesn't fit, so the keys
    /// always show.
    static let answerOnly = " [y/n]"
}
