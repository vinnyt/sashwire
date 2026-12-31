import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

// The mouse over panes: states with the terminal split below
// (`PaneRig.split`), pane 1 on rows 0 to 11 and pane 2 on rows 12 to 23,
// and mouse reports in either encoding, in cells of 10 × 20 pixels.
enum PaneMouseRig {
    static let encodings: [MouseEncoding] = [.cells, .pixels]
    static let one = ShowPane.firstID
    static let two = PaneID(2)
    static let cell = CellSize(width: 10, height: 20)

    // A picker listing `PickerFlowTests.apps`.
    static var listed: WindowPicker {
        PickerRig.listing(PickerFlowTests.apps)
    }

    // The window a click on screen row `row` picks in a picker listing
    // `PickerFlowTests.apps` over the whole terminal.
    static func wholeTerminalPick(row: Int) throws -> ResolvedWindow {
        var whole = listed
        let outcome = whole.handle(.click(row: row), terminalRows: PickerRig.fullTerminal.rows)
        guard case .show(let window) = outcome else {
            Issue.record("picked \(outcome)")
            throw PickFailed()
        }
        return window
    }

    // `state` reading mouse reports in `encoding`, with splits on.
    static func reading(_ state: ShowState, _ encoding: MouseEncoding) -> ShowState {
        var state = state
        state.modes = InputModes(keyboard: .legacy, mouse: encoding)
        state.splits = .on
        state.keys = PickerKeys(modes: state.modes, splits: .on)
        return state
    }

    // `start` split below, read in `encoding`, both pickers listing
    // `PickerFlowTests.apps`, and pane 2 focused.
    static func lowerPicker(_ start: ShowState, _ encoding: MouseEncoding) -> ShowState {
        var state = PaneRig.split(reading(start, encoding), .below)
        state.picker = listed
        let focused = state.layout.focus(two)
        let acting = state.panes.act(on: two)
        state.picker = listed
        #expect(focused && acting)
        return state
    }

    // `start` split below, read in `encoding`, with pane 1 showing 42 and
    // pane 2 showing 7, each with frame 1 drawn, and pane 1 focused.
    static func twoWindows(_ start: ShowState, _ encoding: MouseEncoding) async
        -> ShowState
    {
        let state = await PaneRig.showing(
            ShowRig.window, in: one, PaneRig.split(reading(start, encoding), .below),
            frame: ShowFlowLoopTests.frame(1))
        return await PaneRig.showing(
            PaneRig.notes, in: two, state, frame: ShowFlowLoopTests.frame(1, windowID: 7))
    }

    // Maps the mouse over pane `pane`'s picture in `encoding`, as drawing
    // its frame does, and gives the report position of the picture's
    // middle cell. The focused pane is current after.
    static func pointing(
        in pane: PaneID, _ encoding: MouseEncoding, _ state: inout ShowState
    ) throws -> (x: Int, y: Int) {
        _ = state.panes.act(on: pane)
        defer { _ = state.panes.act(on: state.layout.focused) }
        let placement = try #require(state.shown?.sent?.placement)
        let pointer = try #require(
            PointerGeometry(
                placement: placement, cell: state.cell, frameWidth: 16, frameHeight: 10,
                encoding: encoding))
        state.shown?.pointer = pointer
        return position(
            column: placement.column + placement.columns / 2,
            row: placement.row + placement.rows / 2, encoding)
    }

    // A left press and its release on 0-based screen cell `column`, `row`.
    static func click(column: Int, row: Int, _ encoding: MouseEncoding) -> String {
        buttons("M", "m", at: position(column: column, row: row, encoding))
    }

    // Reports of `button`, 0 for the left, at `spot`, one for each of
    // `ends`: `M` going down, `m` going up.
    static func buttons(_ ends: String..., at spot: (x: Int, y: Int), button: Int = 0)
        -> String
    {
        ends.map { "\u{1B}[<\(button);\(spot.x);\(spot.y)\($0)" }.joined()
    }

    // The mouse events among `messages`, each as its window and action.
    static func mouse(_ messages: [Message]) -> [Sent] {
        ShowRig.inputs(messages).compactMap { event in
            guard case .mouse(let mouse) = event else {
                return nil
            }

            return Sent(mouse.windowID, mouse.action)
        }
    }

    // A mouse event sent to window `windowID`.
    struct Sent: Equatable {
        let windowID: UInt32
        let action: MouseAction

        init(_ windowID: UInt32, _ action: MouseAction) {
            self.windowID = windowID
            self.action = action
        }
    }

    // Where a report in `encoding` puts 0-based screen cell `column`,
    // `row`: 1-based cells, or a pixel inside the cell, off its corner.
    static func position(column: Int, row: Int, _ encoding: MouseEncoding) -> (
        x: Int, y: Int
    ) {
        switch encoding {
        case .cells:
            (column + 1, row + 1)
        case .pixels:
            (column * cell.width + 3, row * cell.height + 7)
        }
    }

    // A left press at `x`, `y`, as a terminal reports it.
    static func report(x: Int, y: Int) throws -> MouseReport {
        var parser = TerminalInputParser()
        let inputs = parser.feed(Data("\u{1B}[<0;\(x);\(y)M".utf8))
        guard inputs.count == 1, case .mouse(let report) = inputs[0] else {
            Issue.record("parsed \(inputs)")
            throw PickFailed()
        }
        return report
    }

    // A fixture that didn't give what the test needs; recorded already.
    struct PickFailed: Error {}
}
