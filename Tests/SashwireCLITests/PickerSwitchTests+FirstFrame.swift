import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

extension PickerSwitchTests {
    // Before the first frame of a window chosen in the picker nothing of it
    // is on screen, so Esc goes back to the picker and Ctrl-C quits, as in
    // the picker. A `sashwire show` window keeps the keys it had, and once
    // a frame is drawn both go to the window.
    @Suite("Picker switch: before the first frame", .timeLimit(.minutes(1)))
    struct FirstFrame {
        // Enter and Ctrl-C in Kitty mode, as PickerKeysTests reads them.
        static let kittyEnter = "\u{1B}[13u"
        static let kittyInterrupt = "\u{1B}[99;5u"

        // The picker's page once it lists the apps, with no window to go
        // back to: what Esc before the first frame draws.
        static var listedPage: String {
            PickerRig.screen(PickerRig.listing(PickerSwitchTests.apps))
        }

        @Test("Esc before the first frame goes back to the picker")
        func escapeGoesBack() async {
            let rig = PickerRig()
            async let outcome = rig.run()
            await Self.choose(in: rig, answer: ShowRig.kittyOK, enter: Self.kittyEnter)

            rig.terminal.type(PickerSwitchTests.kittyEscape)
            // Read after Esc, so the picker quits rather than the window.
            rig.terminal.type(ShowRig.quitKeys(.kitty))

            #expect(await outcome == ShowRig.quit)
            #expect(
                Array(rig.writtenText.dropFirst(4)) == [
                    PickerSwitchTests.titleWrite, FrameDrawing.deleteImages, Self.listedPage,
                    ShowRig.leaveKitty,
                ])
            #expect(Self.listedPage.contains(WindowPicker.quitFooter))
        }

        @Test("after Esc before the first frame, the window is hidden and a late frame isn't drawn")
        func lateFrameAfterEscape() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(over: fake, in: terminal)
            var state = await Self.choosing(start, modes: ShowRig.kitty)

