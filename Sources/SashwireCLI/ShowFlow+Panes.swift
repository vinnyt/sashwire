import SashwireCore

// Focus moved by keys, with splits on (`SplitsSwitch`). A pane key comes
// from whichever reader the focused pane has (ShowFlow+Input,
// ShowFlow+Picker); the reader hands the inputs after it on, so they
// reach the pane focused then.
//
//     prefix arrow --> the pane bordering the focused one that way
//     prefix o -----> the next pane in reading order
//         focus moved --> the pane left lets go of what it holds:
//                         its window gets the ups of its keys and
//                         buttons held, unless it waits for the app's new
//                         window; every prefix armed there is disarmed
//                     --> the pane focused raises its window on the Mac,
//                         once its first frame came and unless it waits
//         at an edge, focus stays: nothing is sent
extension ShowFlow {
    /// Carries out the pane key `command`, read in the focused pane: an
    /// arrow moves focus to the pane bordering it that way
    /// (`PaneLayout.moveFocus(_:in:)`), `o` to the next pane
    /// (`PaneLayout.focusNext()`). When focus moved, the pane left lets go
    /// of what it holds and the pane focused raises its window
    /// (`changeFocus(from:_:)`); otherwise nothing happens.
    func paneCommand(_ command: PaneCommand, _ state: inout ShowState) async throws(ShowEnd) {
        let old = state.layout.focused
        switch command {
        case .focus(let direction):
            state.layout.moveFocus(direction, in: state.terminal)
        case .focusNext:
            state.layout.focusNext()
        }
        guard state.layout.focused != old else {
            return
        }

        try await changeFocus(from: old, &state)
    }

    /// Focus has moved from pane `old` to the layout's focused pane: `old`
    /// lets go of what it holds (`releaseHeld(_:)`), so its keys and
    /// buttons are up before any raise, then the focused pane raises its
    /// window (`raiseFocused(_:)`). It ends acting on the focused pane.
    func changeFocus(from old: PaneID, _ state: inout ShowState) async throws(ShowEnd) {
        _ = state.panes.act(on: old)
        try await releaseHeld(&state)
        await raiseFocused(&state)
    }

    /// Acts on the focused pane, and asks the app to raise its window on
    /// the Mac (`raise(windowID:)`) when it shows one whose first frame has
    /// come and that doesn't wait for the app's new window. A picker, a
    /// window before its first frame, which the app may yet refuse, and
    /// a window that closed raise nothing.
    func raiseFocused(_ state: inout ShowState) async {
        _ = state.panes.act(on: state.layout.focused)
        guard let shown = state.shown, shown.lastFrame != nil, !shown.waitsForFollow else {
            return
        }

        await send(.raise(windowID: shown.window.window.id), &state)
    }
}
