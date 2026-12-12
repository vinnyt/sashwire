import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

// The inbox keeps a frame slot per window: a window's newer frame replaces
// only its own, and the numbers it skipped are counted against its own.
@Suite("Show inbox: windows", .timeLimit(.minutes(1)))
struct ShowInboxWindowTests {
    // A key press that quits.
    private static let quit = ShowEvent.input(Data("q".utf8))

    // The frame event numbered `sequence` of window `windowID`, a 1 × 1
    // image.
    private static func frame(_ sequence: UInt64, of windowID: UInt32) -> ShowEvent {
        .frame(
            Frame(
                windowID: windowID, sequence: sequence, width: 1, height: 1, bytesPerRow: 4,
                dirtyRects: [], pixels: Data(count: 4)))
    }

    // Posts each of `events`, taking it out again before the next.
    private static func postAndTake(_ events: [ShowEvent], in inbox: ShowInbox) async {
        for event in events {
            await inbox.post(event)
            _ = await inbox.next()
        }
    }

    @Test("frames of two shown windows are both kept")
    func bothKept() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        await inbox.showFrames(of: [41, 42])
        await inbox.post(Self.frame(1, of: 41))
        await inbox.post(Self.frame(2, of: 42))

        #expect(await inbox.next() == Self.frame(1, of: 41))
        #expect(await inbox.next() == Self.frame(2, of: 42))
        #expect(await inbox.counts.replaced == 0)
    }

    @Test("a window's newer frame replaces only its own, keeping its slot's place")
    func replacesOwn() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        await inbox.post(Self.frame(1, of: 42))
        await inbox.post(Self.frame(2, of: 41))
        await inbox.post(Self.frame(3, of: 42))

        #expect(await inbox.next() == Self.frame(3, of: 42))
        #expect(await inbox.next() == Self.frame(2, of: 41))
        #expect(await inbox.counts.replaced == 1)
    }

    @Test("other events still come before every waiting frame")
    func eventsFirst() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        await inbox.post(Self.frame(1, of: 41))
        await inbox.post(Self.quit)
        await inbox.post(Self.frame(2, of: 42))

        var taken: [ShowEvent?] = []
        for _ in 0..<3 {
            taken.append(await inbox.next())
        }
        #expect(taken == [Self.quit, Self.frame(1, of: 41), Self.frame(2, of: 42)])
    }

    @Test("leaving one of two windows drops only its waiting frame")
    func leaveOne() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        await inbox.post(Self.frame(1, of: 41))
        await inbox.post(Self.frame(2, of: 42))
        await inbox.showFrames(of: [42])

        #expect(await inbox.next() == Self.frame(2, of: 42))
        // Had window 41's frame still been waiting, it would come first.
        await inbox.post(Self.frame(5, of: 42))
        #expect(await inbox.next() == Self.frame(5, of: 42))
    }

    @Test("each window counts the numbers it skipped")
    func perWindowGaps() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        await inbox.showFrames(of: [42, 43])
        let frames = [
            Self.frame(1, of: 42), Self.frame(1, of: 43), Self.frame(3, of: 42),
            Self.frame(4, of: 43),
        ]
        await Self.postAndTake(frames, in: inbox)

        #expect(await inbox.counts.skippedByApp == 3)
    }

    // Frame 4 comes while window 42 isn't shown, so it is dropped; had the
    // window's numbers been kept, frame 6 would count 4 and 5 as skipped.
    @Test("a window shown again counts from its new frames, its late ones dropped")
    func shownAgain() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        await inbox.showFrames(of: [42])
        await Self.postAndTake([Self.frame(1, of: 42), Self.frame(3, of: 42)], in: inbox)
        await inbox.showFrames(of: [])
        await inbox.post(Self.frame(4, of: 42))
        await inbox.showFrames(of: [42])
        await inbox.post(Self.frame(6, of: 42))

        #expect(await inbox.next() == Self.frame(6, of: 42))
        #expect(await inbox.counts.skippedByApp == 1)
        #expect(await inbox.counts.replaced == 0)
    }

    @Test("while frames are held, each window's newest waits, and all come out on release")
    func held() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        await inbox.holdFrames()
        await inbox.post(Self.frame(1, of: 41))
        await inbox.post(Self.frame(2, of: 42))
        await inbox.post(Self.frame(3, of: 41))
        await inbox.releaseFrames()

        #expect(await inbox.next() == Self.frame(3, of: 41))
        #expect(await inbox.next() == Self.frame(2, of: 42))
    }
}
