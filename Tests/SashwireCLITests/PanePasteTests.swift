import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias AfterPaste = ShowFlowInputTests.AfterPaste
private typealias Loop = ShowFlowLoopTests

// The paste guard (CAS-99) across a pane key, with splits on, in a Kitty
// terminal split right (`PaneRig`): pane 1 on the left, focused, shows
// window 7, and pane 2 on the right lists `PickerFlowTests.apps`. A read
// judged for pane 1's window hands what follows a pane key to pane 2's
// picker, which takes Return to choose. Each read is stamped as the loop
// stamps it.
@Suite("Pane focus: the paste guard", .timeLimit(.minutes(1)))
struct PanePasteTests {
    // What pane 1's window is doing when the pane key is read.
    enum Window: CaseIterable {
        // Shown, its first frame drawn.
        case shown

        // Picked, its first frame not yet come.
        case beforeFirstFrame

        // Closed: it waits for the app's new window.
        case waiting
    }

    private static let one = ShowPane.firstID
    private static let two = PaneID(2)

    // Prefix o, as PaneFocusTests types it, and Return, as Kitty reports
    // it going down.
    private static let nextPane = "\u{1B}[93;5u\u{1B}[111;;111u"
    private static let kittyReturn = "\u{1B}[13u"

    @Test(
        "after a pane key, Return right after a paste's end doesn't choose in the new pane's picker",
        arguments: Window.allCases)
    func pickerReturn(_ window: Window) async throws {
        let (flow, start) = PickerRig.steps()
        var state = try await Self.state(pane1: window, flow, start)

        let typed = Self.nextPane + PasteGuardReadersTests.pastedSaf + Self.kittyReturn
        try await AfterPaste.read(typed, at: 0, flow, &state)
        let focused = state.layout.focused
        let stayed = state.shown == nil
        let query = state.picker.list.query
        try await AfterPaste.read(Self.kittyReturn, at: 50, flow, &state)

        #expect(focused == Self.two)
        #expect(stayed)
        #expect(query == "saf")
        #expect(state.panes.pane(Self.two)?.shown?.window.window.id == 42)
        PaneTicksTests.stopTicks(flow, &state)
    }
}

extension PanePasteTests {
    // `start` split right in Kitty modes with splits on, pane 1's window
    // 7 doing as `window` says, and pane 2's picker listing
    // `PickerFlowTests.apps`. Pane 1 is focused and current.
    private static func state(pane1 window: Window, _ flow: ShowFlow, _ start: ShowState)
        async throws -> ShowState
    {
        var state = PaneRig.split(start)
        state.modes = ShowRig.kitty
        state.splits = .on
        state.keys = PickerKeys(modes: ShowRig.kitty, splits: .on)
        let frame = window == .beforeFirstFrame ? nil : Loop.frame(1, windowID: 7)
        state = await PaneRig.showing(PaneRig.notes, in: one, state, frame: frame)
        _ = state.panes.act(on: two)
        await flow.ask(.list, &state)
        _ = state.panes.act(on: one)
        try await flow.handleServerMessage(.listReply(1, PickerFlowTests.apps), &state)
        _ = state.panes.act(on: one)
        if window == .waiting {
            let shown = try #require(state.shown)
            try await flow.waitForNewWindow(after: shown, &state)
        }
        #expect(state.panes.pane(two)?.picker.list.rows.isEmpty == false)
        return state
    }
}
