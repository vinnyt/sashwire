import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

// Over SSH a frame can take a while to write. Meanwhile the show goes on:
// keys reach the app, and quitting doesn't wait for the frame to end.
@Suite("Show flow: input while a frame is written", .timeLimit(.minutes(1)))
struct ShowFlowFrameWriteTests {
    private typealias Rig = ShowRig
    private typealias Loop = ShowFlowLoopTests

    // Writes before the first frame's: the probe, entering the session and
    // the title row.
    private static let writesBeforeFrame = 3

    // A rig whose terminal holds the first frame's write, and every write
    // after it, until the test releases them.
    private static func heldFrameRig() -> Rig {
        Rig(terminal: FakeTerminal(.size(Rig.fullSize), writing: .heldAfter(writesBeforeFrame)))
    }

    @Test("a key typed while a frame is written reaches the app before the write ends")
    func keyDuringFrameWrite() async {
        let rig = Self.heldFrameRig()
        async let outcome = rig.run()
        await rig.answerProbe(Rig.ok)
        rig.link.push(.frame(Loop.frame(1)))
        await rig.terminal.waitForWriteAttempts(Self.writesBeforeFrame + 1)

        rig.terminal.type("a")
        await rig.waitForInputs(2)
        let frameStillHeld = rig.terminal.written.count == Self.writesBeforeFrame
        rig.terminal.releaseWrites()
        rig.terminal.type(Rig.quitKeys(.legacy))

        #expect(await outcome == Rig.quit)
        #expect(frameStillHeld)
        #expect(rig.inputsSent == ShowFlowInputTests.stroke(0x00, "a"))
    }

    @Test("quitting while a frame is written leaves the session after it and logs the frame")
    func quitDuringFrameWrite() async throws {
        let rig = Self.heldFrameRig()
        async let outcome = rig.run()
        await rig.answerProbe(Rig.ok)
        let frame = Loop.frame(1)
        rig.link.push(.frame(frame))
        await rig.terminal.waitForWriteAttempts(Self.writesBeforeFrame + 1)

        rig.terminal.type(Rig.quitKeys(.legacy))
        await rig.link.waitForAttempted { $0.contains(.hide(windowID: 42)) }
        rig.terminal.releaseWrites()

        #expect(await outcome == Rig.quit)
        let afterSetup = Array(rig.terminal.written.dropFirst(Self.writesBeforeFrame))
        #expect(afterSetup.count == 2)
        #expect(afterSetup.first == (try Loop.drawing(frame)))
        #expect(rig.writtenText.last == Rig.leave)
        let summary = try #require(rig.timingLog.summaries.first)
        #expect(summary.framesDrawn == 1)
    }

    // Driven a step at a time: the help's first write deletes the images,
    // and must not reach the terminal while a frame is still going out,
    // or the frame could land on top of the help.
    @Test("the help opened while a frame is written is written after it")
    func helpWaitsForFrame() async throws {
        let terminal = FakeTerminal(.size(Rig.fullSize), writing: .heldAfter(0))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = await HelpTests.showing(start)
        let frame = Data("frame".utf8)
        await flow.output.start(
            frame, drawing: FrameDraw(width: 16, height: 10, arrivedAt: .zero, drawnAt: .zero),
            holding: state.inbox)
        await terminal.waitForWriteAttempts(1)

        // Releases the frame once the help's write waits for it, or has
        // started without waiting.
        let output = flow.output
        let watcher = Task {
            while await !output.hasIdleWaiter, terminal.writeAttempts == 1 {
                await Task.yield()
            }
            let attempts = terminal.writeAttempts
            terminal.releaseWrites()
            return attempts
        }
        try await flow.read(Data(HelpTests.helpKeys.utf8), &state)

        #expect(await watcher.value == 1)
        let help = [FrameDrawing.deleteImages, HelpTests.screen].map { Data($0.utf8) }
        #expect(terminal.written == [frame] + help)
    }

    @Test("a frame that can't be written means the terminal is lost")
    func frameWriteFailure() async {
        let rig = Rig(
            terminal: FakeTerminal(
                .size(Rig.fullSize), writing: .failsAfter(Self.writesBeforeFrame)))
        async let outcome = rig.run()
        await rig.answerProbe(Rig.ok)
        rig.link.push(.frame(Loop.frame(1)))

        #expect(await outcome == Rig.failure("lost the terminal."))
        #expect(rig.terminal.restoreCount == 1)
    }
}
