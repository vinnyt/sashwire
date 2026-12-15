import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

@Suite("Show inbox", .timeLimit(.minutes(1)))
struct ShowInboxTests {
    // A key press that quits.
    private static let quit = ShowEvent.input(Data("q".utf8))

    // A 1 × 1 image of window `windowID`; `sequence` tells images apart.
    private static func image(_ sequence: UInt64, windowID: UInt32 = 42) -> Frame {
        Frame(
            windowID: windowID, sequence: sequence, width: 1, height: 1, bytesPerRow: 4,
            dirtyRects: [], pixels: Data(count: 4))
    }

    // The frame event for `image(sequence, windowID:)`.
    private static func frame(_ sequence: UInt64, windowID: UInt32 = 42) -> ShowEvent {
        .frame(image(sequence, windowID: windowID))
    }

    // A key press of `key`.
    private static func key(_ key: String) -> ShowEvent {
        .input(Data(key.utf8))
    }

    // Starts `next()` in a task and returns it once it is suspended,
    // waiting for an event. Yields instead of sleeping, so no clock is
    // involved.
    private static func waitingNext(on inbox: ShowInbox) async -> Task<ShowEvent?, Never> {
        let task = Task { await inbox.next() }
        while await !inbox.hasWaiter {
            await Task.yield()
        }
        return task
    }

    // Starts `nextTimed()` in a task and returns it once it is suspended,
    // waiting for an event.
    private static func waitingNextTimed(on inbox: ShowInbox) async -> Task<TimedEvent?, Never> {
        let task = Task { await inbox.nextTimed() }
        while await !inbox.hasWaiter {
            await Task.yield()
        }
        return task
    }

    // What `next()` returns at once, or nil when it waits for an event, in
    // which case the inbox is closed to end the wait. Returns as soon as
    // either happens, so no clock is involved.
    private static func readyEvent(in inbox: ShowInbox) async -> ShowEvent? {
        let taken = WaitableList<ShowEvent?>()
        let task = Task { taken.append(await inbox.next()) }
        while await !inbox.hasWaiter, taken.elements.isEmpty {
            await Task.yield()
        }

        await inbox.close()
        await task.value
        return taken.elements.compactMap { $0 }.first
    }

    @Test("a control event comes before the pending frame, which is the latest one")
    func controlEventsFirst() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        await inbox.post(Self.frame(1))
        await inbox.post(Self.frame(2))
        await inbox.post(Self.quit)

