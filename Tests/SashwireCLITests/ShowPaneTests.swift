import SashwireCore
import Testing

@testable import SashwireCLI

@Suite("Show pane")
struct ShowPaneTests {
    // A session that has set nothing up yet.
    private let state = ShowRig.steps().1

    @Test("a session starts with one pane, which has focus")
    func onePane() {
        #expect(state.layout.panes == [ShowPane.firstID])
        #expect(state.layout.focused == ShowPane.firstID)
        #expect(state.focusedPane.id == ShowPane.firstID)
    }

    @Test("what the session shows is its focused pane's")
    func forwards() {
        var state = state
        state.shown = ShownWindow(
            window: ShowRig.window, origin: .command,
            forwarder: InputForwarder(windowID: 42, keyboard: .legacy))
        state.picker.returnWindow = ShowRig.window
        state.launcher = LaunchPicker()

        #expect(state.focusedPane.shown?.window == ShowRig.window)
        #expect(state.focusedPane.picker.returnWindow == ShowRig.window)
        #expect(state.focusedPane.launcher != nil)
    }

    @Test("the one pane's frame fills the terminal")
    func frameFills() {
        #expect(
            state.paneFrame(in: PaneFixtures.terminal)
                == PaneFrame(
                    id: ShowPane.firstID, title: CellRect(column: 0, row: 0, columns: 80, rows: 1),
                    content: CellRect(column: 0, row: 1, columns: 80, rows: 23),
                    contentPixels: PixelBox(x: 0, y: 20, width: 800, height: 460), isUsable: true))
    }

    // No run splits its layout until increment 3; the test does, to show
    // the size follows the focused pane, not the terminal.
    @Test("the pane size is the focused pane's content")
    func paneSize() {
        var state = state
        let whole = state.paneSize(windowID: 42, in: PaneFixtures.terminal)
        let split = state.layout.split(.right, newPane: PaneID(2), in: PaneFixtures.terminal)
        let refocused = state.layout.focus(ShowPane.firstID)

        #expect(whole == ShowRig.pane)
        #expect(split == .split)
        #expect(refocused)
        #expect(
            state.paneSize(windowID: 42, in: PaneFixtures.terminal)
                == PaneSize(windowID: 42, pixelWidth: 390, pixelHeight: 460))
    }

    @Test("the one pane's canvas fills the terminal")
    func canvasFills() {
        #expect(state.canvas(in: PaneFixtures.terminal) == PaneCanvas.whole(columns: 80, rows: 24))
    }

    // As for the pane size, the test splits the layout.
    @Test("the canvas is the focused pane's")
    func canvasFocused() {
        var state = state
        let split = state.layout.split(.right, newPane: PaneID(2), in: PaneFixtures.terminal)
        let refocused = state.layout.focus(ShowPane.firstID)

        #expect(split == .split)
        #expect(refocused)
        #expect(
            state.canvas(in: PaneFixtures.terminal)
                == PaneCanvas(PaneFixtures.left, in: PaneFixtures.terminal))
    }

    @Test("a focused pane the layout lacks has a canvas with no cells")
    func canvasMissing() {
        var state = state
        state.focusedPane = ShowPane(id: PaneID(9))

        let canvas = state.canvas(in: PaneFixtures.terminal)

        #expect(canvas.columns == 0)
        #expect(canvas.rows == 0)
        #expect(canvas.row(0, "x").isEmpty)
    }
}
