import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Loop = ShowFlowLoopTests
private typealias Replies = PaneRepliesTests

// Refused input beside another pane: the terminal is split right
// (`PaneRig`), pane 1 on the left, focused, showing window 42, and pane 2
// on the right, showing window 7.
extension ViewOnlyTests {
    @Suite("In panes", .timeLimit(.minutes(1)))
    struct Panes {
        private static let refusal = ErrorReply(code: .viewOnly, message: "View only.")

        @Test(
            "a refusal is said in its window's pane, with that pane's mark",
            arguments: [(Replies.one, UInt32(42)), (Replies.two, UInt32(7))])
        func refusalInItsPane(pane: PaneID, windowID: UInt32) async throws {
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(in: terminal)
            var state = await Self.twoWindows(start)

            try await flow.handleServerMessage(
                .error(Self.refusal.keyed(.window(windowID))), &state)

            let size = PickerRig.fullTerminal
            let frame = try #require(state.layout.frames(in: size).first { $0.id == pane })
            let mark = PaneRig.mark(of: pane, in: state)
            let row = PaneTitle.row(
                { TerminalText.fitted(Self.refusal.message, toCells: $0) }, mark: mark,
                columns: frame.title.columns)
            let drawn = PaneTitle.drawn(row, mark: mark, on: PaneCanvas(frame, in: size))
            #expect(terminal.written == [Data(drawn.utf8)])
            #expect(state.layout.focused == Replies.one)
        }

        @Test("a refusal takes the place of a note that was there")
        func refusalOverNote() async throws {
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(in: terminal)
            var state = await Self.twoWindows(start)
            state.shown?.note = TitleNote(text: PaneText.noRoom)

            try await flow.handleServerMessage(.error(Self.refusal.keyed(.window(42))), &state)

            let written = terminal.written.compactMap { String(bytes: $0, encoding: .utf8) }
            #expect(written.count == 1)
            #expect(written.first?.contains(Self.refusal.message) == true)
        }

        // `start` split right, each pane showing its window's first frame.
        private static func twoWindows(_ start: ShowState) async -> ShowState {
            let state = await PaneRig.showing(
                ShowRig.window, in: Replies.one, PaneRig.split(start), frame: Loop.frame(1))
            return await PaneRig.showing(
                PaneRig.notes, in: Replies.two, state, frame: Loop.frame(1, windowID: 7))
        }
    }
}