        #expect(await inbox.next() == Self.quit)
        #expect(await inbox.next() == Self.frame(2))
        #expect(await inbox.counts.replaced == 1)
    }

    @Test("a frame that arrives as a server message is latest-wins too")
    func serverFrameIsLatestWins() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        await inbox.post(.server(.frame(Self.image(1))))
        await inbox.post(.server(.frame(Self.image(2))))
        await inbox.post(Self.quit)

        #expect(await inbox.next() == Self.quit)
        #expect(await inbox.next() == Self.frame(2))
        #expect(await inbox.counts.replaced == 1)
    }

    @Test("interleaved events come out in order, then only the latest frame")
    func interleavedOrder() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        await inbox.post(Self.frame(1))
        await inbox.post(Self.key("a"))
        await inbox.post(Self.frame(2))
        await inbox.post(Self.key("b"))

        #expect(await inbox.next() == Self.key("a"))
        #expect(await inbox.next() == Self.key("b"))
        #expect(await inbox.next() == Self.frame(2))
        #expect(await inbox.counts.replaced == 1)
    }

    @Test("a link failure comes before the pending frame")
    func linkFailedIsControl() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        await inbox.post(Self.frame(1))
        await inbox.post(.linkFailed(.connectionLost))

        #expect(await inbox.next() == .linkFailed(.connectionLost))
    }

    @Test("events other than frames come out in the order they went in")
    func controlEventsInOrder() async {
        let events: [ShowEvent] = [
            .signal(.resize), .server(.listRequest(1)), .serverClosed, .inputClosed, .timeout,
            .signal(.terminate),
        ]
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        for event in events {
            await inbox.post(event)
        }

        var received: [ShowEvent?] = []
        for _ in events {
            received.append(await inbox.next())
        }
        #expect(received == events)
    }

    @Test("a frame taken by next() isn't counted as dropped when another follows")
    func takenFrameNotDropped() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        await inbox.post(Self.frame(1))
        _ = await inbox.next()
        await inbox.post(Self.frame(2))

        #expect(await inbox.counts.replaced == 0)
    }

    @Test("next() waits for an event, then returns it")
    func nextWaits() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        let waiting = await Self.waitingNext(on: inbox)

        await inbox.post(Self.quit)

        #expect(await waiting.value == Self.quit)
    }

    @Test("a frame posted while next() waits goes straight to it, not to the pending slot")
    func waiterGetsFrame() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        let waiting = await Self.waitingNext(on: inbox)

        await inbox.post(Self.frame(1))
        #expect(await waiting.value == Self.frame(1))

        // Had frame 1 also stayed pending, frame 2 would replace it.
        await inbox.post(Self.frame(2))
        #expect(await inbox.counts.replaced == 0)
        #expect(await inbox.next() == Self.frame(2))
    }

    @Test("a frame sent as a server message to a waiting next() arrives as .frame")
    func waiterGetsServerFrameAsFrame() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        let waiting = await Self.waitingNext(on: inbox)

        await inbox.post(.server(.frame(Self.image(1))))

        #expect(await waiting.value == Self.frame(1))
    }

    @Test("close() ends a waiting next() with nil")
    func closeEndsWait() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        let waiting = await Self.waitingNext(on: inbox)

        await inbox.close()

        #expect(await waiting.value == nil)
    }

    @Test("close() discards pending events, so next() returns nil")
    func closeDiscardsPending() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        await inbox.post(Self.quit)
        await inbox.post(Self.frame(1))

        await inbox.close()

        #expect(await inbox.next() == nil)
    }

    @Test("an event posted after close() is ignored")
    func postAfterCloseIgnored() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        await inbox.close()

        await inbox.post(Self.quit)

        #expect(await inbox.next() == nil)
    }

    @Test("a second next() while one already waits returns nil at once")
    func secondWaiterGetsNil() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        let first = await Self.waitingNext(on: inbox)

        #expect(await inbox.next() == nil)

        await inbox.post(Self.quit)
        #expect(await first.value == Self.quit)
    }

    @Test("frames of other windows are dropped")
    func dropsOtherWindowsFrames() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        await inbox.showFrames(of: [42])

        await inbox.post(Self.frame(1, windowID: 41))
        await inbox.post(Self.frame(2))
        await inbox.post(.server(.frame(Self.image(3, windowID: 41))))

        #expect(await inbox.next() == Self.frame(2))
        // Dropped as posted, not replaced: no frame of window 41 counts.
        #expect(await inbox.counts.replaced == 0)
        #expect(await Self.readyEvent(in: inbox) == nil)
    }

    @Test("a frame of another window doesn't wake a waiting next()")
    func otherWindowDoesNotWake() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        await inbox.showFrames(of: [42])
        let waiting = await Self.waitingNext(on: inbox)

        await inbox.post(Self.frame(1, windowID: 41))
        await inbox.post(Self.quit)

        #expect(await waiting.value == Self.quit)
    }

    @Test("switching windows discards a waiting frame of the old one")
    func switchDiscards() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        await inbox.showFrames(of: [41])
        await inbox.post(Self.frame(1, windowID: 41))

        await inbox.showFrames(of: [42])

        #expect(await Self.readyEvent(in: inbox) == nil)
    }

    @Test("with no window shown, every frame is dropped, a waiting one too")
    func noWindowDropsAll() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        await inbox.post(Self.frame(1))

        await inbox.showFrames(of: [])
        await inbox.post(Self.frame(2))

        #expect(await Self.readyEvent(in: inbox) == nil)
    }

    @Test("a waiting frame of the window switched to is kept")
    func switchKeepsOwnFrame() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        await inbox.post(Self.frame(1))

        await inbox.showFrames(of: [42])

        #expect(await inbox.next() == Self.frame(1))
    }

    // MARK: - Waits and counts

    @Test("an event taken later waited from its post")
    func waitedFromPost() async {
        let stopwatch = FakeStopwatch()
        let inbox = ShowInbox(stopwatch: stopwatch)
        await inbox.post(Self.quit)
        stopwatch.advance(by: .milliseconds(250))

        #expect(await inbox.nextTimed() == TimedEvent(event: Self.quit, waited: .milliseconds(250)))
    }

    @Test("an event handed to a waiting next waited zero")
    func handedOverWaitedZero() async {
        let stopwatch = FakeStopwatch()
        let inbox = ShowInbox(stopwatch: stopwatch)
        let waiting = await Self.waitingNextTimed(on: inbox)
        stopwatch.advance(by: .seconds(1))
        await inbox.post(Self.quit)

        #expect(await waiting.value == TimedEvent(event: Self.quit, waited: .zero))
    }

    @Test("a replacing frame keeps its own stamp")
    func replacingFrameStamp() async {
        let stopwatch = FakeStopwatch()
        let inbox = ShowInbox(stopwatch: stopwatch)
        await inbox.post(Self.frame(1))
        stopwatch.advance(by: .milliseconds(100))
        await inbox.post(Self.frame(2))
        stopwatch.advance(by: .milliseconds(50))

        #expect(
            await inbox.nextTimed() == TimedEvent(event: Self.frame(2), waited: .milliseconds(50)))
        #expect(await inbox.counts.replaced == 1)
    }

    @Test("gaps in a window's sequence count as skipped by the app")
    func sequenceGaps() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        for sequence: UInt64 in [1, 2, 5, 9] {
            await inbox.post(Self.frame(sequence))
            _ = await inbox.next()
        }

        #expect(await inbox.counts.skippedByApp == 5)
    }

    @Test("a sequence that goes back or another window's frame starts counting again")
    func sequenceRestarts() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        let frames = [Self.frame(40), Self.frame(1), Self.frame(3), Self.frame(7, windowID: 43)]
        for frame in frames {
            await inbox.post(frame)
            _ = await inbox.next()
        }

        #expect(await inbox.counts.skippedByApp == 1)
    }
}
