import Foundation
import SashwireAppCore
import SashwireCore
import Testing

@Suite("Frame sink", .timeLimit(.minutes(1)))
struct FrameSinkTests {
    @Test("a frame delivered before the session reads replaces the one waiting")
    func keepsNewestFrame() async {
        let (sink, events) = FrameSink.make()

        sink.deliver(Self.frame(1))
        sink.deliver(Self.frame(2))

        var iterator = events.makeAsyncIterator()
        #expect(await iterator.next() == .frame(Self.frame(2)))
    }

    @Test("the end of capture replaces a frame still waiting, then the stream finishes")
    func endReplacesWaitingFrame() async {
        let (sink, events) = FrameSink.make()

        sink.deliver(Self.frame(1))
        sink.end(.leftDisplay)

        #expect(await Self.collect(events) == [.ended(.leftDisplay)])
    }

    @Test("a frame delivered after capture ended is dropped, and the stream still ends")
    func endThenDeliverStillEnds() async {
        let (sink, events) = FrameSink.make()

        sink.end(.windowClosed)
        sink.deliver(Self.frame(1))

        #expect(await Self.collect(events) == [.ended(.windowClosed)])
    }

    @Test("the first reason capture ended is the one reported")
    func firstEndWins() async {
        let (sink, events) = FrameSink.make()

        sink.end(.windowClosed)
        sink.end(.failed)

        #expect(await Self.collect(events) == [.ended(.windowClosed)])
    }

    // A 1 × 1 frame of window 42 with sequence number `sequence`.
    private static func frame(_ sequence: UInt64) -> Frame {
        Frame(
            windowID: 42, sequence: sequence, width: 1, height: 1, bytesPerRow: 4,
            dirtyRects: [], pixels: Data(count: 4))
    }

    // Every event until the stream finishes.
    private static func collect(_ events: AsyncStream<CaptureEvent>) async -> [CaptureEvent] {
        var collected: [CaptureEvent] = []
        for await event in events {
            collected.append(event)
        }
        return collected
    }
}
