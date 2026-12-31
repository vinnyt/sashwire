import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Loop = ShowFlowLoopTests

extension HelpTests {
    // The help with splits on (`SplitsSwitch.on`): it lists the pane keys
    // after `w`, and over two panes it covers and redraws them all. With
    // splits off it is 1.1's.
    @Suite("Help with panes", .timeLimit(.minutes(1)))
    struct Panes {
        private static let one = ShowPane.firstID
        private static let two = PaneID(2)

        @Test("with splits on, the help lists the split, focus and close keys")
        func paneKeys() throws {
            let lines = HelpText.lines(.on)
            // What the prefix does with each pane key the help names.
            let named: [(Character, PrefixDecision)] = [
                ("|", .pane(.split(.right))), ("-", .pane(.split(.below))),
                ("o", .pane(.focusNext)), ("x", .pane(.close)),
            ]
            for (key, decision) in named {
                var prefix = PrefixKeys(keyboard: .legacy, splits: .on)
                _ = prefix.decide(PrefixKeys.prefix)
                let press = KeyPress(
                    key: .character(key.unicodeScalars.first ?? " "), modifiers: [],
                    action: .press, text: String(key))
                #expect(prefix.decide(press) == decision)
                #expect(lines.contains { $0.hasPrefix("  \(key) ") })
            }
            #expect(lines.contains { $0.hasPrefix("  arrows   ") })
            #expect(!lines.contains { $0.hasPrefix("  m ") })
            // The five pane lines come after w's; the rest are 1.1's.
            let windows = try #require(lines.firstIndex(of: "  w        windows"))
            let others = lines.prefix(windows + 1) + lines.dropFirst(windows + 6)
            #expect(Array(others) == HelpText.lines)
        }

        // Pin: 1.1's help; this fails only to compile until lines(_:) exists.
        @Test("with splits off, the help is 1.1's")
        func splitsOff() {
            #expect(HelpText.lines(.off) == HelpText.lines)
        }

        @Test(
            "over two panes the help covers the terminal; any key closes it and every pane is redrawn"
        )
        func overTwoPanes() async throws {
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(in: terminal)
            var state = try await Self.twoPanes(flow, start)
            let before = terminal.written.count

            try await flow.read(Data(HelpTests.helpKeys.utf8), &state)
            let opened = Array(terminal.written.dropFirst(before))
            try await flow.read(Data("x".utf8), &state)
            // The frames are written in the background.
            await flow.output.idle()

            let screen = HelpText.screen(columns: 80, rows: 24, splits: .on)
            #expect(opened == [FrameDrawing.deleteImages, screen].map { Data($0.utf8) })
            let closed = Array(terminal.written.dropFirst(before + opened.count))
            #expect(!state.helpOpen)
            #expect(closed == (try PaneSplitTests.redrawn(state, in: PickerRig.fullTerminal)))
            #expect(state.panes.current.id == Self.one)
        }

        // `start` with splits on, split right: pane 1 shows 42 and pane 2
        // shows 7, each with frame 1 drawn whole in its pane, in the state
        // (`PaneRig.showing`) and in the terminal. Focus is on pane 1, the
        // current pane.
        private static func twoPanes(_ flow: ShowFlow, _ start: ShowState) async throws
            -> ShowState
        {
            var on = start
            on.splits = .on
            on.keys = PickerKeys(modes: ShowRig.legacy, splits: .on)
            var state = await PaneRig.showing(
                ShowRig.window, in: one, PaneRig.split(on), frame: Loop.frame(1))
            state = await PaneRig.showing(
                PaneRig.notes, in: two, state, frame: Loop.frame(1, windowID: 7))
            try await PaneSplitTests.drawFrames(flow, state)
            return state
        }
    }
}