            try await flow.read(Data(PickerSwitchTests.kittyEscape.utf8), &state)
            try #require(state.shown == nil)
            await state.inbox.post(.frame(ShowFlowLoopTests.frame(1)))
            await state.inbox.post(.frame(ShowFlowLoopTests.frame(2)))
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)

            // A kept frame would have been replaced by the next.
            #expect(await state.inbox.counts.replaced == 0)
            let writes = [FrameDrawing.deleteImages, PickerRig.screen(WindowPicker())]
            #expect(terminal.written == writes.map { Data($0.utf8) })
            await fake.waitForSent { $0.count == 2 }
            #expect(fake.sent == [.hide(windowID: 42), .listRequest(1)])
            flow.stopTicker(&state)
        }

        @Test("a lone Esc in legacy mode goes back once the parser's wait is over")
        func legacyEscapeGoesBack() async throws {
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(in: terminal)
            var state = await Self.choosing(start, modes: ShowRig.legacy)

            try await flow.read(Data("\u{1B}".utf8), &state)
            let waited = state.shown != nil
            state.idleTimer?.cancel()
            try await flow.handleIdle(state.idleToken, &state)

            #expect(waited)
            #expect(state.shown == nil)
            let writes = [FrameDrawing.deleteImages, PickerRig.screen(WindowPicker())]
            #expect(terminal.written == writes.map { Data($0.utf8) })
            flow.stopTicker(&state)
        }

        @Test("Ctrl-C before the first frame quits and restores the terminal")
        func interruptQuits() async {
            let rig = PickerRig()
            async let outcome = rig.run()
            await PickerSwitchTests.choose(in: rig)

            rig.terminal.type("\u{3}")
            // Read after Ctrl-C: a dropped Ctrl-C would end the run here.
            rig.terminal.endInput()

            #expect(await outcome == ShowRig.quit)
            #expect(rig.terminal.restoreCount == 1)
            #expect(rig.writtenText.last == ShowRig.leave)
            #expect(
                rig.link.sent == PickerRig.openingSends + [
                    .show(ShowRig.pane), .hide(windowID: 42),
                ])
        }

        @Test("prefix w before the first frame goes back to the picker")
        func prefixWGoesBack() async {
            let rig = PickerRig()
            async let outcome = rig.run()
            await PickerSwitchTests.choose(in: rig)

            rig.terminal.type("\u{1D}w")
            await rig.link.waitForSent { PickerRig.listRequests($0) == 2 }
            rig.terminal.type("\u{3}")

            #expect(await outcome == ShowRig.quit)
            var picker = PickerRig.listing(PickerSwitchTests.apps)
            picker.returnWindow = ShowRig.window
            #expect(
                Array(rig.writtenText.dropFirst(4)) == [
                    PickerSwitchTests.titleWrite, FrameDrawing.deleteImages,
                    PickerRig.screen(picker), ShowRig.leave,
                ])
            #expect(
                rig.link.sent == PickerRig.openingSends + [
                    .show(ShowRig.pane), .hide(windowID: 42), .listRequest(2),
                ])
        }

        @Test("in Kitty mode, an ESC a stall left behind doesn't go back")
        func stalledEscapeStays() async throws {
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(in: terminal)
            var state = await Self.choosing(start, modes: ShowRig.kitty)

            // A lone ESC byte: Kitty keys send Esc as a CSI sequence.
            try await flow.read(Data("\u{1B}".utf8), &state)
            state.idleTimer?.cancel()
            try await flow.handleIdle(state.idleToken, &state)

            #expect(state.shown != nil)
            #expect(terminal.written.isEmpty)
        }

        @Test("in Kitty mode, a held Esc's repeat doesn't go back")
        func repeatedEscapeStays() async throws {
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(in: terminal)
            var state = await Self.choosing(start, modes: ShowRig.kitty)

            // Esc repeated (event type 2): the Esc that chose the window,
            // still held.
            try await flow.read(Data("\u{1B}[27;1:2u".utf8), &state)

            #expect(state.shown != nil)
            #expect(terminal.written.isEmpty)
        }

        @Test("prefix w read before Ctrl-C goes first, and drops the Ctrl-C after it")
        func prefixWBeforeInterrupt() async throws {
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(in: terminal)
            var state = await Self.choosing(start, modes: ShowRig.legacy)

            try await flow.read(Data("\u{1D}w\u{3}".utf8), &state)

            #expect(state.shown == nil)
            #expect(state.picker.returnWindow == ShowRig.window)
            let writes = [FrameDrawing.deleteImages, PickerSwitchTests.backPage]
            #expect(terminal.written == writes.map { Data($0.utf8) })
            flow.stopTicker(&state)
        }

        @Test("before a sashwire show window's first frame, Esc and Ctrl-C do nothing, as before")
        func commandWindowKeepsKeys() async throws {
            let fake = FakeLink([], then: .staysOpen, sending: .heldAfter(0))
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(over: fake, in: terminal)
            var state = start
            state.modes = ShowRig.kitty
            state.shown = ShownWindow(
                window: ShowRig.window, origin: .command,
                forwarder: InputForwarder(windowID: 42, keyboard: .kitty), pane: ShowRig.pane)

            try await flow.read(Data(PickerSwitchTests.kittyEscape.utf8), &state)
            try await flow.read(Data(Self.kittyInterrupt.utf8), &state)
            await state.sender.queue(PickerFlowTests.Steps.marker)

            #expect(state.shown != nil)
            #expect(terminal.written.isEmpty)
            await fake.waitForAttempted { !$0.isEmpty }
            #expect(fake.attempted == [PickerFlowTests.Steps.marker])
            await fake.close()
        }

        @Test("after the first frame, Esc goes to a window chosen in the picker")
        func escapeAfterFrameForwarded() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let (flow, start) = PickerRig.steps(over: fake)
            var state = await Self.choosing(start, modes: ShowRig.legacy)
            state.shown?.lastFrame = ShowFlowLoopTests.frame(1)

            try await flow.read(Data("\u{1B}".utf8), &state)
            state.idleTimer?.cancel()
            try await flow.handleIdle(state.idleToken, &state)

            #expect(state.shown != nil)
            await fake.waitForSent { ShowRig.inputs($0).count == 2 }
            #expect(ShowRig.inputs(fake.sent) == ShowFlowInputTests.stroke(0x35))
        }

        // Opens the picker in `rig`, answering the probe with `answer`, lists
        // the apps and presses Enter, typed as `enter`, on window 42, then
        // waits until the app was asked to show it: by then five writes were
        // made, the title row last.
        static func choose(in rig: PickerRig, answer: String, enter: String) async {
            await rig.open(answer)
            rig.link.push(.listReply(1, PickerSwitchTests.apps))
            await rig.terminal.waitForWrites(4)
            rig.terminal.type(enter)
            await rig.link.waitForSent { $0.contains(where: ShowRig.isShow) }
        }

        // `start` in a terminal of `modes`, with window 42 chosen in the
        // picker and no frame of it yet: the inbox keeps its frames.
        static func choosing(_ start: ShowState, modes: InputModes) async -> ShowState {
            var state = start
            state.modes = modes
            await state.inbox.showFrames(of: [42])
            let forwarder = InputForwarder(windowID: 42, keyboard: modes.keyboard)
            state.shown = ShownWindow(
                window: ShowRig.window, origin: .picker, forwarder: forwarder, pane: ShowRig.pane)
            return state
        }
    }
}
