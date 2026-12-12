import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Follow = WindowFollowTests
private typealias Help = HelpTests
private typealias Launch = LaunchListFlowTests
private typealias Loop = ShowFlowLoopTests
private typealias LoopErrors = ShowFlowLoopTests.Errors

extension WindowFollowTests {
    // The wait after the shown window closed: there is no window to send
    // input to, so only Esc, Ctrl-C and the prefix's w and q do anything.
    // The app's answers and errors still answer what they name: the
    // wait's list request, or the closed window.
    @Suite("Window follow: the wait", .timeLimit(.minutes(1)))
    struct Wait {
        // Keys that open the picker during the wait: Esc in Kitty keys,
        // and the prefix, then w, in legacy keys.
        static let pickerKeys: [(InputModes, String)] = [
            (ShowRig.kitty, PickerSwitchTests.kittyEscape), (ShowRig.legacy, "\u{1D}w"),
        ]

        // The app refusing a list: setup unfinished, or failing.
        static let listRefusals = [ShowRig.refusal, Loop.Errors.failed]

        @Test("Esc during the follow opens the picker, as prefix w does", arguments: pickerKeys)
        func escapeOpensPicker(modes: InputModes, keys: String) async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(over: fake, in: terminal)
            var state = await Help.showing(start, modes: modes)
            try await Follow.close(flow, &state)

            try await flow.read(Data(keys.utf8), &state)

            #expect(state.shown == nil)
            #expect(state.picker.returnWindow == nil)
            let writes = [Follow.closedRow, FrameDrawing.deleteImages, Follow.closedPage]
            #expect(terminal.written == writes.map { Data($0.utf8) })
            // The wait's list request serves the picker: it asks no other.
            #expect(await Launch.sent(fake, state) == [.listRequest(1), .hide(windowID: 42)])
            flow.stopTicker(&state)
        }

        @Test(
            "Ctrl-C during the follow quits and restores the terminal, as prefix q does",
            arguments: ["\u{3}", "\u{1D}q"])
        func interruptQuits(keys: String) async {
            let rig = ShowRig()
            async let outcome = rig.run()
            await rig.showFrame(answer: ShowRig.ok)
            rig.link.push(.error(Loop.Errors.windowClosed.keyed(.window(42))))
            await rig.terminal.waitForWrites(5)

            rig.terminal.type(keys)

            #expect(await outcome == ShowRig.quit)
            #expect(Array(rig.writtenText.dropFirst(4)) == [Follow.closedRow, ShowRig.leave])
            #expect(rig.terminal.restoreCount == 1)
            #expect(ShowRig.inputs(rig.link.sent).isEmpty)
        }

        @Test("keys and clicks during the follow are dropped")
        func inputDropped() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(over: fake, in: terminal)
            var state = await Help.showing(start, modes: ShowRig.kitty)
            try await Follow.close(flow, &state)

            // x down and up, a click, the prefix then ?, and Esc going up.
            let keys = "\u{1B}[120;;120u\u{1B}[120;1:3u"
            let click = "\u{1B}[<0;400;250M\u{1B}[<0;400;250m"
            try await flow.read(Data((keys + click + Help.kittyHelpKeys).utf8), &state)
            try await flow.read(Data("\u{1B}[27;1:3u".utf8), &state)

