import SashwireCore

// Focus moved, panes split and closed by keys, and focus moved by a
// click, with splits on (`SplitsSwitch`). A pane key comes from whichever
// reader the focused pane has (ShowFlow+Input, ShowFlow+Picker); the
// reader hands the inputs after it on, so they reach the pane focused
// then. A click in another pane is found before any reader
// (ShowFlow+InputReads).
//
//     prefix arrow --> the pane bordering the focused one that way
//     prefix o -----> the next pane in reading order
//     a press ------> the pane it lies in, if another
//         focus moved --> the pane left lets go of what it holds:
//                         its window gets the ups of its keys and
//                         buttons held, unless it waits for the app's new
//                         window; every prefix armed there is disarmed
//                     --> the two title rows drawn again, the pane left's
//                         dimmed, the pane focused's with ● (PaneTitle):
//                         a window's title row, a picker's whole page
//                     --> the pane focused raises its window on the Mac,
//                         once its first frame came and unless it waits
//         at an edge, focus stays: nothing is sent or drawn
//     prefix | or - --> split right or below:
//         room --> the pane lets go of what it holds; a new pane, focused,
//                  opens with the window list, the latest list in it;
//                  every pane drawn again
//         no room (a half under PaneLimits) --> "No room to split" in
//                  the title row or the page's header; nothing let go
//     prefix x --> the last pane: the run ends; else the pane lets go of
//                  what it holds, its window is hidden, its ticks end;
//                  its sibling takes its space and focus, a question
//                  about its window goes (ShowFlow+SameWindow), every
//                  image is deleted once, every pane drawn again, and the
//                  pane focused raises its window
//     Esc, Ctrl-C where 1.1 ends the run with them --> as prefix x
//                  (ShowFlow+Picker, +Launch, +Input, +Help)
extension ShowFlow {
    /// Carries out the pane key `command`, read in the focused pane: an
    /// arrow moves focus to the pane bordering it that way
    /// (`PaneLayout.moveFocus(_:in:)`), `o` to the next pane
    /// (`PaneLayout.focusNext()`). When focus moved, the pane left lets go
    /// of what it holds, both panes' title rows take their marks and the
    /// pane focused raises its window (`changeFocus(from:_:)`); otherwise
    /// nothing is sent or drawn. `|` and `-`
    /// split the pane (`split(_:_:)`); `x` closes it (`closePane(_:)`).
    func paneCommand(_ command: PaneCommand, _ state: inout ShowState) async throws(ShowEnd) {
        let old = state.layout.focused
        switch command {
        case .focus(let direction):
            state.layout.moveFocus(direction, in: state.terminal)
        case .focusNext:
            state.layout.focusNext()
        case .split(let axis):
            try await split(axis, &state)
            return
        case .close:
            try await closePane(&state)
            return
        }
        guard state.layout.focused != old else {
            return
        }

        try await changeFocus(from: old, &state)
    }

    /// Focus has moved from pane `old` to the layout's focused pane: `old`
    /// lets go of what it holds (`releaseHeld(_:)`), so its keys and
    /// buttons are up before any raise; both title rows are drawn again
    /// with their marks (`drawTitles(from:_:)`); then the focused pane
    /// raises its window (`raiseFocused(_:)`). It ends acting on the
    /// focused pane.
    func changeFocus(from old: PaneID, _ state: inout ShowState) async throws(ShowEnd) {
        _ = state.panes.act(on: old)
        try await releaseHeld(&state)
        try await drawTitles(from: old, &state)
        await raiseFocused(&state)
    }

