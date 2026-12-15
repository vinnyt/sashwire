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
    // The app's errors while the hint's list request waits. Each names
    // its request or its window: a refusal of the hint's list is the
    // list's, whatever its code, and a share's end or an input refusal is
    // the window's, while the list still waits. The hint's list is the
    // run's first request: these sessions looked nothing up.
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

            let closed = LoopErrors.windowClosed.keyed(.window(42))
            try await flow.handleServerMessage(.error(closed), &state)
            let waiting = state.shown?.window == ShowRig.window
            // The hint's list request still waits: the follow asks for no
            // other, and its answer is the follow's.
            let asked = await Launch.sent(fake, state)
            try await flow.handleServerMessage(Hint.listing(more: 1, answering: 1), &state)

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

            let refusal = Self.remoteViewingOff.keyed(.window(42))
            var end: ShowEnd?
            do throws(ShowEnd) {
                try await flow.handleServerMessage(.error(refusal), &state)
            } catch {
                end = error
            }

            #expect(end == .failed(.server(refusal)))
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

            try await flow.handleServerMessage(.error(ShowRig.refusal.keyed(.request(1))), &state)
            let left = state.shown == nil
            // The picker's own list request is the only one waiting.
            try await flow.handleServerMessage(.error(ShowRig.refusal.keyed(.request(2))), &state)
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

            try await flow.handleServerMessage(.error(LoopErrors.failed.keyed(.request(1))), &state)
            let left = state.shown == nil
            // The picker's own list request is the only one waiting: its
            // answer leaves none stuck, so the picker's ticker asks again.
            try await flow.handleServerMessage(Hint.listing(more: 0, answering: 2), &state)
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

        // A share's end leaves the hint's list waiting, and the picker the
        // window's failure opens asks no other: that list's answer is the
        // picker's. Replaces 1.1's "a list answering no request in the
        // picker is drawn and leaves nothing waiting": a list now names its
        // request, and one naming none is dropped.
        @Test(
            "after the window's failure, the hint's list is the picker's, and a list naming nothing is dropped"
        )
        func hintListServesPicker() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(over: fake, in: terminal)
            var state = await Help.showing(start)
            await flow.handleTick(state.tickToken, &state)
            try await flow.handleServerMessage(.error(LoopErrors.failed.keyed(.window(42))), &state)
            let waiting = state.requests.waits(.list)

            try await flow.handleServerMessage(Hint.listing(more: 0, answering: 1), &state)
            let drawn = terminal.written.count
            try await flow.handleServerMessage(Hint.listing(more: 1, answering: 9), &state)

            #expect(waiting)
            #expect(state.requests.isEmpty)
            var picker = WindowPicker()
            picker.returnWindow = ShowRig.window
            picker.note(PickerNotice(text: LoopErrors.failed.message))
            picker.listed([Hint.safari(more: 0), AppFixtures.notes(7, "Groceries")])
            #expect(terminal.written.count == drawn)
            #expect(terminal.written.last == Data(PickerRig.screen(picker).utf8))
            #expect(await Launch.sent(fake, state) == [.listRequest(1), .hide(windowID: 42)])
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
            let refusal = PickerSwitchTests.showRefusal.keyed(.window(42))
            try await flow.handleServerMessage(.error(refusal), &state)

            #expect(asked == [.show(ShowRig.pane)])
            #expect(state.shown == nil)
            #expect(
                state.picker.notice == PickerNotice(text: PickerSwitchTests.showRefusal.message))
            flow.stopTicker(&state)
        }
    }
}
