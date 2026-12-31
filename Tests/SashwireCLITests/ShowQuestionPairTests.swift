import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Loop = ShowFlowLoopTests

// A key typed in a shown window asks the terminal two status questions,
// `RoundTripProbe.pairSpacing` apart, after a lead. Frames never wait for
// them, and quitting stops a pair still waiting, so no question follows
// the cleanup's DA1 query: its answer would reach the shell.
@Suite("Show flow: question pairs", .timeLimit(.minutes(1)))
struct ShowQuestionPairTests {
    // Writes up to the first frame's drawing, which is the last of them.
    private static let firstFrameWrite = 4

    // Kitty: "a" pressed.
    private static let keyA = "\u{1B}[97;;97u"

    private static let question = Data(TerminalControl.statusQuery.utf8)

    // The terminal's answer to a status question.
    private static let answer = "\u{1B}[0n"

    // A show whose pairs wait `lead`, then their spacing, on a timer the
    // test steps.
    private static func rig(lead: Duration) -> ShowRig {
        ShowRig(questionTimer: FakeSleeper(.stepped), questionLead: lead)
    }

    // Shows a window, types "a" and returns once the pair's first wait
    // has begun.
    private static func typeKey(_ rig: ShowRig) async {
        await rig.showFrame()
        rig.terminal.type(Self.keyA)
        await rig.questionTimer.waitForPark()
    }

    @Test("a key asks a pair")
    func keyAsksPair() async {
        let rig = Self.rig(lead: .milliseconds(7))
        async let outcome = rig.run()
        await Self.typeKey(rig)
        #expect(rig.questionTimer.recorded == [.milliseconds(7)])

        rig.stopwatch.advance(by: .milliseconds(7))
        rig.questionTimer.advance()
        await rig.questionTimer.waitForPark()
        rig.stopwatch.advance(by: .milliseconds(10))
        rig.questionTimer.advance()
        await rig.terminal.waitForWrites(Self.firstFrameWrite + 2)

        #expect(rig.questionTimer.recorded == [.milliseconds(7), .milliseconds(10)])
        #expect(Array(rig.terminal.written.suffix(2)) == [Self.question, Self.question])
        rig.terminal.type(ShowRig.quitKeys(.kitty))
        #expect(await outcome == ShowRig.quit)
    }

    // The pair is stopped, not just left waiting: its lead's sleep is
    // cancelled.
    @Test("quitting during the lead writes no question")
    func quitInLead() async {
        let rig = Self.rig(lead: .milliseconds(7))
        async let outcome = rig.run()
        await Self.typeKey(rig)

        rig.terminal.type(ShowRig.quitKeys(.kitty))

        #expect(await outcome == ShowRig.quit)
        await rig.questionTimer.waitForCancellations(1)
        #expect(!rig.terminal.written.contains(Self.question))
    }

    @Test("quitting during the spacing writes question 1 only, before the cleanup's DA1 query")
    func quitInSpacing() async throws {
        let rig = Self.rig(lead: .zero)
        async let outcome = rig.run()
        await Self.typeKey(rig)

        rig.terminal.type(ShowRig.quitKeys(.kitty))

        #expect(await outcome == ShowRig.quit)
        await rig.questionTimer.waitForCancellations(1)
        let written = rig.terminal.written
        let query = Data(TerminalControl.deviceAttributesQuery.utf8)
        let leave = try #require(written.lastIndex { $0.range(of: query) != nil })
        #expect(written.filter { $0 == Self.question }.count == 1)
        #expect(!written[(leave + 1)...].contains { $0.range(of: Self.question) != nil })
    }

    @Test("a frame during the spacing is drawn before question 2")
    func frameInSpacing() async {
        let rig = Self.rig(lead: .zero)
        async let outcome = rig.run()
        await Self.typeKey(rig)

        rig.link.push(.frame(Loop.frame(2)))
        await rig.terminal.waitForWrites(Self.firstFrameWrite + 2)
        rig.questionTimer.advance()
        await rig.terminal.waitForWrites(Self.firstFrameWrite + 3)

        let pair = Array(rig.terminal.written[Self.firstFrameWrite...].prefix(3))
        #expect(pair.first == Self.question)
        #expect(pair.dropFirst().first != Self.question)
        #expect(pair.last == Self.question)
        rig.terminal.type(ShowRig.quitKeys(.kitty))
        #expect(await outcome == ShowRig.quit)
    }

