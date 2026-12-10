import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Loop = ShowFlowLoopTests

@Suite("Show flow: timings", .timeLimit(.minutes(1)))
struct ShowTimingLogTests {
    // Writes before a frame is drawn: the probe, entering the session and
    // the title row. The first frame's drawing is the next one.
    private static let firstFrameWrite = 4

    @Test("a session's activity is logged once when it ends before 5 seconds")
    func loggedOnceAtEnd() async throws {
        let rig = ShowRig()
        async let outcome = rig.run()
        await rig.answerProbe()
        rig.link.push(.frame(Loop.frame(1)))
        await rig.terminal.waitForWrites(Self.firstFrameWrite)
        rig.terminal.type(ShowRig.quitKeys(.legacy))

        #expect(await outcome == ShowRig.quit)
        let summaries = rig.timingLog.summaries
        #expect(summaries.count == 1)
        let summary = try #require(summaries.first)
        #expect(summary.framesDrawn == 1)
        #expect(summary.lastWidth == 16)
        #expect(summary.lastHeight == 10)
        #expect(summary.bytesSent == (try Loop.drawing(Loop.frame(1))).count)
    }

    // A frame is counted in the loop's first turn after its write ends.
    // Frame 2 leaves the inbox only once frame 1 is written, so by the time
    // frame 2's write is done, frame 1 is counted or about to be, before
    // the clock moves on.
    @Test("a summary is logged during the session once 5 seconds pass")
    func loggedWhenDue() async throws {
        let rig = ShowRig()
        async let outcome = rig.run()
        await rig.answerProbe()
        rig.link.push(.frame(Loop.frame(1)))
        await rig.terminal.waitForWrites(Self.firstFrameWrite)
        rig.link.push(.frame(Loop.frame(2)))
        await rig.terminal.waitForWrites(Self.firstFrameWrite + 1)

        rig.stopwatch.advance(by: ShowTimings.interval)
        rig.link.push(.frame(Loop.frame(3)))
        await rig.timingLog.wait(count: 1)
        rig.terminal.type(ShowRig.quitKeys(.legacy))

        #expect(await outcome == ShowRig.quit)
        let first = try #require(rig.timingLog.summaries.first)
        #expect(first.framesDrawn >= 1)
    }

    // Kitty keys: "a" down, then up, both before the next picture; the
    // stopwatch moves 30 ms before it. Only the press is timed: a release
    // timed too would be a second sample.
    @Test("a key press's time to its picture is logged")
    func keyToPicture() async throws {
        let rig = ShowRig()
        async let outcome = rig.run()
        await rig.showFrame()
        rig.terminal.type("\u{1B}[97;;97u\u{1B}[97;1:3u")
        await rig.waitForInputs(2)

        rig.stopwatch.advance(by: .milliseconds(30))
        rig.link.push(.frame(Loop.frame(2)))
        let second = try Loop.drawing(Loop.frame(2), since: Loop.frame(1))
        await rig.terminal.waitForWrite { $0 == second }
        rig.terminal.type(ShowRig.quitKeys(.kitty))

        #expect(await outcome == ShowRig.quit)
        let summary = try #require(rig.timingLog.summaries.last)
        #expect(summary.keyToPicture.samples == 1)
        #expect(summary.keyToPicture.max == .milliseconds(30))
    }

    @Test("a session that drew nothing and read no input logs nothing")
    func idleSessionLogsNothing() async {
        let rig = ShowRig()
        async let outcome = rig.run()
        await rig.answerProbe()
        rig.terminal.raise(.terminate)

        #expect(await outcome == ShowRig.failure(""))
        #expect(rig.timingLog.summaries.isEmpty)
    }

    @Test("the log never holds the window's title")
    func noTitles() async {
        let rig = ShowRig()
        async let outcome = rig.run()
        await rig.answerProbe()
        rig.link.push(.frame(Loop.frame(1)))
        await rig.terminal.waitForWrites(Self.firstFrameWrite)
        rig.terminal.type(ShowRig.quitKeys(.legacy))

        #expect(await outcome == ShowRig.quit)
        #expect(!rig.timingLog.summaries.isEmpty)
        for summary in rig.timingLog.summaries {
            for name in [ShowRig.title, "GitHub", "Safari"] {
                #expect(!summary.line.contains(name))
            }
        }
    }
}
