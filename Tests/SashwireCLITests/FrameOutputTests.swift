import Foundation
import SashwireCore
import SashwireTestSupport
import Synchronization
import Testing

@testable import SashwireCLI

@Suite("Frame output", .timeLimit(.minutes(1)))
struct FrameOutputTests {
    // A terminal of any size, whose writes do as `writing` says.
    private static func terminal(_ writing: FakeTerminal.Writing) -> FakeTerminal {
        FakeTerminal(
            .size(TerminalWindowSize(rows: 24, columns: 80, pixelWidth: 800, pixelHeight: 480)),
            writing: writing)
    }

    // A 1 × 1 image of window 42; `sequence` tells images apart.
    private static func frame(_ sequence: UInt64) -> ShowEvent {
        .frame(
            Frame(
                windowID: 42, sequence: sequence, width: 1, height: 1, bytesPerRow: 4,
                dirtyRects: [], pixels: Data(count: 4)))
    }

    // Times question pairs' waits, which never end: a pair with no lead
    // writes its first question only.
    private static var timer: FakeSleeper {
        FakeSleeper(.never)
    }

    // Some bytes that draw a frame.
    private static let drawing = Data("frame bytes".utf8)

    // A `width` × `height` frame that arrived and began drawing at 0.
    private static func drawn(_ width: Int, _ height: Int) -> FrameDraw {
        FrameDraw(width: width, height: height, arrivedAt: .zero, drawnAt: .zero)
    }

    // Starts `next()` in a task and returns it once it is suspended.
    private static func waitingNext(on inbox: ShowInbox) async -> Task<ShowEvent?, Never> {
        let task = Task { await inbox.next() }
        while await !inbox.hasWaiter {
            await Task.yield()
        }
        return task
    }

