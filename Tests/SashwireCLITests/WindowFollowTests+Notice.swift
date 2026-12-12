import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Follow = WindowFollowTests
private typealias Help = HelpTests
private typealias Loop = ShowFlowLoopTests

extension WindowFollowTests {
    // The followed window's title row: the follow notice from its show,
    // until the first hint tick at least `WindowFollow.noticeTime` after
    // its first frame. The hint's ticker keeps its own pace, so the first
    // tick after that frame may come at once; the second is a whole hint
    // interval after it.
    @Suite("Window follow: the notice", .timeLimit(.minutes(1)))
    struct Notice {
        // Window 43's usual title row in 80 columns, with no new window.
        static let untitledRow = TerminalControl.drawRow(
            0, WindowTitle.row("Safari — Untitled", extra: 0, columns: 80))

        @Test("the follow notice gives way to the title after noticeTime")
        func noticeEnds() async throws {
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(in: terminal)
            var state = try await Self.followed(flow, start)

            // Before the first frame a tick counts nothing.
            try await flow.tick(state.tickToken, &state)
            state.shown?.lastFrame = Loop.frame(2, windowID: 43)
            try await flow.tick(state.tickToken, &state)
            let kept = terminal.written
            try await flow.tick(state.tickToken, &state)

            #expect(kept.last == Data(Follow.followWrite.utf8))
            #expect(terminal.written == kept + [Data(Self.untitledRow.utf8)])
            flow.stopTicker(&state)
        }

        @Test("the loop's hint ticks end the follow notice")
        func loopTicksEndNotice() async throws {
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(in: terminal)
            var state = try await Self.followed(flow, start)
            state.shown?.lastFrame = Loop.frame(2, windowID: 43)

            await state.inbox.post(.tick(state.tickToken))
            await state.inbox.post(.tick(state.tickToken))
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)

            #expect(terminal.written.last == Data(Self.untitledRow.utf8))
            flow.stopTicker(&state)
        }

        @Test("a notice that ends under the help gives way to the title once it closes")
        func noticeEndsUnderHelp() async throws {
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(in: terminal)
            var state = try await Self.followed(flow, start)
            state.shown?.lastFrame = Loop.frame(2, windowID: 43)
            try await flow.read(Data(Help.helpKeys.utf8), &state)
            let opened = terminal.written.count

            try await flow.tick(state.tickToken, &state)
            try await flow.tick(state.tickToken, &state)
            let underHelp = terminal.written.count
            try await flow.read(Data("x".utf8), &state)

            #expect(underHelp == opened)
            let title = WindowTitle.row("Safari — Untitled", extra: 0, columns: 80)
            let closed = try Help.redrawn(nil, title: title)
            #expect(Array(terminal.written.dropFirst(opened)).first == closed.first)
            flow.stopTicker(&state)
        }

        // Window 42 shown with a frame, closed, and followed to window 43,
        // which has no frame yet.
        static func followed(_ flow: ShowFlow, _ start: ShowState) async throws -> ShowState {
            var state = await Help.showing(start)
            try await Follow.close(flow, &state)
            try await flow.handleServerMessage(
                Follow.listing([Follow.untitled], answering: 1), &state)
            try #require(state.shown?.window.window == Follow.untitled)
            return state
        }
    }
}
