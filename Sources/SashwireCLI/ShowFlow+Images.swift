import SashwireCore

// Which windows' frames the inbox keeps, and the images a pane takes off
// the screen. Every pane's window keeps its frames whatever another pane
// does; a pane clears only what it placed, beside another:
//
//     a pane shows a window, leaves it or waits for the app's new one
//         --> the inbox keeps the frames of every window a pane has
//             (`PaneSet.framedWindows`), and those only
//     a pane leaves its window --> its tiles on screen deleted
//         (`ShowPane.clearing(on:)`); nothing written when it has none
extension ShowFlow {
    /// Tells the inbox to keep only the frames of the windows the panes
    /// have (`PaneSet.framedWindows`), and of `windowID`, a window about to
    /// be shown, if any. Called after each change to what a pane shows:
    /// a window that left its pane, or that waits for the app's new one,
    /// is no longer among them, so its late frames are dropped.
    func admitFrames(_ state: ShowState, plus windowID: UInt32? = nil) async {
        var windows = state.panes.framedWindows
        if let windowID {
            windows.insert(windowID)
        }

        await state.inbox.showFrames(of: windows)
    }

    /// Deletes the current pane's images as it clears them
    /// (`ShowPane.clearing(on:)`), and from then on it has none on screen.
    /// A clear of no images, as of a pane beside another that drew none,
    /// writes nothing.
    func clearPaneImages(_ state: inout ShowState) async throws(ShowEnd) {
        let command = state.panes.current.clearing(on: state.canvas(in: state.terminal)).command
        state.panes.current.placedTiles = 0
        guard !command.isEmpty else {
            return
        }

        try await write(command)
    }
}