    // Runs a pair with the given lead through both questions' writes,
    // question 2's `spacing` after question 1's: more than 10 ms when its
    // timer wakes late.
    private static func askPair(
        _ rig: ShowRig, lead: Duration, spacing: Duration = .milliseconds(10)
    ) async {
        await Self.typeKey(rig)
        rig.stopwatch.advance(by: lead)
        rig.questionTimer.advance()
        await rig.questionTimer.waitForPark()
        rig.stopwatch.advance(by: spacing)
        rig.questionTimer.advance()
        await rig.terminal.waitForWrites(Self.firstFrameWrite + 2)
    }

    @Test("a pair's gap is logged")
    func gapLogged() async throws {
        let rig = Self.rig(lead: .milliseconds(7))
        async let outcome = rig.run()
        await Self.askPair(rig, lead: .milliseconds(7))

        rig.terminal.type(Self.answer, readAt: .milliseconds(30))
        rig.terminal.type(Self.answer, readAt: .milliseconds(41))
        rig.terminal.type(ShowRig.quitKeys(.kitty))

        #expect(await outcome == ShowRig.quit)
        let summary = try #require(rig.timingLog.summaries.last)
        #expect(summary.roundTrip.max == .milliseconds(23))
        #expect(summary.pairGaps.min == .milliseconds(11))
        #expect(summary.pairGaps.max == .milliseconds(11))
    }

    @Test("one read holding both answers logs a zero gap")
    func oneReadZeroGap() async throws {
        let rig = Self.rig(lead: .milliseconds(7))
        async let outcome = rig.run()
        await Self.askPair(rig, lead: .milliseconds(7))

        rig.terminal.type(Self.answer + Self.answer, readAt: .milliseconds(30))
        rig.terminal.type(ShowRig.quitKeys(.kitty))

        #expect(await outcome == ShowRig.quit)
        let summary = try #require(rig.timingLog.summaries.last)
        #expect(summary.pairGaps.samples == 1)
        #expect(summary.pairGaps.max == .zero)
    }

    @Test("a spoiled pair logs its round trip and no gap")
    func spoiledNoGap() async throws {
        let rig = Self.rig(lead: .zero)
        async let outcome = rig.run()
        await Self.typeKey(rig)
        rig.link.push(.frame(Loop.frame(2)))
        await rig.terminal.waitForWrites(Self.firstFrameWrite + 2)
        rig.questionTimer.advance()
        await rig.terminal.waitForWrites(Self.firstFrameWrite + 3)

        rig.terminal.type(Self.answer, readAt: .milliseconds(30))
        rig.terminal.type(Self.answer, readAt: .milliseconds(41))
        rig.terminal.type(ShowRig.quitKeys(.kitty))

        #expect(await outcome == ShowRig.quit)
        let summary = try #require(rig.timingLog.summaries.last)
        #expect(summary.roundTrip.samples == 1)
        #expect(summary.pairGaps.isEmpty)
    }

    // Answers 20 ms apart would look held; questions that far apart say
    // nothing about holding.
    @Test("a pair asked 12 ms apart is not logged")
    func lateNotLogged() async throws {
        let rig = Self.rig(lead: .milliseconds(7))
        async let outcome = rig.run()
        await Self.askPair(rig, lead: .milliseconds(7), spacing: .milliseconds(12))

        rig.terminal.type(Self.answer, readAt: .milliseconds(30))
        rig.terminal.type(Self.answer, readAt: .milliseconds(50))
        rig.terminal.type(ShowRig.quitKeys(.kitty))

        #expect(await outcome == ShowRig.quit)
        let summary = try #require(rig.timingLog.summaries.last)
        #expect(summary.roundTrip.samples == 1)
        #expect(!summary.line.contains("answer pair gaps"))
    }

    @Test("a pair asked 11 ms apart is logged")
    func elevenLogged() async throws {
        let rig = Self.rig(lead: .milliseconds(7))
        async let outcome = rig.run()
        await Self.askPair(rig, lead: .milliseconds(7), spacing: .milliseconds(11))

        rig.terminal.type(Self.answer, readAt: .milliseconds(30))
        rig.terminal.type(Self.answer, readAt: .milliseconds(50))
        rig.terminal.type(ShowRig.quitKeys(.kitty))

        #expect(await outcome == ShowRig.quit)
        let summary = try #require(rig.timingLog.summaries.last)
        #expect(summary.pairGaps.samples == 1)
        #expect(summary.pairGaps.max == .milliseconds(20))
    }
}
