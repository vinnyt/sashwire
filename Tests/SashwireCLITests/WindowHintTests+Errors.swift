import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Hint = WindowHintTests
private typealias Help = HelpTests
private typealias Launch = LaunchListFlowTests
private typealias LoopErrors = ShowFlowLoopTests.Errors

extension WindowHintTests {
    // The app's errors while the hint's list request waits. The session
    // doesn't read an error's key, and the app sends a share's end and
    // input refusals apart from its answers, so an error is classed by
    // its code: a list request is refused only with permissionMissing or
    // internal.
    @Suite("Window hint: the app's errors", .timeLimit(.minutes(1)))
    struct Errors {
        // Remote viewing turned off at the Mac, refusing input.
        static let remoteViewingOff = ErrorReply(
            code: .notAllowed, message: "Remote viewing is turned off.")

        @Test("a closed window while the hint's list waits follows with that list's answer")
        func closedWhileListWaits() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(over: fake, in: terminal)
            var state = await Help.showing(start)
            await flow.handleTick(state.tickToken, &state)

            try await flow.handleWindowMessage(.error(LoopErrors.windowClosed), &state)
            let waiting = state.shown?.window == ShowRig.window
            // The hint's list request still waits: the follow asks for no
            // other, and its answer is the follow's.
            let asked = await Launch.sent(fake, state)
            try await flow.handleWindowMessage(Hint.listing(more: 1, answering: 1), &state)

            #expect(waiting)
            #expect(asked == [.listRequest(1)])
            #expect(state.requests.isEmpty)
            #expect(state.shown?.window.window == AppFixtures.window(50, "New"))
            #expect(terminal.written.first == Data(WindowFollowTests.closedRow.utf8))
            flow.stopTicker(&state)
        }

        @Test("remote viewing turned off while the hint's list waits ends the run, as with none")
        func remoteViewingOffWhileListWaits() async {
            let (flow, start) = PickerRig.steps()
            var state = await Help.showing(start)
            await flow.handleTick(state.tickToken, &state)

            var end: ShowEnd?
            do throws(ShowEnd) {
                try await flow.handleWindowMessage(.error(Self.remoteViewingOff), &state)
            } catch {
                end = error
            }

            #expect(end == .failed(.server(Self.remoteViewingOff)))
        }

        // Setup became unfinished while nobody typed: the hint's next list
        // is refused, so the window stops within a hint interval.
        @Test(
            "a setup refusal while the hint's list waits answers it and leaves the window; Esc quits"
        )
        func setupRefusalWhileListWaits() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(over: fake, in: terminal)
            var state = await Help.showing(start, modes: ShowRig.kitty)
            await flow.handleTick(state.tickToken, &state)

            try await flow.handleWindowMessage(.error(ShowRig.refusal), &state)
            let left = state.shown == nil
            // The picker's own list request is the only one waiting.
            try await flow.handlePickerMessage(.error(ShowRig.refusal), &state)
            let answered = state.requests.isEmpty
            var end: ShowEnd?
            do throws(ShowEnd) {
                try await flow.read(Data(PickerSwitchTests.kittyEscape.utf8), &state)
            } catch {
                end = error
            }

            #expect(left)
            #expect(answered)
            #expect(end == .quit)
            let opened = [FrameDrawing.deleteImages, ShowFlowSetupTests.page]
            #expect(Array(terminal.written.prefix(2)) == opened.map { Data($0.utf8) })
            #expect(
                await Launch.sent(fake, state) == [
                    .listRequest(1), .hide(windowID: 42), .listRequest(2),
                ])
            flow.stopTicker(&state)
        }

        @Test(
            "a failure while the hint's list waits answers it and opens the picker; Esc goes back")
        func failureWhileListWaits() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(over: fake, in: terminal)
            var state = await Help.showing(start, modes: ShowRig.kitty)
            await flow.handleTick(state.tickToken, &state)

            try await flow.handleWindowMessage(.error(LoopErrors.failed), &state)
            let left = state.shown == nil
            // The picker's own list request is the only one waiting: its
            // answer leaves none stuck, so the picker's ticker asks again.
            try await flow.handlePickerMessage(Hint.listing(more: 0, answering: 2), &state)
            let answered = state.requests.isEmpty
            await flow.handleTick(state.tickToken, &state)
            try await flow.read(Data(PickerSwitchTests.kittyEscape.utf8), &state)

            #expect(left)
            #expect(answered)
            #expect(state.shown?.window == ShowRig.window)
            var picker = WindowPicker()
            picker.returnWindow = ShowRig.window
            picker.note(PickerNotice(text: LoopErrors.failed.message))
            let opened = [FrameDrawing.deleteImages, PickerRig.screen(picker)]
            #expect(Array(terminal.written.prefix(2)) == opened.map { Data($0.utf8) })
            #expect(
                await Launch.sent(fake, state) == [
                    .listRequest(1), .hide(windowID: 42), .listRequest(2), .listRequest(3),
                    .show(ShowRig.pane),
                ])
            flow.stopTicker(&state)
        }

        // When the failure was the window's, the hint's list is answered
        // after all, once the picker's request took the failure's place:
        // the second answer finds nothing waiting.
        @Test("a list answering no request in the picker is drawn and leaves nothing waiting")
        func unmatchedListDrawn() async throws {
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(in: terminal)
            var state = await Help.showing(start)
            await flow.handleTick(state.tickToken, &state)
            try await flow.handleWindowMessage(.error(LoopErrors.failed), &state)

            try await flow.handlePickerMessage(Hint.listing(more: 0, answering: 1), &state)
            try await flow.handlePickerMessage(Hint.listing(more: 1, answering: 2), &state)

            #expect(state.requests.isEmpty)
            var picker = WindowPicker()
            picker.returnWindow = ShowRig.window
            picker.note(PickerNotice(text: LoopErrors.failed.message))
            picker.listed([Hint.safari(more: 1), AppFixtures.notes(7, "Groceries")])
            #expect(terminal.written.last == Data(PickerRig.screen(picker).utf8))
            flow.stopTicker(&state)
        }

        @Test(
            "before the window's first frame a tick asks nothing, so a refused show is the window's"
        )
        func noHintBeforeFrame() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let (flow, start) = PickerRig.steps(over: fake)
            var state = start
            try await flow.showWindow(ShowRig.window, origin: .picker, &state)

            await flow.handleTick(state.tickToken, &state)
            let asked = await Launch.sent(fake, state)
            try await flow.handleWindowMessage(.error(PickerSwitchTests.showRefusal), &state)

            #expect(asked == [.show(ShowRig.pane)])
            #expect(state.shown == nil)
            #expect(
                state.picker.notice == PickerNotice(text: PickerSwitchTests.showRefusal.message))
            flow.stopTicker(&state)
        }
    }
}