            #expect(state.shown?.window == ShowRig.window)
            #expect(!state.helpOpen)
            #expect(terminal.written == [Data(Follow.closedRow.utf8)])
            #expect(await Launch.sent(fake, state) == [.listRequest(1)])
            flow.stopTicker(&state)
        }

        @Test("under the help, Ctrl-C during the follow quits")
        func interruptUnderHelp() async throws {
            let (flow, start) = PickerRig.steps()
            var state = await Help.showing(start)
            try await flow.read(Data(Help.helpKeys.utf8), &state)
            try await Follow.close(flow, &state)
            let waiting = state.shown?.window == ShowRig.window

            var end: ShowEnd?
            do throws(ShowEnd) {
                try await flow.read(Data("\u{3}".utf8), &state)
            } catch {
                end = error
            }

            #expect(waiting)
            #expect(end == .quit)
            flow.stopTicker(&state)
        }

        @Test("a resize during the follow draws the closed row and the last frame again")
        func resizeRedraws() async throws {
            let short = TerminalWindowSize(rows: 20, columns: 80, pixelWidth: 800, pixelHeight: 400)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(in: terminal)
            var state = await Help.showing(start)
            try await Follow.close(flow, &state)

            terminal.resize(to: .size(short))
            await state.inbox.post(.signal(.resize))
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)
            // The redrawn frame is written in the background.
            await flow.output.idle()

            let size = TerminalSize(columns: 80, rows: 20, cellWidth: 10, cellHeight: 20)
            let placement = try #require(
                ShowGeometry.placement(frameWidth: 16, frameHeight: 10, in: .onePane(in: size)))
            let top = FrameDrawing.deleteImages + TerminalControl.clearScreen + Follow.closedRow
            let frame = try Loop.drawing(Loop.frame(1), at: placement)
            #expect(Array(terminal.written.dropFirst()) == [Data(top.utf8), frame])
            #expect(state.shown?.window == ShowRig.window)
            flow.stopTicker(&state)
        }

        @Test("a list failing during the follow opens the picker with the closed notice")
        func failedList() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let (flow, start) = PickerRig.steps(over: fake)
            var state = await Help.showing(start)
            try await Follow.close(flow, &state)

            try await flow.handleServerMessage(.error(LoopErrors.failed.keyed(.request(1))), &state)

            #expect(state.shown == nil)
            #expect(state.picker.notice == WindowPicker.closedNotice(ShowRig.title))
            #expect(state.picker.returnWindow == nil)
            // The failure answered the wait's request; the picker asks again.
            #expect(
                await Launch.sent(fake, state) == [
                    .listRequest(1), .hide(windowID: 42), .listRequest(2),
                ])
            flow.stopTicker(&state)
        }

        // Finishing setup is what the person can act on, so its message
        // wins over the closed notice.
        @Test("a setup refusal of the list during the follow opens the picker with its message")
        func setupRefusedList() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(over: fake, in: terminal)
            var state = await Help.showing(start)
            try await Follow.close(flow, &state)

            try await flow.handleServerMessage(.error(ShowRig.refusal.keyed(.request(1))), &state)

            #expect(state.shown == nil)
            #expect(state.picker.returnWindow == nil)
            let writes = [Follow.closedRow, FrameDrawing.deleteImages, ShowFlowSetupTests.page]
            #expect(terminal.written == writes.map { Data($0.utf8) })
            #expect(
                await Launch.sent(fake, state) == [
                    .listRequest(1), .hide(windowID: 42), .listRequest(2),
                ])
            flow.stopTicker(&state)
        }

        // Between a list answer and the next tick no list request is out:
        // a refusal then can't be the list's. It is the closed window's,
        // its input refused or its capture failed, and the wait goes on.
        @Test(
            "a refusal answering no list request during the follow changes nothing",
            arguments: listRefusals)
        func unansweredRefusalIgnored(refusal: ErrorReply) async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(over: fake, in: terminal)
            var state = await Help.showing(start)
            try await Follow.close(flow, &state)
            try await flow.handleServerMessage(Follow.listing([], answering: 1), &state)

            try await flow.handleServerMessage(.error(refusal.keyed(.window(42))), &state)
            let waiting = state.shown?.window == ShowRig.window
            try await flow.tick(state.tickToken, &state)

            #expect(waiting)
            #expect(terminal.written == [Data(Follow.closedRow.utf8)])
            #expect(await Launch.sent(fake, state) == [.listRequest(1), .listRequest(2)])
            flow.stopTicker(&state)
        }

        @Test("the loop's ticks end the wait in the picker with the closed notice")
        func loopTicksEndWait() async throws {
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(in: terminal)
            var state = await Help.showing(start)
            try await Follow.close(flow, &state)

            for _ in 0..<Follow.waitTicks {
                await state.inbox.post(.tick(state.tickToken))
            }
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)

            #expect(state.shown == nil)
            let writes = [Follow.closedRow, FrameDrawing.deleteImages, Follow.closedPage]
            #expect(terminal.written == writes.map { Data($0.utf8) })
            flow.stopTicker(&state)
        }

        @Test("another noSuchWindow during the follow changes nothing")
        func closedAgain() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(over: fake, in: terminal)
            var state = await Help.showing(start)
            try await Follow.close(flow, &state)
            let ticker = state.tickToken

            try await Follow.close(flow, &state)

            #expect(state.shown?.window == ShowRig.window)
            #expect(state.tickToken == ticker)
            #expect(terminal.written == [Data(Follow.closedRow.utf8)])
            #expect(await Launch.sent(fake, state) == [.listRequest(1)])
            flow.stopTicker(&state)
        }

        @Test("any other error during the follow ends the run, as over a window")
        func otherErrorEnds() async throws {
            let (flow, start) = PickerRig.steps()
            var state = await Help.showing(start)
            try await Follow.close(flow, &state)
            let remoteViewingOff = WindowHintTests.Errors.remoteViewingOff.keyed(.window(42))

            var end: ShowEnd?
            do throws(ShowEnd) {
                try await flow.handleServerMessage(.error(remoteViewingOff), &state)
            } catch {
                end = error
            }

            #expect(end == .failed(.server(remoteViewingOff)))
            flow.stopTicker(&state)
        }

        @Test("a late list answer after the follow ended answers its request and changes nothing")
        func lateAnswer() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(over: fake, in: terminal)
            var state = await Help.showing(start, modes: ShowRig.kitty)
            state.keys = PickerKeys(modes: ShowRig.kitty)
            try await Follow.close(flow, &state)
            try await flow.read(Data(PickerSwitchTests.kittyEscape.utf8), &state)

            // The wait's list request is answered after Esc, with a new
            // window in it: the picker lists it, and nothing is shown.
            let apps = Follow.apps([Follow.untitled])
            await state.inbox.post(.server(.listReply(1, apps)))
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)

            #expect(state.shown == nil)
            #expect(state.requests.isEmpty)
            var picker = WindowPicker()
            picker.note(WindowPicker.closedNotice(ShowRig.title))
            picker.listed(apps)
            #expect(terminal.written.last == Data(PickerRig.screen(picker).utf8))
            #expect(!(await Launch.sent(fake, state)).contains(where: ShowRig.isShow))
            flow.stopTicker(&state)
        }

        @Test(
            "a followed window refused before its first frame opens the picker, even in a show session"
        )
        func followedRefused() async {
            let rig = ShowRig()
            async let outcome = rig.run()
            await rig.showFrame(answer: ShowRig.ok)
            rig.link.push(.error(Loop.Errors.windowClosed.keyed(.window(42))))
            await rig.link.waitForSent { PickerRig.listRequests($0) == 2 }
            // The run's lookup was request 1; the follow's list is 2.
            rig.link.push(Follow.listing([Follow.untitled], answering: 2))
            await rig.link.waitForSent { $0.filter(ShowRig.isShow).count == 2 }

            rig.link.push(.error(PickerSwitchTests.showRefusal.keyed(.window(43))))
            await rig.terminal.waitForWrites(9)
            rig.terminal.type(ShowRig.quitKeys(.legacy))

            #expect(await outcome == ShowRig.quit)
            var picker = WindowPicker()
            picker.note(PickerNotice(text: PickerSwitchTests.showRefusal.message))
            #expect(
                Array(rig.writtenText.dropFirst(4)) == [
                    Follow.closedRow, FrameDrawing.deleteImages, Follow.followWrite,
                    FrameDrawing.deleteImages, PickerRig.screen(picker), ShowRig.leave,
                ])
        }

        @Test("with no room for the new window the picker opens with the terminal's notice")
        func noRoom() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let (flow, start) = PickerRig.steps(over: fake)
            var state = await Help.showing(start)
            try await Follow.close(flow, &state)
            state.terminal = TerminalSize(columns: 9, rows: 24, cellWidth: 10, cellHeight: 20)

            try await flow.handleServerMessage(
                Follow.listing([Follow.untitled], answering: 1), &state)

            #expect(state.shown == nil)
            #expect(state.picker.notice == PickerNotice(text: WindowPicker.tooSmall))
            #expect(state.picker.returnWindow == nil)
            #expect(
                await Launch.sent(fake, state) == [
                    .listRequest(1), .hide(windowID: 42), .listRequest(2),
                ])
            flow.stopTicker(&state)
        }
    }
}
