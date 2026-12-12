import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

// Typing and clicking in the shown window: what the CLI sends the app,
// and when. A 16 × 10 frame is drawn first unless a test says otherwise.
@Suite("Show flow: forwarding input", .timeLimit(.minutes(1)))
struct ShowFlowInputTests {
    typealias Rig = ShowRig
    typealias Loop = ShowFlowLoopTests

    // Key `keyCode` going down with `text`, then up, for window 42.
    static func stroke(
        _ keyCode: UInt16, _ text: String = "", _ modifiers: Modifiers = []
    ) -> [InputEvent] {
        [
            .key(
                KeyEvent(
                    windowID: 42, keyCode: keyCode, text: text, modifiers: modifiers,
                    phase: .down)),
            .key(
                KeyEvent(
                    windowID: 42, keyCode: keyCode, text: "", modifiers: modifiers, phase: .up)),
        ]
    }

    @Test("Kitty key presses and releases go to the window as downs and ups")
    func keysForwarded() async {
        let rig = Rig()
        async let outcome = rig.run()
        await rig.showFrame()

        // ghostty-1.4.0-macos-kitty.tsv "a with its text", then its release.
        rig.terminal.type("\u{1B}[97;;97u\u{1B}[97;1:3u")
        await rig.waitForInputs(2)
        rig.terminal.type(Rig.quitKeys(.kitty))

        #expect(await outcome == Rig.quit)
        #expect(
            rig.inputsSent == [
                .key(KeyEvent(windowID: 42, keyCode: 0, text: "a", modifiers: [], phase: .down)),
                .key(KeyEvent(windowID: 42, keyCode: 0, text: "", modifiers: [], phase: .up)),
            ])
    }

    @Test("q goes to the window; only the prefix then q quits")
    func qIsForwarded() async {
        let rig = Rig()
        async let outcome = rig.run()
        await rig.showFrame(answer: Rig.ok)

        rig.terminal.type("q")
        await rig.waitForInputs(2)
        let running = rig.terminal.restoreCount == 0
        rig.terminal.type(Rig.quitKeys(.legacy))

        #expect(await outcome == Rig.quit)
        #expect(running)
        #expect(rig.inputsSent == Self.stroke(0x0C, "q"))
    }

    @Test("Ctrl-C goes to the window as Control-C, not a quit")
    func ctrlCIsForwarded() async {
        let rig = Rig()
        async let outcome = rig.run()
        await rig.showFrame(answer: Rig.ok)

        rig.terminal.type("\u{3}")
        await rig.waitForInputs(2)
        let running = rig.terminal.restoreCount == 0
        rig.terminal.type(Rig.quitKeys(.legacy))

        #expect(await outcome == Rig.quit)
        #expect(running)
        #expect(rig.inputsSent == Self.stroke(0x08, "", .control))
    }

    @Test("prefix q quits and sends the window nothing")
    func prefixQuitSendsNothing() async {
        let rig = Rig()
        async let outcome = rig.run()
        await rig.showFrame()

        rig.terminal.type(Rig.quitKeys(.kitty))

        #expect(await outcome == Rig.quit)
        #expect(rig.inputsSent.isEmpty)
        #expect(rig.writtenText.last == Rig.leaveKitty)
    }

    @Test("input before the window's first frame is dropped")
    func inputWaitsForFirstFrame() async {
        let rig = Rig()
        async let outcome = rig.run()

        // Typed in the probe's answer's read, so it is read before any
        // frame could be.
        await rig.terminal.waitForWrites(1)
        rig.terminal.type(Rig.kittyOK + "\u{1B}[97;;97u")
        await rig.waitForShow()
        rig.link.push(.frame(Loop.frame(1)))
        await rig.terminal.waitForWrites(4)
        rig.terminal.type("\u{1B}[98;;98u")
        await rig.waitForInputs(1)
        rig.terminal.type(Rig.quitKeys(.kitty))

        #expect(await outcome == Rig.quit)
        #expect(
            rig.inputsSent == [
                .key(KeyEvent(windowID: 42, keyCode: 0x0B, text: "b", modifiers: [], phase: .down))
            ])
    }

    @Test("a click is sent at its pixel of the frame")
    func clickForwarded() async {
        let rig = Rig()
        async let outcome = rig.run()
        await rig.showFrame()

        rig.terminal.type("\u{1B}[<0;400;250M")
        await rig.waitForInputs(1)
        rig.terminal.type(Rig.quitKeys(.kitty))

        #expect(await outcome == Rig.quit)
        #expect(
            rig.inputsSent == [
                .mouse(
                    MouseEvent(
                        windowID: 42, x: 8, y: 5, button: .left, action: .down, scrollX: 0,
                        scrollY: 0, modifiers: []))
            ])
    }

    @Test("wheel reports in one read are summed into one scroll")
    func scrollBurstCoalesced() async {
        let rig = Rig()
        async let outcome = rig.run()
        await rig.showFrame()

        // ghostty-1.4.0-macos-mouse.tsv "wheel down", five times.
        rig.terminal.type(String(repeating: "\u{1B}[<65;400;250M", count: 5))
        await rig.waitForInputs(1)
        rig.terminal.type(Rig.quitKeys(.kitty))

        #expect(await outcome == Rig.quit)
        #expect(
            rig.inputsSent == [
                .mouse(
                    MouseEvent(
                        windowID: 42, x: 8, y: 5, button: .noButton, action: .scroll,
                        scrollX: 0, scrollY: -5, modifiers: []))
            ])
    }

    @Test("a lone Esc is sent once the parser's wait for more is over")
    func escapeSentAfterTimeout() async {
        let rig = Rig(sleeper: Rig.sleeper(.stepped))
        async let outcome = rig.run()
        await rig.showFrame(answer: Rig.ok)

        rig.terminal.type("\u{1B}")
        // The probe's timeout parked first, then the idle timer.
        await rig.sleeper.waitForParks(2)
        let sentBefore = rig.inputsSent
        rig.sleeper.advance()
        await rig.waitForInputs(2)
        rig.terminal.type(Rig.quitKeys(.legacy))

        #expect(await outcome == Rig.quit)
        #expect(sentBefore.isEmpty)
        #expect(rig.inputsSent == Self.stroke(0x35))
    }

    @Test("a timer from an earlier read ends nothing")
    func staleIdleIgnored() async {
        let rig = Rig(sleeper: Rig.sleeper(.stepped))
        async let outcome = rig.run()
        await rig.showFrame(answer: Rig.ok)

        rig.terminal.type("\u{1B}")
        await rig.sleeper.waitForParks(2)
        rig.terminal.type("[A")
        await rig.waitForInputs(2)
        rig.sleeper.advance()
        rig.terminal.type(Rig.quitKeys(.legacy))

        #expect(await outcome == Rig.quit)
        #expect(rig.inputsSent == Self.stroke(0x7E))
    }

    @Test("input refused for unfinished setup leaves the window for the picker with the app's text")
    func refusalLeavesWindow() async {
        let rig = Rig()
        async let outcome = rig.run()
        await rig.showFrame()
        rig.terminal.type("\u{1B}[97;;97u")
        await rig.waitForInputs(1)

        rig.link.push(.error(Rig.refusal.keyed(.window(42))))
        await rig.link.waitForSent { PickerRig.listRequests($0) == 2 }
        await rig.terminal.waitForWrites(7)
        rig.link.push(.frame(Loop.frame(2)))
        rig.terminal.type(PickerSwitchTests.kittyEscape)
        // Ends the run if Esc doesn't.
        rig.terminal.endInput()

        #expect(await outcome == Rig.quit)
        #expect(
            Array(rig.writtenText.dropFirst(4)) == [
                TerminalControl.statusQuery, FrameDrawing.deleteImages, ShowFlowSetupTests.page,
                Rig.leaveKitty,
            ])
        #expect(rig.terminal.restoreCount == 1)
        #expect(
            Array(rig.link.sent.dropFirst(Rig.openingSends + 1)) == [
                .hide(windowID: 42), .listRequest(2),
            ])
    }

    @Test("the app refusing input before any frame ends the show with its text")
    func refusalBeforeFrameEnds() async {
        let rig = Rig()
        async let outcome = rig.run()
        await rig.answerProbe(Rig.kittyOK)

        rig.link.push(.error(Rig.refusal.keyed(.window(42))))

        let message = TerminalText.fitted(Rig.refusal.message, toCells: 200)
        #expect(await outcome == Rig.failure(message))
        #expect(rig.terminal.restoreCount == 1)
    }

    @Test("while no frame is on screen after a resize, a click sends nothing")
    func clickAfterShrinkDropped() async {
        let rig = Rig()
        async let outcome = rig.run()
        await rig.showFrame()

        rig.terminal.resize(to: Loop.Resize.tiny)
        await rig.terminal.waitForWrites(5)
        rig.terminal.type("\u{1B}[<0;400;250M\u{1B}[<0;400;250m")
        // Sent in order, so a click sent before it would be seen.
        rig.terminal.type("\u{1B}[97;;97u")
        await rig.waitForInputs(1)
        rig.terminal.type(Rig.quitKeys(.kitty))

        #expect(await outcome == Rig.quit)
        #expect(
            rig.inputsSent == [
                .key(KeyEvent(windowID: 42, keyCode: 0, text: "a", modifiers: [], phase: .down))
            ])
    }

    // A timer's event can reach the loop after a later read, as when it
    // fired just before: only the latest read's ends the wait.
    @Test("an idle event of an earlier read leaves the parser waiting")
    func staleIdleLeavesParser() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = Rig.steps(over: fake)
        var state = start
        state.shown = ShownWindow(
            window: Rig.window, origin: .command,
            forwarder: InputForwarder(windowID: 42, keyboard: .legacy))
        state.shown?.lastFrame = Loop.frame(1)
        try await flow.read(Data("\u{1B}".utf8), &state)
        state.idleTimer?.cancel()

        try await flow.handleIdle(state.idleToken - 1, &state)
        let waiting = state.parser.flushDelay
        try await flow.handleIdle(state.idleToken, &state)

        #expect(waiting == TerminalInputParser.sequenceTimeout)
        #expect(state.parser.flushDelay == nil)
        await fake.waitForSent { Rig.inputs($0).count == 2 }
        #expect(Rig.inputs(fake.sent) == Self.stroke(0x35))
    }
}

extension ShowRig {
    // Answers the probe with `answer`, then has the app send a 16 × 10
    // frame and waits until it is drawn: the fourth write.
    func showFrame(answer: String = ShowRig.kittyOK) async {
        await answerProbe(answer)
        link.push(.frame(ShowFlowLoopTests.frame(1)))
        await terminal.waitForWrites(4)
    }

    // The input events sent to the app, in order.
    var inputsSent: [InputEvent] {
        Self.inputs(link.sent)
    }

    // Returns once `count` input events were sent.
    func waitForInputs(_ count: Int) async {
        await link.waitForSent { Self.inputs($0).count >= count }
    }

    // The input events among `messages`.
    static func inputs(_ messages: [Message]) -> [InputEvent] {
        messages.compactMap { message in
            guard case .input(let event) = message else {
                return nil
            }

            return event
        }
    }
}
