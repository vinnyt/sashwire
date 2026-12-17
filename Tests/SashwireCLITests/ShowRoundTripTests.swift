import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Loop = ShowFlowLoopTests

// The session times the terminal's answer to a status question, asked
// after keys are typed, to show how long the SSH client holds what the
// terminal sends. The question is a pair's question 1: here a pair has
// no lead, and its question 2 never comes, as the rig's question timer
// never ends.
@Suite("Show flow: terminal round trips", .timeLimit(.minutes(1)))
struct ShowRoundTripTests {
    // Writes up to the first frame's drawing, which is the last of them.
    private static let firstFrameWrite = 4

    // Kitty: "a" pressed.
    private static let keyA = "\u{1B}[97;;97u"

    // The terminal's answer to the status question.
    private static let statusAnswer = "\u{1B}[0n"

    private static let question = Data(TerminalControl.statusQuery.utf8)

    // Types "a" and returns once it went to the app.
    private static func typeKey(_ rig: ShowRig, inputs: Int) async {
        rig.terminal.type(Self.keyA)
        await rig.waitForInputs(inputs)
    }

    // Pin: unchanged by question pairs.
    @Test("a key press asks the terminal for its status, and the answer's round trip is logged")
    func roundTripLogged() async throws {
        let rig = ShowRig()
        async let outcome = rig.run()
        await rig.showFrame()
        await Self.typeKey(rig, inputs: 1)
        await rig.terminal.waitForWrites(Self.firstFrameWrite + 1)
        #expect(rig.terminal.written.last == Self.question)

        // The question's write began before it shows as written.
        rig.stopwatch.advance(by: .milliseconds(20))
        rig.terminal.type(Self.statusAnswer)
        rig.terminal.type(ShowRig.quitKeys(.kitty))

        #expect(await outcome == ShowRig.quit)
        let summary = try #require(rig.timingLog.summaries.last)
        #expect(summary.roundTrip.samples == 1)
        #expect(summary.roundTrip.max == .milliseconds(20))
    }

    // Pin: unchanged by question pairs.
    @Test("an answer is timed from when its read returned, not from when the loop took it")
    func timedFromTheRead() async throws {
        let rig = ShowRig()
        async let outcome = rig.run()
        await rig.showFrame()
        await Self.typeKey(rig, inputs: 1)
        await rig.terminal.waitForWrites(Self.firstFrameWrite + 1)

        // The read returned at 20 ms; the loop takes it 30 ms later.
        rig.stopwatch.advance(by: .milliseconds(50))
        rig.terminal.type(Self.statusAnswer, readAt: .milliseconds(20))
        rig.terminal.type(ShowRig.quitKeys(.kitty))

        #expect(await outcome == ShowRig.quit)
        let summary = try #require(rig.timingLog.summaries.last)
        #expect(summary.roundTrip.max == .milliseconds(20))
    }

    // Pin: unchanged by question pairs. Over a congested link the
    // question's write can block until SSH drains what came before it;
    // keys must still go to the app.
    @Test("keys go on to the app while the question's write is stuck")
    func questionDoesNotBlockKeys() async {
        let rig = ShowRig(
            terminal: FakeTerminal(
                .size(ShowRig.fullSize), writing: .heldAfter(Self.firstFrameWrite)))
        async let outcome = rig.run()
        await rig.showFrame()
        rig.terminal.type(Self.keyA)
        await rig.terminal.waitForWriteAttempts(Self.firstFrameWrite + 1)

        rig.terminal.type(Self.keyA)
        await rig.waitForInputs(2)
        rig.terminal.releaseWrites()
        rig.terminal.type(ShowRig.quitKeys(.kitty))

        #expect(await outcome == ShowRig.quit)
        #expect(rig.terminal.written.dropFirst(Self.firstFrameWrite).first == Self.question)
    }

    // Pin: unchanged by question pairs.
    @Test("with no key typed nothing is asked, and an answer nobody asked for counts nothing")
    func noKeyNoQuestion() async throws {
        let rig = ShowRig()
        async let outcome = rig.run()
        await rig.showFrame()
        rig.link.push(.frame(Loop.frame(2)))
        await rig.terminal.waitForWrites(Self.firstFrameWrite + 1)
        rig.terminal.type(Self.statusAnswer)
        rig.terminal.type(ShowRig.quitKeys(.kitty))

        #expect(await outcome == ShowRig.quit)
        #expect(!rig.terminal.written.contains(Self.question))
        let summary = try #require(rig.timingLog.summaries.last)
        #expect(summary.roundTrip.isEmpty)
    }

    // Pin: unchanged by question pairs.
    @Test("at most one question is asked a second")
    func oncePerInterval() async {
        let rig = ShowRig()
        async let outcome = rig.run()
        await rig.showFrame()
        await Self.typeKey(rig, inputs: 1)
        await rig.terminal.waitForWrites(Self.firstFrameWrite + 1)
        rig.terminal.type(Self.statusAnswer)

        await Self.typeKey(rig, inputs: 2)
        rig.stopwatch.advance(by: RoundTripProbe.interval)
        await Self.typeKey(rig, inputs: 3)
        await rig.terminal.waitForWrites(Self.firstFrameWrite + 2)
        rig.terminal.type(ShowRig.quitKeys(.kitty))

        #expect(await outcome == ShowRig.quit)
        #expect(rig.terminal.written.filter { $0 == Self.question }.count == 2)
    }
}
