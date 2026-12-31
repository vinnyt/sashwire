import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Loop = ShowFlowLoopTests

extension ImageDeletesTests {
    // How long a frame took to encode (`FrameRecord.encode`) where its
    // whole draw first deletes every image and draws the other panes again
    // (`ImageDeletes.wholeTerminal`): the timings leave that clearing out.
    // The terminal is split right, as `ImageDeletesTests` has it. Driven a
    // step at a time.
    @Suite("Image deletes' timing", .timeLimit(.minutes(1)))
    struct Timing {
        // How long the terminal takes to write the delete of every image.
        private static let deleteTime: Duration = .milliseconds(40)

        @Test("whole terminal: a frame's encoding is timed from after the clearing before it")
        func encodeAfterClearing() async throws {
            let stopwatch = FakeStopwatch()
            let link = AppLink(FakeLink([], then: .staysOpen))
            let flow = ShowFlow(
                link: link, terminal: SlowDeletes(stopwatch, taking: Self.deleteTime),
                sleeper: FakeSleeper(.never), questionTimer: FakeSleeper(.never),
                questionLead: FixedQuestionLead(.zero), stopwatch: stopwatch,
                timingLog: RecordingTimingLog())
            var state = try await Self.twoPanes(flow, link, stopwatch)
            // Another size than frame 1's, as after a refit: drawn whole.
            let refit = Frame(
                windowID: 42, sequence: 2, width: 20, height: 10, bytesPerRow: 80,
                dirtyRects: [], pixels: Data(repeating: 2, count: 800))

            await state.inbox.post(.frame(refit))
            await HelpTests.loopUntilIdle(flow, &state)
            await flow.output.idle()
            await flow.addWrittenFrames(to: &state.timings)

            // The delete was written once, and pane 2's frame drawn again
            // before pane 1's refit.
            #expect(stopwatch.now() == Self.deleteTime)
            let counts = await state.inbox.counts
            let summary = try #require(
                state.timings.finalSummary(at: stopwatch.now(), counts: counts))
            #expect(summary.framesDrawn == 2)
            #expect(summary.encode.max == .zero)
        }

        // A session over `link`, timed with `stopwatch`, split right and
        // deleting every image where a pane would delete its own: pane 1
        // shows 42 and pane 2 shows 7, each with frame 1 drawn whole in
        // its pane, in the state (`PaneRig.showing`) and in the terminal.
        // Focus is on pane 1, the current pane.
        private static func twoPanes(_ flow: ShowFlow, _ link: AppLink, _ stopwatch: FakeStopwatch)
            async throws -> ShowState
        {
            var start = ShowState(sender: LinkSender(link), stopwatch: stopwatch)
            start.terminal = PickerRig.fullTerminal
            start.cell = CellSize(width: 10, height: 20)
            var split = PaneRig.split(start)
            split.deletes = .wholeTerminal
            var state = await PaneRig.showing(
                ShowRig.window, in: ShowPane.firstID, split, frame: Loop.frame(1))
            state = await PaneRig.showing(
                PaneRig.notes, in: PaneID(2), state, frame: Loop.frame(1, windowID: 7))
            try await PaneSplitTests.drawFrames(flow, state)
            return state
        }
    }
}

// A terminal of `ShowRig.fullSize` whose write of the delete of every
// image takes `cost` on `stopwatch`; every other write takes no time. No
// input or signal ever comes.
private final class SlowDeletes: TerminalIO {
    private let terminal = FakeTerminal(.size(ShowRig.fullSize))
    private let stopwatch: FakeStopwatch
    private let cost: Duration

    init(_ stopwatch: FakeStopwatch, taking cost: Duration) {
        self.stopwatch = stopwatch
        self.cost = cost
    }

    func windowSize() throws -> TerminalWindowSize {
        try terminal.windowSize()
    }

    func enterRawMode() throws {
        try terminal.enterRawMode()
    }

    func restoreMode() {
        terminal.restoreMode()
    }

    func write(_ bytes: Data) async throws {
        if bytes == Data(FrameDrawing.deleteImages.utf8) {
            stopwatch.advance(by: cost)
        }
        try await terminal.write(bytes)
    }

    func input(stampedBy stopwatch: any Stopwatch) -> AsyncThrowingStream<TerminalRead, any Error> {
        terminal.input(stampedBy: stopwatch)
    }

    func signals() -> AsyncStream<TerminalSignal> {
        terminal.signals()
    }
}
