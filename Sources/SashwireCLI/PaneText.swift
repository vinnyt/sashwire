/// The CLI's own words about panes, which the title row and the picker's
/// header show.
enum PaneText {
    /// A split that would leave a pane smaller than `PaneLimits`.
    static let noRoom = "No room to split"

    /// What ends the focused pane's title row beside other panes
    /// (`PaneTitle`): its 2 cells are kept free before the text is cut.
    static let mark = " ●"
}
