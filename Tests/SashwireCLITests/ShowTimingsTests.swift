import Foundation
import SashwireCore
import Testing

@testable import SashwireCLI

@Suite("Show timings")
struct ShowTimingsTests {
    // No frames replaced or skipped.
    private static let noCounts = InboxCounts(replaced: 0, skippedByApp: 0)

    // A key press that waited `waited` in the inbox.
    private static func input(waited: Duration) -> TimedEvent {
        TimedEvent(event: .input(Data("a".utf8)), waited: waited)
    }

    // A frame written as `bytes` bytes, which reached the inbox at
    // `arrivedAt` and whose write ended at `writtenAt`, stopwatch readings.
    private static func written(
        width: Int = 10, height: Int = 10, bytes: Int = 100, encode: Duration = .milliseconds(1),
        write: Duration = .milliseconds(1), arrivedAt: Duration = .zero,
        writtenAt: Duration = .zero
    ) -> FrameRecord {
        FrameRecord(
            width: width, height: height, bytes: bytes, encode: encode, write: write,
            arrivedAt: arrivedAt, writtenAt: writtenAt)
    }

    // A frame that reached the inbox at `arrived` ms and was written by
    // `written` ms.
    private static func frame(arrived: Int, written: Int) -> FrameRecord {
        Self.written(arrivedAt: .milliseconds(arrived), writtenAt: .milliseconds(written))
    }

    // A key press read at `read` ms and sent to the app at `sent` ms, or
    // at once.
    private static func key(_ timings: inout ShowTimings, read: Int, sent: Int? = nil) {
        timings.keySent(readAt: .milliseconds(read), sentAt: .milliseconds(sent ?? read))
    }

    // The key-to-picture times of everything `timings` got.
    private static func keyTimes(_ timings: ShowTimings) throws -> DurationStats {
        try #require(timings.finalSummary(at: .seconds(5), counts: Self.noCounts)).keyToPicture
    }

    // A frame that waited `waited` in the inbox.
    private static func frame(waited: Duration) -> TimedEvent {
        let image = Frame(
            windowID: 42, sequence: 1, width: 1, height: 1, bytesPerRow: 4, dirtyRects: [],
            pixels: Data(count: 4))
        return TimedEvent(event: .frame(image), waited: waited)
    }

    @Test("no summary before 5 seconds")
    func notDueYet() {
        var timings = ShowTimings(start: .zero)
        timings.frameDrawn(Self.written())

        #expect(timings.dueSummary(at: .milliseconds(4999), counts: Self.noCounts) == nil)
    }

