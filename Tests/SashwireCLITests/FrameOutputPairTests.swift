import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

// Status questions asked in pairs: question 2 goes `pairSpacing` after
// question 1's write began, after a lead. Neither wait holds frames.
@Suite("Frame output: question pairs", .timeLimit(.minutes(1)))
struct FrameOutputPairTests {
    // An output to a terminal whose writes succeed, on a stopwatch the
    // test moves, whose pairs wait on `timer`: by default one the test
    // steps.
    private struct Rig {
        let terminal = FakeTerminal(
            .size(TerminalWindowSize(rows: 24, columns: 80, pixelWidth: 800, pixelHeight: 480)))
        let stopwatch = FakeStopwatch()
        let timer: FakeSleeper
        let inbox: ShowInbox
        let output: FrameOutput

        init(timer: FakeSleeper = FakeSleeper(.stepped)) {
            self.timer = timer
            inbox = ShowInbox(stopwatch: stopwatch)
            output = FrameOutput(terminal: terminal, stopwatch: stopwatch, timer: timer)
        }

        // Asks a pair after `lead`.
        func askPair(lead: Duration) async {
            await output.askPair(FrameOutputPairTests.question, lead: lead, holding: inbox)
        }

        // Starts writing a frame.
        func startFrame() async {
            await output.start(
                FrameOutputPairTests.drawing,
                drawing: FrameDraw(width: 1, height: 1, arrivedAt: .zero, drawnAt: .zero),
                holding: inbox)
        }

        // The parts of the questions whose writes began since the last
        // call.
        func askedParts() async -> [PairPart] {
            await output.takeAsked().map(\.part)
        }

        // What a waiting `next()` takes when a frame is posted, then a
        // key: the frame, unless frames are held.
        func nextAfterFrame() async -> ShowEvent? {
            let next = Task { await inbox.next() }
            while await !inbox.hasWaiter {
                await Task.yield()
            }
            await inbox.post(FrameOutputPairTests.frame)
            await inbox.post(.input(Data("a".utf8)))
            return await next.value
        }
    }

    // A rig whose pairs wait at a gate until cancelled; then a wait ends
    // as if its timer had just fired, and the pair goes on: the race when
    // `stopAsking()` or a new pair cancels it.
    private static func firingRig() -> (rig: Rig, gate: Gate) {
        let gate = Gate(.held, onCancel: .passes)
        return (Rig(timer: FakeSleeper(.held(gate))), gate)
    }

    // The status question: CSI 5 n.
    private static let question = Data("\u{1B}[5n".utf8)

    // Some bytes that draw a frame.
    private static let drawing = Data("frame bytes".utf8)

    // A frame of window 42 reaching the inbox.
    private static let frame = ShowEvent.frame(
        Frame(
            windowID: 42, sequence: 1, width: 1, height: 1, bytesPerRow: 4, dirtyRects: [],
            pixels: Data(count: 4)))

    @Test("question 2 goes the spacing after question 1's write began")
    func spacing() async {
        let rig = Rig()
        await rig.askPair(lead: .milliseconds(7))
        await rig.timer.waitForPark()
        #expect(rig.timer.recorded == [.milliseconds(7)])
        #expect(rig.terminal.written.isEmpty)

        rig.stopwatch.advance(by: .milliseconds(7))
        rig.timer.advance()
        await rig.terminal.waitForWrites(1)
        #expect(rig.terminal.written == [Self.question])

        await rig.timer.waitForPark()
        #expect(rig.timer.recorded.last == .milliseconds(10))
        rig.stopwatch.advance(by: .milliseconds(10))
        rig.timer.advance()
        await rig.terminal.waitForWrites(2)

        #expect(rig.terminal.written == [Self.question, Self.question])
        #expect(
            await rig.output.takeAsked() == [
                AskedQuestion(part: .first, startedAt: .milliseconds(7)),
                AskedQuestion(part: .second, startedAt: .milliseconds(17)),
            ])
    }

    @Test("a frame during the spacing is written at once and spoils the pair")
    func frameInSpacing() async {
        let rig = Rig()
        await rig.askPair(lead: .zero)
        await rig.timer.waitForPark()

        await rig.startFrame()
        await rig.terminal.waitForWrites(2)
        rig.timer.advance()
        await rig.terminal.waitForWrites(3)

        #expect(rig.terminal.written == [Self.question, Self.drawing, Self.question])
        #expect(await rig.askedParts() == [.first, .spoiledSecond])
    }

    @Test("a frame during the lead is written at once and spoils nothing")
    func frameInLead() async {
        let rig = Rig()
        await rig.askPair(lead: .milliseconds(7))
        await rig.timer.waitForPark()

        await rig.startFrame()
        await rig.terminal.waitForWrites(1)
        rig.timer.advance()
        await rig.timer.waitForPark()
        rig.timer.advance()
        await rig.terminal.waitForWrites(3)

        #expect(rig.terminal.written == [Self.drawing, Self.question, Self.question])
        #expect(await rig.askedParts() == [.first, .second])
    }

    @Test("idle() doesn't wait for a waiting pair")
    func idleDoesNotWait() async {
        let rig = Rig()
        await rig.askPair(lead: .zero)
        await rig.timer.waitForPark()

        await rig.output.idle()

        #expect(rig.terminal.written == [Self.question])
        await rig.output.stopAsking()
    }

    // In the lead the pair has written nothing; in the spacing, question 1.
    @Test(
        "stopAsking() in the lead writes nothing; in the spacing, only question 1",
        arguments: [(Duration.milliseconds(7), 0), (.zero, 1)])
    func stopAsking(lead: Duration, questions: Int) async {
        let rig = Rig()
        await rig.askPair(lead: lead)
        await rig.timer.waitForPark()

        await rig.output.stopAsking()
        await rig.timer.waitForCancellations(1)
        await rig.output.idle()

        #expect(rig.terminal.written == Array(repeating: Self.question, count: questions))
    }

    // Uncancelled, the old pair's question 2 would follow the new pair's
    // question 1 and be timed against it. The gate counts the cancel.
    @Test("a new pair cancels one still waiting")
    func newPairCancels() async {
        let (rig, gate) = Self.firingRig()
        await rig.askPair(lead: .zero)
        await gate.waitForArrivals(1)

        await rig.askPair(lead: .zero)
        await gate.waitForCancellations(1)
        await rig.terminal.waitForWrites(2)

        #expect(rig.terminal.written == [Self.question, Self.question])
        #expect(await rig.askedParts() == [.first, .first])
        await rig.output.stopAsking()
    }

    // The stopped pair is waited for, so nothing it does comes after the
    // checks; a frame coming out shows it let go of its hold.
    @Test("a pair stopped after its lead timer fires asks nothing")
    func stoppedAfterLead() async {
        let (rig, gate) = Self.firingRig()
        await rig.askPair(lead: .milliseconds(7))
        await gate.waitForArrivals(1)

        let pair = await rig.output.stopAsking()
        await pair?.value
        await rig.output.idle()

        #expect(rig.terminal.written.isEmpty)
        #expect(await rig.nextAfterFrame() == Self.frame)
    }

    @Test("a pair stopped after its spacing timer fires asks nothing")
    func stoppedAfterSpacing() async {
        let (rig, gate) = Self.firingRig()
        await rig.askPair(lead: .zero)
        await gate.waitForArrivals(1)

        let pair = await rig.output.stopAsking()
        await pair?.value
        await rig.output.idle()

        #expect(rig.terminal.written == [Self.question])
        #expect(await rig.nextAfterFrame() == Self.frame)
    }
}
