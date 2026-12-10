import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

// While a frame is being written, the inbox holds frames back: other
// events keep coming out, and only the newest frame waits for the write
// to end.
@Suite("Show inbox: frames held", .timeLimit(.minutes(1)))
struct ShowInboxHoldTests {
    // A 1 × 1 image of window 42; `sequence` tells images apart.
    private static func frame(_ sequence: UInt64) -> ShowEvent {
        .frame(
            Frame(
                windowID: 42, sequence: sequence, width: 1, height: 1, bytesPerRow: 4,
                dirtyRects: [], pixels: Data(count: 4)))
    }

    // A key press of `key`.
    private static func key(_ key: String) -> ShowEvent {
        .input(Data(key.utf8))
    }

    // Starts `next()` in a task and returns it once it is suspended.
    private static func waitingNext(on inbox: ShowInbox) async -> Task<ShowEvent?, Never> {
        let task = Task { await inbox.next() }
        while await !inbox.hasWaiter {
            await Task.yield()
        }
        return task
    }

    @Test("while frames are held, other events come out and only the newest frame waits")
    func heldFramesWait() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        await inbox.holdFrames()
        await inbox.post(Self.frame(1))
        await inbox.post(Self.key("a"))
        await inbox.post(Self.frame(2))

        #expect(await inbox.next() == Self.key("a"))
        let waiting = await Self.waitingNext(on: inbox)
        await inbox.releaseFrames()

        #expect(await waiting.value == Self.frame(2))
        #expect(await inbox.counts.replaced == 1)
    }

    @Test("a frame posted while held doesn't wake a waiting next(); a key does")
    func heldFrameDoesNotWake() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        await inbox.holdFrames()
        let waiting = await Self.waitingNext(on: inbox)

        await inbox.post(Self.frame(1))
        #expect(await inbox.hasWaiter)
        await inbox.post(Self.key("a"))

        #expect(await waiting.value == Self.key("a"))
    }

    @Test("releasing hands the waiting frame to a waiting next()")
    func releaseWakesWithFrame() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        await inbox.holdFrames()
        await inbox.post(Self.frame(1))
        let waiting = await Self.waitingNext(on: inbox)

        await inbox.releaseFrames()

        #expect(await waiting.value == Self.frame(1))
    }

    @Test("releasing with no frame waiting changes nothing, and frames flow again")
    func releaseWithNothingWaiting() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        await inbox.holdFrames()
        let waiting = await Self.waitingNext(on: inbox)

        await inbox.releaseFrames()
        #expect(await inbox.hasWaiter)
        await inbox.post(Self.frame(1))

        #expect(await waiting.value == Self.frame(1))
    }

    // A question queued behind a frame holds frames too, so they stay
    // back until both writes end.
    @Test("frames stay held until every hold is released")
    func nestedHolds() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        await inbox.holdFrames()
        await inbox.holdFrames()
        await inbox.post(Self.frame(1))
        let waiting = await Self.waitingNext(on: inbox)

        await inbox.releaseFrames()
        #expect(await inbox.hasWaiter)
        await inbox.releaseFrames()

        #expect(await waiting.value == Self.frame(1))
    }
}