    @Test("start returns while the write is held, and frames wait until it ends")
    func framesWaitForTheWrite() async {
        let terminal = Self.terminal(.heldAfter(0))
        let stopwatch = FakeStopwatch()
        let inbox = ShowInbox(stopwatch: stopwatch)
        let output = FrameOutput(terminal: terminal, stopwatch: stopwatch, timer: Self.timer)

        // Drawing began at 0 and took 3 ms to encode.
        stopwatch.advance(by: .milliseconds(3))
        await output.start(Self.drawing, drawing: Self.drawn(16, 10), holding: inbox)
        await terminal.waitForWriteAttempts(1)
        await inbox.post(Self.frame(1))
        let waiting = await Self.waitingNext(on: inbox)
        stopwatch.advance(by: .milliseconds(40))
        terminal.releaseWrites()

        #expect(await waiting.value == Self.frame(1))
        await output.idle()
        #expect(
            await output.takeWritten() == [
                FrameRecord(
                    width: 16, height: 10, bytes: Self.drawing.count, encode: .milliseconds(3),
                    write: .milliseconds(40), arrivedAt: .zero, writtenAt: .milliseconds(43))
            ])
        #expect(await output.takeWritten().isEmpty)
    }

    // The status question: CSI 5 n.
    private static let question = Data("\u{1B}[5n".utf8)

    @Test("askPair returns while question 1's write is held, frames wait, and its start is noted")
    func askDoesNotWait() async {
        let terminal = Self.terminal(.heldAfter(0))
        let stopwatch = FakeStopwatch()
        let inbox = ShowInbox(stopwatch: stopwatch)
        let output = FrameOutput(terminal: terminal, stopwatch: stopwatch, timer: Self.timer)
        stopwatch.advance(by: .milliseconds(7))

        await output.askPair(Self.question, lead: .zero, holding: inbox)
        await terminal.waitForWriteAttempts(1)
        await inbox.post(Self.frame(1))
        let waiting = await Self.waitingNext(on: inbox)
        terminal.releaseWrites()

        #expect(await waiting.value == Self.frame(1))
        #expect(terminal.written == [Self.question])
        #expect(
            await output.takeAsked() == [AskedQuestion(part: .first, startedAt: .milliseconds(7))])
        #expect(await output.takeAsked().isEmpty)
    }

    @Test("a question asked while a frame is written follows it, and frames wait for both")
    func askFollowsFrame() async {
        let terminal = Self.terminal(.heldAfter(0))
        let stopwatch = FakeStopwatch()
        let inbox = ShowInbox(stopwatch: stopwatch)
        let output = FrameOutput(terminal: terminal, stopwatch: stopwatch, timer: Self.timer)

        await output.start(Self.drawing, drawing: Self.drawn(1, 1), holding: inbox)
        await terminal.waitForWriteAttempts(1)
        await output.askPair(Self.question, lead: .zero, holding: inbox)
        stopwatch.advance(by: .milliseconds(30))
        await inbox.post(Self.frame(1))
        let waiting = Task {
            let event = await inbox.next()
            return (event, terminal.written.count)
        }
        while await !inbox.hasWaiter {
            await Task.yield()
        }
        terminal.releaseWrites()

        let (event, writtenBefore) = await waiting.value
        #expect(event == Self.frame(1))
        #expect(writtenBefore == 2)
        #expect(terminal.written == [Self.drawing, Self.question])
        #expect(
            await output.takeAsked() == [AskedQuestion(part: .first, startedAt: .milliseconds(30))])
        await output.idle()
    }

    // Only the last write started marks the output idle: other terminal
    // writes wait for `idle()`, and must not run while the question is
    // written.
    @Test("idle() waits for a question queued behind a frame once the frame is written")
    func idleWaitsForQueuedQuestion() async {
        let terminal = Self.terminal(.heldAfter(0))
        let stopwatch = FakeStopwatch()
        let inbox = ShowInbox(stopwatch: stopwatch)
        let output = FrameOutput(terminal: terminal, stopwatch: stopwatch, timer: Self.timer)
        await output.start(Self.drawing, drawing: Self.drawn(1, 1), holding: inbox)
        await output.askPair(Self.question, lead: .zero, holding: inbox)

        terminal.releaseNextWrite()
        await terminal.waitForWriteAttempts(2)
        let returned = Mutex(false)
        let idle = Task {
            await output.idle()
            returned.withLock { $0 = true }
            return terminal.written
        }
        while await !output.hasIdleWaiter, !returned.withLock({ $0 }) {
            await Task.yield()
        }
        terminal.releaseWrites()

        #expect(await idle.value == [Self.drawing, Self.question])
    }

    @Test("a question that can't be written means the terminal is lost")
    func askFailure() async {
        let stopwatch = FakeStopwatch()
        let inbox = ShowInbox(stopwatch: stopwatch)
        let output = FrameOutput(
            terminal: Self.terminal(.failsAfter(0)), stopwatch: stopwatch, timer: Self.timer)

        await output.askPair(Self.question, lead: .zero, holding: inbox)
        await output.idle()

        #expect(await inbox.next() == .linkFailed(.terminalLost))
    }

    @Test("idle() returns only once the write in flight has ended")
    func idleWaitsForTheWrite() async {
        let terminal = Self.terminal(.heldAfter(0))
        let stopwatch = FakeStopwatch()
        let inbox = ShowInbox(stopwatch: stopwatch)
        let output = FrameOutput(terminal: terminal, stopwatch: stopwatch, timer: Self.timer)

        await output.start(Self.drawing, drawing: Self.drawn(1, 1), holding: inbox)
        let writtenWhenIdle = Task {
            await output.idle()
            return terminal.written.count
        }
        await terminal.waitForWriteAttempts(1)
        terminal.releaseWrites()

        #expect(await writtenWhenIdle.value == 1)
    }

    @Test("idle() returns at once when no frame is being written")
    func idleWhenNothingWrites() async {
        let stopwatch = FakeStopwatch()
        let output = FrameOutput(
            terminal: Self.terminal(.succeeds), stopwatch: stopwatch, timer: Self.timer)

        await output.idle()

        #expect(await output.takeWritten().isEmpty)
    }

    @Test("a frame started while another is written goes after it")
    func secondStartWaits() async {
        let terminal = Self.terminal(.heldAfter(0))
        let stopwatch = FakeStopwatch()
        let inbox = ShowInbox(stopwatch: stopwatch)
        let output = FrameOutput(terminal: terminal, stopwatch: stopwatch, timer: Self.timer)
        await output.start(Data("first".utf8), drawing: Self.drawn(1, 1), holding: inbox)

        let second = Task {
            await output.start(Data("second".utf8), drawing: Self.drawn(1, 1), holding: inbox)
        }
        terminal.releaseWrites()
        await second.value
        await output.idle()

        #expect(terminal.written == [Data("first".utf8), Data("second".utf8)])
    }

    // The terminal is gone, as when reading it fails.
    @Test("a failed write posts the terminal lost, records nothing and lets frames out")
    func failedWrite() async {
        let stopwatch = FakeStopwatch()
        let inbox = ShowInbox(stopwatch: stopwatch)
        let output = FrameOutput(
            terminal: Self.terminal(.failsAfter(0)), stopwatch: stopwatch, timer: Self.timer)

        await output.start(Self.drawing, drawing: Self.drawn(1, 1), holding: inbox)
        await output.idle()
        await inbox.post(Self.frame(1))

        #expect(await inbox.next() == .linkFailed(.terminalLost))
        #expect(await inbox.next() == Self.frame(1))
        #expect(await output.takeWritten().isEmpty)
    }
}