    @Test("a due summary adds up the period and starts the next")
    func dueSummary() throws {
        var timings = ShowTimings(start: .zero)
        timings.frameDrawn(
            Self.written(
                width: 1512, height: 980, bytes: 9_000_000, encode: .milliseconds(40),
                write: .milliseconds(100)))
        timings.frameDrawn(
            Self.written(
                width: 1512, height: 980, bytes: 9_400_000, encode: .milliseconds(42),
                write: .milliseconds(160)))
        timings.taken(Self.input(waited: .milliseconds(95)))
        let counts = InboxCounts(replaced: 4, skippedByApp: 12)

        let due = timings.dueSummary(at: .seconds(5), counts: counts)
        let summary = try #require(due)

        #expect(
            summary.line
                == "5.0 s: frames drawn 2, skipped here 4, skipped by app 12, last 1512×980 px, "
                + "sent 18.4 MB; encode avg 41 ms, max 42 ms; write avg 130 ms, max 160 ms; "
                + "input wait avg 95 ms, max 95 ms")
        #expect(timings.dueSummary(at: .seconds(10), counts: counts) == nil)
    }

    @Test("counts are reported as the change since the last summary")
    func countsAreDeltas() throws {
        var timings = ShowTimings(start: .zero)
        timings.taken(Self.input(waited: .zero))
        _ = timings.dueSummary(at: .seconds(5), counts: InboxCounts(replaced: 4, skippedByApp: 12))
        timings.taken(Self.input(waited: .zero))

        let due = timings.dueSummary(
            at: .seconds(10), counts: InboxCounts(replaced: 6, skippedByApp: 12))
        let summary = try #require(due)

        #expect(summary.skippedHere == 2)
        #expect(summary.skippedByApp == 0)
    }

    @Test("a summary with only input leaves out frame parts")
    func inputOnly() throws {
        var timings = ShowTimings(start: .zero)
        timings.taken(Self.input(waited: .milliseconds(2)))

        let due = timings.dueSummary(at: .seconds(5), counts: Self.noCounts)
        let summary = try #require(due)

        #expect(
            summary.line
                == "5.0 s: frames drawn 0, skipped here 0, skipped by app 0, sent 0.0 MB; "
                + "input wait avg 2 ms, max 2 ms")
    }

    // The line is kept on disk. A count of inputs, of key presses, or of
    // the round trips asked after them would show how many keys were
    // typed, such as a password's length. Here three of each, and
    // one frame drawn for them all.
    @Test("a summary's line names no input or key count")
    func noInputCounts() throws {
        var timings = ShowTimings(start: .zero)
        for read in [100, 150, 200] {
            timings.taken(Self.input(waited: .milliseconds(2)))
            Self.key(&timings, read: read)
            timings.roundTrip(.milliseconds(5))
        }
        timings.frameDrawn(Self.frame(arrived: 250, written: 260))

        let summary = try #require(timings.finalSummary(at: .seconds(5), counts: Self.noCounts))

        #expect(
            summary.line
                == "5.0 s: frames drawn 1, skipped here 0, skipped by app 0, last 10×10 px, "
                + "sent 0.0 MB; encode avg 1 ms, max 1 ms; write avg 1 ms, max 1 ms; "
                + "input wait avg 2 ms, max 2 ms; key to picture avg 110 ms, max 160 ms; "
                + "terminal round trips min 5 ms, avg 5 ms, max 5 ms")
    }

    @Test("a long idle gap then one input gives one summary of the whole gap")
    func idleGap() throws {
        var timings = ShowTimings(start: .zero)
        #expect(timings.dueSummary(at: .seconds(60), counts: Self.noCounts) == nil)
        timings.taken(Self.input(waited: .zero))

        let due = timings.dueSummary(at: .seconds(66), counts: Self.noCounts)
        let summary = try #require(due)

        #expect(summary.period == .seconds(6))
    }

    @Test("the final summary reports a short period and is nil when nothing happened")
    func finalSummary() {
        var timings = ShowTimings(start: .zero)
        timings.taken(Self.input(waited: .zero))

        #expect(
            timings.finalSummary(at: .milliseconds(1200), counts: Self.noCounts)?.period
                == .milliseconds(1200))
        #expect(
            ShowTimings(start: .zero).finalSummary(at: .seconds(3), counts: Self.noCounts) == nil)
    }

    @Test("a frame's wait is reported")
    func frameWait() throws {
        var timings = ShowTimings(start: .zero)
        timings.taken(Self.frame(waited: .milliseconds(120)))

        let due = timings.dueSummary(at: .seconds(5), counts: Self.noCounts)
        let summary = try #require(due)

        #expect(summary.line.contains("; frame wait avg 120 ms, max 120 ms"))
    }

    // Key to picture: from a key press reaching Sashwire to the end of the
    // write of the first frame that reached Sashwire after the key went to
    // the app.
    @Test("a key's time runs from its read to the end of the next frame's write")
    func keyToPicture() throws {
        var timings = ShowTimings(start: .zero)
        Self.key(&timings, read: 90, sent: 100)
        timings.frameDrawn(Self.frame(arrived: 150, written: 230))

        let summary = try #require(timings.finalSummary(at: .seconds(1), counts: Self.noCounts))

        #expect(summary.keyToPicture.samples == 1)
        #expect(summary.keyToPicture.max == .milliseconds(140))
        #expect(summary.line.hasSuffix("; key to picture avg 140 ms, max 140 ms"))
    }

    // It can be drawn after the key, waiting behind a write, or be the
    // last frame drawn again, but it shows nothing typed.
    @Test("a frame that arrived before the key went to the app doesn't answer it")
    func frameBeforeKey() throws {
        var timings = ShowTimings(start: .zero)
        Self.key(&timings, read: 90, sent: 100)
        timings.frameDrawn(Self.frame(arrived: 95, written: 140))
        timings.frameDrawn(Self.frame(arrived: 100, written: 180))
        timings.frameDrawn(Self.frame(arrived: 210, written: 260))

        let times = try Self.keyTimes(timings)

        #expect(times.samples == 1)
        #expect(times.max == .milliseconds(170))
    }

    @Test("each key before a picture counts on its own")
    func eachKeyCounts() throws {
        var timings = ShowTimings(start: .zero)
        Self.key(&timings, read: 100)
        Self.key(&timings, read: 150)
        timings.frameDrawn(Self.frame(arrived: 200, written: 250))
        timings.frameDrawn(Self.frame(arrived: 300, written: 350))

        let times = try Self.keyTimes(timings)

        #expect(times.samples == 2)
        #expect(times.max == .milliseconds(150))
        #expect(times.total == .milliseconds(250))
    }

    // The second key goes to the app while the first key's picture is
    // written; its record is added only after that.
    @Test("a key typed while a picture is written waits for the next one")
    func keyDuringWrite() throws {
        var timings = ShowTimings(start: .zero)
        Self.key(&timings, read: 0)
        Self.key(&timings, read: 100)
        timings.frameDrawn(Self.frame(arrived: 10, written: 150))
        timings.frameDrawn(Self.frame(arrived: 150, written: 290))

        let times = try Self.keyTimes(timings)

        #expect(times.samples == 2)
        #expect(times.max == .milliseconds(190))
    }

    // Page Down over a slow link: the picture arrives at once, but its
    // write takes over a second.
    @Test("a picture that arrives in time counts however long its write takes")
    func slowWriteCounts() throws {
        var timings = ShowTimings(start: .zero)
        Self.key(&timings, read: 0)
        timings.frameDrawn(Self.frame(arrived: 40, written: 1140))

        #expect(try Self.keyTimes(timings).max == .milliseconds(1140))
    }

    // A key that changes nothing on screen gets no picture of its own; a
    // later, unrelated change mustn't be taken for its answer.
    @Test("a key with no picture arriving within a second is dropped")
    func unansweredKeyDropped() throws {
        var timings = ShowTimings(start: .zero)
        Self.key(&timings, read: 100)
        timings.frameDrawn(Self.frame(arrived: 1101, written: 1200))
        Self.key(&timings, read: 2400)
        timings.frameDrawn(Self.frame(arrived: 2500, written: 2540))

        let times = try Self.keyTimes(timings)

        #expect(times.samples == 1)
        #expect(times.max == .milliseconds(140))
    }

    @Test("a picture arriving exactly a second after the key answers it")
    func windowEdge() throws {
        var timings = ShowTimings(start: .zero)
        Self.key(&timings, read: 0)
        timings.frameDrawn(Self.frame(arrived: 1000, written: 1010))

        #expect(try Self.keyTimes(timings).samples == 1)
    }

    // Keys that change nothing, typed for a long time, mustn't pile up.
    @Test("at most the latest keys wait for a picture")
    func waitingKeysBounded() throws {
        var timings = ShowTimings(start: .zero)
        for read in 0...ShowTimings.maxWaitingKeys {
            Self.key(&timings, read: read)
        }
        timings.frameDrawn(Self.frame(arrived: 500, written: 500))

        let times = try Self.keyTimes(timings)

        #expect(times.samples == ShowTimings.maxWaitingKeys)
        #expect(times.max == .milliseconds(499))
    }

    @Test("with no key answered, the summary leaves out key to picture")
    func noKeysNoPart() throws {
        var timings = ShowTimings(start: .zero)
        timings.frameDrawn(Self.written())

        let summary = try #require(timings.finalSummary(at: .seconds(1), counts: Self.noCounts))

        #expect(!summary.line.contains("key to picture"))
    }

    @Test("terminal round trips are summed up with their shortest")
    func roundTrips() throws {
        var timings = ShowTimings(start: .zero)
        timings.roundTrip(.milliseconds(3))
        timings.roundTrip(.milliseconds(23))
        timings.roundTrip(.milliseconds(13))

        let summary = try #require(timings.finalSummary(at: .seconds(1), counts: Self.noCounts))

        #expect(summary.roundTrip.min == .milliseconds(3))
        #expect(summary.line.hasSuffix("; terminal round trips min 3 ms, avg 13 ms, max 23 ms"))
    }

    @Test("with no round trip, the summary leaves it out")
    func noRoundTrips() throws {
        var timings = ShowTimings(start: .zero)
        timings.frameDrawn(Self.written())

        let summary = try #require(timings.finalSummary(at: .seconds(1), counts: Self.noCounts))

        #expect(!summary.line.contains("round trip"))
    }
}
