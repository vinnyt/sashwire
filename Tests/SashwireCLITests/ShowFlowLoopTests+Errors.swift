import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Loop = ShowFlowLoopTests
private typealias HintErrors = WindowHintTests.Errors

extension ShowFlowLoopTests {
    // The app's error replies: each reaches the flow, which decides
    // whether the show goes on.
    @Suite("Show flow: the app's errors", .timeLimit(.minutes(1)))
    struct Errors {
        static let windowClosed = ErrorReply(
            code: .noSuchWindow, message: "The window was closed.")

        // An error that is neither a closed window nor a refusal of input:
        // the app failing, after a frame the picker's notice. The CLI
        // shows whatever text the app sends.
        static let failed = ErrorReply(code: .internal, message: "Capture failed.")

        // How a run that `reply` ended ends.
        static func ended(by reply: ErrorReply) -> CLIOutcome {
            ShowRig.failure(CLIFailure.server(reply).message)
        }

        @Test(
            "after a frame, an error other than noSuchWindow, permissionMissing or internal ends the run"
        )
        func otherErrorEnds() async throws {
            let rig = ShowRig()
            async let outcome = rig.run()
            await rig.answerProbe()
            rig.link.push(.frame(Loop.frame(1)))
            await rig.terminal.waitForWrites(4)

            let refusal = HintErrors.remoteViewingOff.keyed(.window(42))
            rig.link.push(.error(refusal))

            #expect(await outcome == Self.ended(by: refusal))
            #expect(
                rig.terminal.written == Loop.sessionWrites + [
                    try Loop.drawing(Loop.frame(1)), Loop.leave,
                ])
            #expect(rig.terminal.restoreCount == 1)
            #expect(rig.link.sent.last == .hide(windowID: 42))
        }

        @Test(
            "after a frame, an internal error with nothing waiting opens the picker; Esc goes back",
            arguments: [ShowOrigin.command, .picker])
        func internalOpensPicker(origin: ShowOrigin) async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(over: fake, in: terminal)
            var state = await HelpTests.showing(start, origin: origin, modes: ShowRig.kitty)

            try await flow.handleServerMessage(.error(Self.failed.keyed(.window(42))), &state)
            let left = state.shown == nil
            try await flow.read(Data(PickerSwitchTests.kittyEscape.utf8), &state)

            #expect(left)
            #expect(state.shown?.window == ShowRig.window)
            let writes = [
                FrameDrawing.deleteImages, Self.failedPage, PickerSwitchTests.titleWrite,
            ]
            #expect(terminal.written == writes.map { Data($0.utf8) })
            #expect(
                await LaunchListFlowTests.sent(fake, state) == [
                    .hide(windowID: 42), .listRequest(1), .show(ShowRig.pane),
                ])
            flow.stopTicker(&state)
        }

        @Test("in sashwire show, an internal error after a frame opens the picker; Esc goes back")
        func internalInShow() async {
            let rig = ShowRig()
            async let outcome = rig.run()
            await rig.showFrame()

            rig.link.push(.error(Self.failed.keyed(.window(42))))
            // Sent once the error is handled, whatever it does.
            await rig.link.waitForSent { $0.contains(.hide(windowID: 42)) }
            rig.terminal.type(PickerSwitchTests.kittyEscape)
            // Ends the run once Esc is read.
            rig.terminal.endInput()

            #expect(await outcome == ShowRig.failure(""))
            #expect(
                Array(rig.writtenText.dropFirst(4).prefix(3)) == [
                    FrameDrawing.deleteImages, Self.failedPage, PickerSwitchTests.titleWrite,
                ])
            #expect(
                Array(rig.link.sent.dropFirst(ShowRig.openingSends).prefix(3)) == [
                    .hide(windowID: 42), .listRequest(2), .show(ShowRig.pane),
                ])
        }

        // The picker `failed` opens over window 42: its message in the
        // header, and Esc going back to the window.
        static var failedPage: String {
            var picker = WindowPicker()
            picker.returnWindow = ShowRig.window
            picker.note(PickerNotice(text: failed.message))
            return PickerRig.screen(picker)
        }

        @Test("an error while the terminal is probed ends the run with its message")
        func errorDuringProbeEnds() async {
            let rig = ShowRig()
            async let outcome = rig.run()
            await rig.terminal.waitForWrites(1)

            rig.link.push(.error(Self.windowClosed))

            #expect(await outcome == Self.ended(by: Self.windowClosed))
            #expect(rig.writtenText == [ShowFlowEntryTests.probe])
            #expect(!rig.link.sent.contains(where: ShowRig.isShow))
            #expect(rig.terminal.restoreCount == 1)
        }
    }
}
