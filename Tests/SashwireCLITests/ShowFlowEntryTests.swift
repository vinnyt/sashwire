import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

@Suite("Show flow: detection and entry", .timeLimit(.minutes(1)))
struct ShowFlowEntryTests {
    typealias Rig = ShowRig

    // The probe written when the terminal reports its pixels.
    static let probe = KittyProbe(cellSize: .skip).query

    // The writes that start the session for window 42 of Safari, in a
    // terminal with legacy keys and cell mouse reports.
    static let sessionWrites = [
        probe, TerminalControl.enterSession + TerminalControl.enableInput(Rig.legacy),
        TerminalControl.titleRow(Rig.title, columns: 80),
    ]

    // A 24 × 80 terminal that doesn't report its pixels.
    static let noPixels = TerminalWindowSize(rows: 24, columns: 80, pixelWidth: 0, pixelHeight: 0)

    @Test("after the probe the session starts, then the app is told who asks and what to show")
    func entersSessionAfterProbe() async {
        let rig = Rig()
        async let outcome = rig.run()

        await rig.answerProbe()
        rig.terminal.type(Rig.quitKeys(.legacy))

        #expect(await outcome == Rig.quit)
        #expect(rig.writtenText == Self.sessionWrites + [Rig.leave])
        #expect(
            Array(rig.link.sent.prefix(4)) == [
                .hello(.current), .listRequest(1), .clientInfo(ClientInfo(sshClient: "10.0.0.12")),
                .show(Rig.pane),
            ])
    }

    @Test("Ctrl-C during the probe quits without starting the session")
    func ctrlCDuringDetectionQuits() async {
        let rig = Rig()
        async let outcome = rig.run()

        await rig.terminal.waitForWrites(1)
        rig.terminal.type("\u{3}")

        #expect(await outcome == Rig.quit)
        #expect(rig.writtenText == [Self.probe])
        #expect(!rig.link.sent.contains(where: Rig.isShow))
        #expect(rig.link.closeCount == 1)
        #expect(rig.terminal.restoreCount == 1)
    }

    @Test("an answer split across reads is understood")
    func answerSplitAcrossReads() async {
        let rig = Rig()
        async let outcome = rig.run()

        await rig.terminal.waitForWrites(1)
        rig.terminal.type("\u{1B}_Gi=31;O")
        rig.terminal.type("K\u{1B}\\\u{1B}[?6")
        rig.terminal.type("2c")
        await rig.waitForShow()
        rig.terminal.type(Rig.quitKeys(.legacy))

        #expect(await outcome == Rig.quit)
        #expect(rig.writtenText == Self.sessionWrites + [Rig.leave])
    }

    @Test("a terminal that answers DA1 without accepting the graphics query has no Kitty graphics")
    func noKittyGraphics() async {
        let rig = Rig()
        async let outcome = rig.run()

        await rig.terminal.waitForWrites(1)
        rig.terminal.type("\u{1B}[?62c")

        #expect(await outcome == Rig.failure(CLIFailure.noKittyGraphics.message))
        #expect(rig.writtenText == [Self.probe])
        #expect(!rig.link.sent.contains(where: Rig.isShow))
        #expect(rig.terminal.restoreCount == 1)
    }

    @Test("no answer within 2 seconds counts as no Kitty graphics")
    func detectionTimeout() async {
        let rig = Rig(sleeper: FakeSleeper(.immediate))

        let outcome = await rig.run()

        #expect(outcome == Rig.failure(CLIFailure.noKittyGraphics.message))
        #expect(rig.sleeper.recorded == [.seconds(2)])
        #expect(rig.terminal.restoreCount == 1)
    }

    @Test("the probe's timeout is cancelled once the terminal has answered")
    func timeoutCancelledAfterDetection() async {
        let rig = Rig()
        async let outcome = rig.run()

        await rig.answerProbe()
        await rig.sleeper.waitForCancellations(1)
        // Counted now: the hint's ticker's sleep and the hide's and the
        // drain's timeouts, cancelled later, count too.
        let cancelledByAnswer = rig.sleeper.cancelledCount
        rig.terminal.type(Rig.quitKeys(.legacy))

        #expect(await outcome == Rig.quit)
        #expect(cancelledByAnswer == 1)
        await rig.sleeper.waitForCancellations(4)
        #expect(rig.sleeper.cancelledCount == 4)
    }

    @Test("a terminal that reports no pixels is asked for its cell size")
    func cellSizeQueriedWhenPixelsZero() async {
        let rig = Rig(terminal: FakeTerminal(.size(Self.noPixels)))
        async let outcome = rig.run()

        await rig.terminal.waitForWrites(1)
        rig.terminal.type("\u{1B}_Gi=31;OK\u{1B}\\\u{1B}[6;20;10t\u{1B}[?62c")
        await rig.waitForShow()
        rig.terminal.type(Rig.quitKeys(.legacy))

        #expect(await outcome == Rig.quit)
        #expect(rig.writtenText.first == KittyProbe(cellSize: .ask).query)
        #expect(rig.link.sent.contains(.show(Rig.pane)))
    }

    @Test("a terminal that reports neither pixels nor a cell size can't be drawn in")
    func cellSizeMissing() async {
        let rig = Rig(terminal: FakeTerminal(.size(Self.noPixels)))
        async let outcome = rig.run()

        await rig.terminal.waitForWrites(1)
        rig.terminal.type(Rig.ok)

        #expect(await outcome == Rig.failure("couldn't read the terminal's cell size in pixels."))
        #expect(rig.writtenText == [KittyProbe(cellSize: .ask).query])
        #expect(rig.terminal.restoreCount == 1)
    }

    @Test("without a terminal nothing is changed")
    func notATerminal() async {
        let rig = Rig(terminal: FakeTerminal(.notATerminal))

        let outcome = await rig.run()

        #expect(outcome == Rig.failure(CLIFailure.noTerminal.message))
        #expect(rig.terminal.rawModeCount == 0)
        #expect(rig.terminal.written.isEmpty)
        #expect(rig.link.closeCount == 1)
    }

    @Test("a terminal that can't enter raw mode isn't restored")
    func rawModeFailure() async {
        let rig = Rig(terminal: FakeTerminal(.size(Rig.fullSize), rawMode: .fails))

        let outcome = await rig.run()

        #expect(outcome == Rig.failure(CLIFailure.noTerminal.message))
        #expect(rig.terminal.restoreCount == 0)
        #expect(rig.terminal.written.isEmpty)
    }

    @Test("a terminal too small for a pane at the start is an error")
    func terminalTooSmallAtStart() async {
        let small = TerminalWindowSize(rows: 2, columns: 8, pixelWidth: 80, pixelHeight: 40)
        let rig = Rig(terminal: FakeTerminal(.size(small)))
        async let outcome = rig.run()

        await rig.terminal.waitForWrites(1)
        rig.terminal.type(Rig.ok)

        #expect(
            await outcome
                == Rig.failure(
                    "the terminal is too small. Make it at least 10 columns by 3 rows."))
        #expect(rig.writtenText == [Self.probe])
        #expect(!rig.link.sent.contains(where: Rig.isShow))
        #expect(rig.terminal.restoreCount == 1)
    }

    @Test("a window title with escape sequences reaches the title row inert")
    func hostileTitleInert() async {
        let rig = Rig(apps: [AppFixtures.safari(title: "\u{1B}]52;c;ZXZpbA==\u{07}")])
        async let outcome = rig.run()

        await rig.answerProbe()
        rig.terminal.type(Rig.quitKeys(.legacy))

        #expect(await outcome == Rig.quit)
        #expect(rig.writtenText.dropFirst(2).first == "\u{1B}[1;1H\u{1B}[2KSafari — ]52;c;ZXZpbA==")
    }

    @Test("an app with no window on screen is reported before the terminal is touched")
    func unknownApp() async {
        let rig = Rig()

        let outcome = await rig.run("Firefox")

        #expect(
            outcome
                == Rig.failure(
                    "no app named 'Firefox' has a window on screen. Run 'sashwire list'."))
        #expect(rig.terminal.rawModeCount == 0)
        #expect(rig.link.closeCount == 1)
    }

    @Test("a window id shows that window")
    func windowIDTarget() async {
        let rig = Rig(apps: [AppFixtures.safari, AppFixtures.notes(7, "Groceries")])
        async let outcome = rig.run("7")

        await rig.answerProbe()
        rig.terminal.type(Rig.quitKeys(.legacy))

        #expect(await outcome == Rig.quit)
        #expect(
            rig.link.sent.contains(.show(PaneSize(windowID: 7, pixelWidth: 800, pixelHeight: 460))))
        #expect(
            rig.writtenText.dropFirst(2).first
                == TerminalControl.titleRow("Notes — Groceries", columns: 80))
    }

    @Test("a failed connection to the app is reported")
    func connectFailure() async {
        let terminal = FakeTerminal(.size(Rig.fullSize))
        let environment = CLIEnvironment(
            transport: FakeTransport([], then: .failed), runner: FakeRunner([]),
            sleeper: FakeSleeper(.never), answerTimer: FakeSleeper(.never),
            questionTimer: FakeSleeper(.never), questionLead: FixedQuestionLead(.zero),
            stopwatch: FakeStopwatch(),
            timingLog: RecordingTimingLog(), terminal: terminal,
            sshConnection: nil,
            resolvedExecutable: nil, userID: EnvironmentFixtures.userID)

        let outcome = await CLIRunner.run(["show", "Safari"], environment: environment)

        #expect(outcome == Rig.failure("lost the connection to Sashwire.app."))
        #expect(terminal.rawModeCount == 0)
    }

    @Test("a probe that can't be written means the terminal is lost")
    func probeWriteFailure() async {
        let rig = Rig(terminal: FakeTerminal(.size(Rig.fullSize), writing: .failsAfter(0)))

        let outcome = await rig.run()

        #expect(outcome == Rig.failure("lost the terminal."))
        #expect(rig.terminal.restoreCount == 1)
    }

    @Test("the app closing the connection during the probe is reported")
    func serverClosedDuringDetection() async {
        let rig = Rig()
        async let outcome = rig.run()

        await rig.terminal.waitForWrites(1)
        rig.link.hangUp()

        #expect(await outcome == Rig.failure("Sashwire.app closed the connection."))
        #expect(rig.writtenText == [Self.probe])
        #expect(rig.terminal.restoreCount == 1)
    }

    @Test("a terminate signal during the probe ends the run")
    func terminateDuringDetection() async {
        let rig = Rig()
        async let outcome = rig.run()

        await rig.terminal.waitForWrites(1)
        rig.terminal.raise(.terminate)

        #expect(await outcome == Rig.failure(""))
        #expect(rig.terminal.restoreCount == 1)
    }

    @Test("a terminal that stops being one during the probe is lost")
    func terminalLostDuringProbe() async {
        let rig = Rig()
        async let outcome = rig.run()

        await rig.terminal.waitForWrites(1)
        rig.terminal.resize(to: .notATerminal)
        rig.terminal.type(Rig.ok)

        #expect(await outcome == Rig.failure("lost the terminal."))
        #expect(rig.writtenText == [Self.probe])
        #expect(rig.terminal.restoreCount == 1)
    }

    @Test("signals are watched before the terminal enters raw mode")
    func signalsWatchedBeforeRawMode() async throws {
        let rig = Rig()
        async let outcome = rig.run()

        await rig.answerProbe()
        rig.terminal.type(Rig.quitKeys(.legacy))

        #expect(await outcome == Rig.quit)
        let calls = rig.terminal.calls
        let watching = try #require(calls.firstIndex(of: .signals))
        let raw = try #require(calls.firstIndex(of: .enterRawMode))
        #expect(watching < raw)
    }

    @Test("signals stop being watched when raw mode fails")
    func rawModeFailureStopsSignals() async {
        let rig = Rig(terminal: FakeTerminal(.size(Rig.fullSize), rawMode: .fails))

        let outcome = await rig.run()

        #expect(outcome == Rig.failure(CLIFailure.noTerminal.message))
        #expect(rig.terminal.calls.contains(.signals))
        #expect(rig.terminal.writesBeforeSignalsStopped == 0)
    }

    @Test("prefix q typed in the same read as the probe's answer still quits")
    func quitKeyAfterAnswerKept() async {
        let rig = Rig()
        async let outcome = rig.run()

        await rig.terminal.waitForWrites(1)
        rig.terminal.type(Rig.ok + Rig.quitKeys(.legacy))

        #expect(await outcome == Rig.quit)
        #expect(rig.writtenText == Self.sessionWrites + [Rig.leave])
        #expect(rig.link.sent.last == .hide(windowID: 42))
    }
}
