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
//     where delete by id fails (`ImageDeletes.wholeTerminal`) --> every
//         image deleted instead, and every other pane's last frame
//         drawn again (`paneClearing(_:)`)
//     a pane closes --> every image deleted once, and every pane
//         forgets its own (`forgetAllImages(_:)`, ShowFlow+Panes)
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
    /// (`paneClearing(_:)`), and from then on it has none on screen. A
    /// clear of no images, as of a pane beside another that drew none,
    /// writes nothing.
    func clearPaneImages(_ state: inout ShowState) async throws(ShowEnd) {
        let command = try await paneClearing(&state).command
        state.panes.current.placedTiles = 0
        guard !command.isEmpty else {
            return
        }

        try await write(command)
    }

    /// Every pane forgets its images, as all are deleted: its tiles on
    /// screen (`ShowPane.placedTiles`), the frame it drew and the mouse's
    /// mapping over it. It ends acting on the pane it started on.
    static func forgetAllImages(_ state: inout ShowState) {
        let acting = state.panes.current.id
        for id in state.panes.ids where state.panes.act(on: id) {
            state.panes.current.placedTiles = 0
            state.shown?.sent = nil
            state.shown?.pointer = nil
        }
        _ = state.panes.act(on: acting)
    }

    /// How the current pane deletes its images before it draws a frame
    /// whole or as it leaves its window (`ShowPane.clearing(on:)`). Where
    /// delete by id fails (`ShowState.deletes` is `.wholeTerminal`), a
    /// pane beside another with tiles on screen deletes every image
    /// instead and draws every other pane's last frame again
    /// (`clearAllImages(_:)`); none of its own is left then, so its
    /// clearing deletes nothing.
    func paneClearing(_ state: inout ShowState) async throws(ShowEnd) -> ImageClearing {
        let canvas = state.canvas(in: state.terminal)
        if state.deletes == .wholeTerminal, !canvas.fillsTerminal,
            state.panes.current.placedTiles > 0
        {
            try await clearAllImages(&state)
        }
        return state.panes.current.clearing(on: canvas)
    }
}
