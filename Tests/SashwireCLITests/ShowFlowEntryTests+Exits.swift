import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

extension ShowFlowEntryTests {
    // Ending a running show, and the cleanup every ending runs once.
    @Suite("Show flow: exits", .timeLimit(.minutes(1)))
    struct Exits {
        @Test(
            "every ending closes the link and restores the terminal once, hiding the window if the link is open",
            arguments: ShowEnding.allCases)
        func exitPaths(ending: ShowEnding) async {
            let rig = ShowRig()
            async let outcome = rig.run()
            await rig.answerProbe()

            ending.happen(in: rig)

            #expect(await outcome == ending.outcome)
            #expect(rig.writtenText.last == ending.lastWrite)
            #expect(rig.terminal.restoreCount == 1)
            #expect(rig.link.sent.last == ending.lastSent)
            #expect(rig.link.closeCount == 1)
        }

        // An app that stopped reading can leave the socket full with no
        // send under way: the hide's write then waits, so the cleanup
        // gives up on it and closes the link, which ends the write.
        @Test("a hide stuck on the socket is given up after 250 ms; the show ends and drains")
        func stuckHideGivenUp() async {
            let timeouts = Gate(.held)
            let rig = ShowRig(
                sending: .heldAfter(ShowRig.openingSends), sleeper: ShowRig.sleeper(.held(timeouts))
            )
            async let outcome = rig.run()
            await rig.answerProbe()

            rig.terminal.type(ShowRig.quitKeys(.legacy))
            // The probe's timeout, then the hide's.
            await timeouts.waitForArrivals(2)
            let closedWhileWaiting = rig.link.closeCount
            timeouts.release()

            #expect(await outcome == ShowRig.quit)
            #expect(closedWhileWaiting == 0)
            #expect(rig.link.attempted.last == .hide(windowID: 42))
            #expect(!rig.link.sent.contains(.hide(windowID: 42)))
            #expect(rig.link.closeCount == 1)
            #expect(rig.writtenText.last == ShowRig.leave)
            #expect(rig.terminal.restoreCount == 1)
            #expect(rig.sleeper.recorded.contains(.milliseconds(250)))
            #expect(rig.sleeper.recorded.contains(.milliseconds(500)))
        }

        @Test("the hide waits 250 ms")
        func hideTimeout() {
            #expect(ShowFlow.hideTimeout == .milliseconds(250))
        }

        @Test("signals stop being watched before the cleanup writes to the terminal")
        func signalsStopBeforeCleanupWrites() async {
            let rig = ShowRig()
            async let outcome = rig.run()
            await rig.answerProbe()

            rig.terminal.type(ShowRig.quitKeys(.legacy))

            #expect(await outcome == ShowRig.quit)
            #expect(rig.terminal.writesBeforeSignalsStopped == 3)
            #expect(rig.writtenText.count == 4)
        }

        // The cleanup hides the window the pane shows, so a session left
        // while it shows none sends nothing, however far setting up got.
        @Test("nothing is hidden when no window was shown")
        func noHideWithoutWindow() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let (flow, start) = ShowRig.steps(over: fake)
            var state = start
            try #require(state.shown == nil)
            state.stage = .session
            // Nothing reads the terminal here, so nothing could be drained.
            state.inputEnded = true

            await flow.cleanUp(state)

            #expect(fake.closeCount == 1)
            #expect(fake.sent.isEmpty)
        }

        @Test("a signal stream that ends means no more signals, not the end of the show")
        func signalsEndingKeepsShowing() async {
            let rig = ShowRig()
            async let outcome = rig.run()
            await rig.answerProbe()

            rig.terminal.endSignals()
            rig.terminal.type(ShowRig.quitKeys(.legacy))

            #expect(await outcome == ShowRig.quit)
        }

        @Test("input that fails to read means the terminal is lost")
        func inputErrorLosesTerminal() async {
            let rig = ShowRig()
            async let outcome = rig.run()
            await rig.answerProbe()

            rig.terminal.failInput()

            #expect(await outcome == ShowRig.failure("lost the terminal."))
            #expect(rig.writtenText.last == ShowRig.leaveWithoutDrain)
            #expect(rig.terminal.restoreCount == 1)
        }

        @Test("keys, q and Ctrl-C among them, don't end the show")
        func otherKeysIgnored() async {
            let rig = ShowRig()
            async let outcome = rig.run()
            await rig.answerProbe()

            rig.terminal.type("xq\u{3}\u{1B}[A")
            rig.terminal.endInput()

            #expect(await outcome == ShowRig.failure(""))
        }
    }
}

// What ends a running show in `exitPaths`, and how the run ends.
enum ShowEnding: String, CaseIterable, Sendable {
    case prefixQuit
    case terminate
    case inputEnds
    case windowClosed
    case appHangsUp
    case readFails

    static let windowClosedReply = ErrorReply(
        code: .noSuchWindow, message: "The window was closed.")

    // Makes it happen.
    func happen(in rig: ShowRig) {
        switch self {
        case .prefixQuit:
            rig.terminal.type(ShowRig.quitKeys(.legacy))
        case .terminate:
            rig.terminal.raise(.terminate)
        case .inputEnds:
            rig.terminal.endInput()
        case .windowClosed:
            rig.link.push(.error(Self.windowClosedReply.keyed(.window(42))))
        case .appHangsUp:
            rig.link.hangUp()
        case .readFails:
            rig.link.pushFailure(FakeLink.Failure())
        }
    }

    // The last message sent: `hide`, unless a terminate signal closed the
    // link at once, before the cleanup could send it.
    var lastSent: Message {
        switch self {
        case .terminate:
            .show(ShowRig.pane)
        case .prefixQuit, .inputEnds, .windowClosed, .appHangsUp, .readFails:
            .hide(windowID: 42)
        }
    }

    // The cleanup's last write: it asks for DA1, to drain what the
    // terminal sent before the modes went off, unless the input ended.
    var lastWrite: String {
        switch self {
        case .inputEnds:
            ShowRig.leaveWithoutDrain
        case .prefixQuit, .terminate, .windowClosed, .appHangsUp, .readFails:
            ShowRig.leave
        }
    }

    // How the run ends.
    var outcome: CLIOutcome {
        switch self {
        case .prefixQuit:
            ShowRig.quit
        case .terminate, .inputEnds:
            ShowRig.failure("")
        case .windowClosed:
            ShowRig.failure("The window was closed.")
        case .appHangsUp:
            ShowRig.failure("Sashwire.app closed the connection.")
        case .readFails:
            ShowRig.failure("lost the connection to Sashwire.app.")
        }
    }
}
