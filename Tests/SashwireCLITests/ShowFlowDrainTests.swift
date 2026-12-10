import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

// Reading what the terminal sent before the input modes went off, so it
// never lands on the shell prompt once the terminal's mode is restored.
@Suite("Show flow: draining on exit", .timeLimit(.minutes(1)))
struct ShowFlowDrainTests {
    // q released, from ghostty-1.4.0-macos-kitty.tsv, row "prefix ctrl+],
    // then tab, q and space"; then a left button released, from
    // ghostty-1.4.0-macos-mouse.tsv, row "left click".
    static let lateReports = "\u{1B}[113;1:3u\u{1B}[<0;326;1508m"

    @Test("late reports are read until DA1's answer, and only then is the mode restored")
    func lateReportsDrained() async {
        let rig = ShowRig(drainReply: .unanswered)
        async let outcome = rig.run()
        await rig.answerProbe(ShowRig.kittyOK)

        // Prefix, then q pressed: the same row's presses.
        rig.terminal.type(ShowRig.quitKeys(.kitty))
        await rig.terminal.waitForWrites(4)
        rig.terminal.type(Self.lateReports)
        rig.terminal.type(ShowRig.drainAnswer)

        #expect(await outcome == ShowRig.quit)
        #expect(rig.terminal.typedBeforeRestore == 4)
        #expect(rig.terminal.restoreCount == 1)
    }

    @Test("with no answer to DA1, the drain ends after 500 ms")
    func drainTimesOut() async {
        let deadline = Gate(.held)
        let rig = ShowRig(sleeper: ShowRig.sleeper(.held(deadline)), drainReply: .unanswered)
        async let outcome = rig.run()
        await rig.answerProbe()

        rig.terminal.type(ShowRig.quitKeys(.legacy))
        // The probe's timeout, the hide's, then the drain's.
        await deadline.waitForArrivals(3)
        #expect(rig.terminal.restoreCount == 0)
        deadline.release()

        #expect(await outcome == ShowRig.quit)
        // The hint's ticker sleeps too, until the cleanup cancels it.
        let timed = rig.sleeper.recorded.filter { $0 != ShownWindow.hintInterval }
        #expect(timed.sorted() == [.milliseconds(250), .milliseconds(500), .seconds(2)])
        #expect(rig.terminal.restoreCount == 1)
    }

    // The probe's answer went through the same parser, so a drain that
    // read it again would stop at once, and one with a fresh parser would
    // never see the answer.
    @Test("the drain reads on from the show's parser, so an answer split by the last read ends it")
    func drainStartsFromShowParser() async {
        let rig = ShowRig(drainReply: .unanswered)
        async let outcome = rig.run()
        await rig.answerProbe()

        // Prefix q, then the start of DA1's answer, in one read.
        rig.terminal.type(ShowRig.quitKeys(.legacy) + "\u{1B}[?6")
        await rig.terminal.waitForWrites(4)
        rig.terminal.type("2c")

        #expect(await outcome == ShowRig.quit)
        #expect(rig.terminal.typedBeforeRestore == 3)
    }

    @Test("the drain reads past reports and other events, and stops right after DA1's answer")
    func drainStopsAtAnswer() async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        let events: [ShowEvent] = [
            .input(Data(Self.lateReports.utf8)), .serverClosed, .timeout,
            .input(Data("\u{1B}[?6".utf8)), .input(Data("2c".utf8)), .input(Data("x".utf8)),
        ]
        for event in events {
            await inbox.post(event)
        }

        await ShowFlow.drain(inbox, parser: TerminalInputParser(), sleeper: FakeSleeper(.never))

        #expect(await inbox.next() == .input(Data("x".utf8)))
    }

    @Test(
        "the drain stops when the terminal's input ends or fails",
        arguments: [ShowEvent.inputClosed, .linkFailed(.terminalLost)]
    )
    func drainStopsAtInputEnd(end: ShowEvent) async {
        let inbox = ShowInbox(stopwatch: FakeStopwatch())
        for event in [.input(Data(Self.lateReports.utf8)), end, .input(Data("x".utf8))] {
            await inbox.post(event)
        }

        await ShowFlow.drain(inbox, parser: TerminalInputParser(), sleeper: FakeSleeper(.never))

        #expect(await inbox.next() == .input(Data("x".utf8)))
    }

    @Test("the drain waits 500 ms")
    func drainTimeout() {
        #expect(ShowFlow.drainTimeout == .milliseconds(500))
    }
}