    // Draws the title rows of pane `old` and of the focused pane again, in
    // that order, each with its mark (`ShowState.titleMark`): a window's
    // title row; a picker's or launch list's whole page, whose header is
    // its title row. Nothing else is drawn, and nothing under the help,
    // whose closing draws every pane.
    private func drawTitles(from old: PaneID, _ state: inout ShowState) async throws(ShowEnd) {
        guard !state.helpOpen else {
            return
        }

        for id in [old, state.layout.focused] where state.panes.act(on: id) {
            guard let shown = state.shown else {
                try await drawPicker(&state)
                continue
            }

            let canvas = state.canvas(in: state.terminal)
            try await write(shown.titleRow(on: canvas, mark: state.titleMark))
        }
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

    /// Splits the focused pane, the current one, `axis`-wise, the new pane
    /// in the second half. When a half would be smaller than `PaneLimits`
    /// nothing changes and the pane says so (`noteNoRoom(_:)`); nothing is
    /// let go, so a key still held keeps its repeats. Otherwise the pane
    /// lets go of what it holds (`releaseHeld(_:)`), the new pane takes
    /// focus with the window list, the latest list in it, every pane is
    /// drawn again (`redrawPanes(_:)`) and the new pane asks for the list
    /// (`refreshWindowList(_:)`). A new pane the set can't add, as once
    /// every id was used, is taken off the layout again: nothing changes.
    func split(_ axis: SplitAxis, _ state: inout ShowState) async throws(ShowEnd) {
        let id = state.panes.nextID
        switch state.layout.split(axis, newPane: id, in: state.terminal) {
        case .tooSmall:
            try await noteNoRoom(&state)
            return
        case .duplicateID:
            return
        case .split:
            break
        }
        guard state.panes.add(id) else {
            // The new pane has focus: closing it gives it back.
            _ = state.layout.closeFocused()
            return
        }

        try await releaseHeld(&state)
        _ = state.panes.act(on: id)
        if let apps = state.latestList {
            state.picker.listed(apps)
        }
        try await redrawPanes(&state)
        await refreshWindowList(&state)
    }

    /// Prefix `x`, and Esc or Ctrl-C where 1.1 ends the run with them:
    /// closes the focused pane, the current one, with the help closed. In
    /// the last pane the run ends (`.quit`), and the cleanup puts its
    /// window back.
    /// Otherwise, in this order: the pane lets go of what it holds
    /// (`releaseHeld(_:)`), so its keys and buttons are up before its
    /// window is hidden; its window, if it shows one, is hidden, unless
    /// another pane has its frames (`hideWindow(_:_:)`); its need of ticks
    /// ends (`stopTicker(_:)`), so the ticker runs at the other panes'
    /// pace. Its sibling takes its space and focus
    /// (`PaneLayout.closeFocused()`), the pane leaves the set and the inbox
    /// keeps no frames of its window. A question another pane asked about
    /// its window goes (`PaneSet.dropStaleQuestions()`), so that pane's
    /// page is drawn below without it. Every image is deleted once and
    /// every pane forgets its own (`forgetAllImages(_:)`), so none of the
    /// closed pane's stays on screen; every pane is drawn again
    /// (`redrawPanes(_:)`), and the pane focused raises its window. An
    /// answer to the closed pane's requests changes nothing: its pane has
    /// gone (ShowFlow+Replies).
    func closePane(_ state: inout ShowState) async throws(ShowEnd) {
        guard state.layout.panes.count > 1 else {
            throw .quit
        }

        let closing = state.panes.current.id
        try await releaseHeld(&state)
        if let shown = state.shown {
            await hideWindow(shown.window.window.id, &state)
        }
        stopTicker(&state)

        _ = state.layout.closeFocused()
        _ = state.panes.act(on: state.layout.focused)
        _ = state.panes.remove(closing)
        _ = state.panes.dropStaleQuestions()
        await admitFrames(state)
        try await deleteAllImages(&state)
        try await redrawPanes(&state)
        await raiseFocused(&state)
    }

    // No room to split the focused pane: over a window its title row says
    // so (`ShownWindow.note`) until the note ends on a hint tick, or, while
    // the pane waits for the app's new window, until the wait ends; in a
    // picker or launch list its header does, until the next key. The pane
    // is drawn so; nothing is sent.
    private func noteNoRoom(_ state: inout ShowState) async throws(ShowEnd) {
        guard var shown = state.shown else {
            if state.launcher == nil {
                state.picker.note(PickerNotice(text: PaneText.noRoom))
            } else {
                state.launcher?.note(PaneText.noRoom)
            }
            try await drawPicker(&state)
            return
        }

        shown.note = TitleNote(text: PaneText.noRoom)
        state.shown = shown
        try await write(shown.titleRow(on: state.canvas(in: state.terminal), mark: state.titleMark))
    }

    // Every pane forgets its images (`forgetAllImages(_:)`), as every
    // image is deleted once: by `redrawPanes(_:)`, which deletes them all
    // as it draws, except over a lone picker, whose page deletes none;
    // there, here first.
    private func deleteAllImages(_ state: inout ShowState) async throws(ShowEnd) {
        Self.forgetAllImages(&state)
        guard state.layout.panes.count == 1, state.shown == nil else {
            return
        }

        try await write(FrameDrawing.deleteImages)
    }
}
