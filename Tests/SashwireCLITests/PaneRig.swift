import SashwireCore
import Testing

@testable import SashwireCLI

// Sessions of two panes, for tests of a pane beside another: the
// terminal, `PickerRig.fullTerminal`, split right, with pane 1 on the
// left and pane 2 on the right, as `PaneFixtures` draws them, unless a
// test splits it below.
enum PaneRig {
    // Window 7, "Groceries", the one window of
    // `AppFixtures.notes(7, "Groceries")`.
    static let notes: ResolvedWindow = {
        let app = AppFixtures.notes(7, "Groceries")
        return ResolvedWindow(app: app, window: app.windows[0])
    }()

    private static let added = PaneID(2)

    // `start`'s layout split `axis` in `PickerRig.fullTerminal`, pane 2
    // added, showing nothing, and focus back on pane 1. Its panes delete
    // their images by id (`ImageDeletes.byID`), whatever
    // `ImageDeletes.chosen` is, so the tests that assert ids deleted one
    // by one hold.
    static func split(_ start: ShowState, _ axis: SplitAxis = .right) -> ShowState {
        var state = start
        state.deletes = .byID
        let split = state.layout.split(axis, newPane: added, in: PickerRig.fullTerminal)
        let isAdded = state.panes.add(added)
        let focused = state.layout.focus(ShowPane.firstID)
        #expect(split == .split)
        #expect(isAdded)
        #expect(focused)
        return state
    }

    // `state` with pane `pane` showing `window`, chosen in its picker, at
    // its content's size, in `state`'s input modes and splits, as
    // `HelpTests.showing` does for window 42 in one pane. With `frame`
    // it is as if the flow had drawn the frame whole at the pane's
    // placement: the window's last and sent frame, and the pane's
    // `placedTiles` its tiles; with none, before its first frame. Nothing
    // is written. The inbox keeps the frames of every window a pane has
    // (`PaneSet.framedWindows`), and the focused pane is current after.
    static func showing(
        _ window: ResolvedWindow, in pane: PaneID, _ state: ShowState, frame: Frame?
    ) async -> ShowState {
        var state = state
        let acting = state.panes.act(on: pane)
        #expect(acting)
        let windowID = window.window.id
        let forwarder = InputForwarder(
            windowID: windowID, keyboard: state.modes.keyboard, splits: state.splits)
        var shown = ShownWindow(
            window: window, origin: .picker, forwarder: forwarder,
            pane: state.paneSize(windowID: windowID, in: state.terminal))
        if let frame, let sent = placed(frame, state) {
            shown.lastFrame = frame
            shown.sent = sent
            state.panes.current.placedTiles = sent.tileCount
        }
        state.shown = shown
        _ = state.panes.act(on: state.layout.focused)
        await state.inbox.showFrames(of: state.panes.framedWindows)
        return state
    }

    // The mark pane `id`'s title row takes in `state` (`TitleMark`): none
    // in one pane; else ● on the focused pane's, the others dimmed.
    static func mark(of id: PaneID, in state: ShowState) -> TitleMark {
        guard state.layout.panes.count > 1 else {
            return .unmarked
        }

        return id == state.layout.focused ? .focused : .unfocused
    }

    // `frame` placed in the current pane's content in `state.terminal`;
    // nil, an issue, when the pane can't show it.
    private static func placed(_ frame: Frame, _ state: ShowState) -> SentFrame? {
        guard let pane = state.paneFrame(in: state.terminal),
            let placement = ShowGeometry.placement(
                frameWidth: Int(frame.width), frameHeight: Int(frame.height), in: pane)
        else {
            Issue.record("pane \(state.panes.current.id.rawValue) can't show the frame")
            return nil
        }

        return SentFrame(frame: frame, placement: placement)
    }
}
