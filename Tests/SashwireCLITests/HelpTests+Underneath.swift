import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Help = HelpTests
private typealias Launch = LaunchListFlowTests

extension HelpTests {
    // What goes on under the help: the app's answers, a closed window, a
    // refusal and a resize change what the pane shows, drawn once the help
    // closes; releases still reach the window; the read's other keys go on
    // to what comes next.
    @Suite("Help: underneath", .timeLimit(.minutes(1)))
    struct Underneath {
        @Test("the app's list under the help is drawn once it closes")
        func listWaits() async throws {
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(in: terminal)
            var state = start
            // The window list's request, so the list answers it.
            await flow.ask(.list, &state)

            try await flow.read(Data(Help.helpKeys.utf8), &state)
            try await flow.handleServerMessage(.listReply(1, PickerFlowTests.apps), &state)
            try await flow.read(Data("x".utf8), &state)

            let page = PickerRig.screen(PickerRig.listing(PickerFlowTests.apps))
            #expect(terminal.written == [Help.screen, page].map { Data($0.utf8) })
        }

        @Test("prefix ? in the launch list shows the help; the apps are drawn once it closes")
        func launchListHelp() async throws {
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(in: terminal)
            var state = start
            try await flow.openLaunchList(&state)

            try await flow.read(Data(Help.helpKeys.utf8), &state)
            try await flow.handleServerMessage(.appsReply(1, Launch.installed), &state)
            try await flow.read(Data("x".utf8), &state)

            let pages = [Launch.screen(LaunchPicker()), Help.screen, Launch.screen(Launch.listed)]
            #expect(terminal.written == pages.map { Data($0.utf8) })
        }

        @Test("an app started under the help is shown once it closes")
        func launchedWaits() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(over: fake, in: terminal)
            var state = start
            try await Launch.openListed(flow, &state)
            try await flow.read(Data("\r".utf8), &state)

            try await flow.read(Data(Help.helpKeys.utf8), &state)
            try await flow.handleServerMessage(.launchReply(2, Launch.started), &state)
            let shown = state.shown != nil
            try await flow.read(Data("x".utf8), &state)

            #expect(shown)
            let window = ResolvedWindow(app: Launch.started, window: Launch.started.windows[0])
            let pages = [Launch.listed, Launch.starting].map { Launch.screen($0) }
            let opened: [Data] = (pages + [Help.screen]).map { Data($0.utf8) }
            let closed = try Help.redrawn(nil, title: window.title)
            #expect(Array(terminal.written.dropFirst()) == opened + closed)
            #expect(await Launch.sent(fake, state).last == .show(Launch.notesPane))
        }

        @Test(
            "a window that closes under the help waits for a new one, its closed row drawn once it closes"
        )
        func closedWindowWaits() async throws {
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(in: terminal)
            var state = await Help.showing(start)

            try await flow.read(Data(Help.helpKeys.utf8), &state)
            try await flow.handleServerMessage(
                .error(ShowFlowLoopTests.Errors.windowClosed.keyed(.window(42))), &state)
            try await flow.read(Data("x".utf8), &state)
            // The redrawn frame is written in the background.
            await flow.output.idle()

            #expect(state.shown?.window == ShowRig.window)
            let opened = [FrameDrawing.deleteImages, Help.screen].map { Data($0.utf8) }
            let closed = try Help.redrawn(
                ShowFlowLoopTests.frame(1), title: ShowRig.title + WindowPicker.closedSuffix)
            #expect(terminal.written == opened + closed)
            flow.stopTicker(&state)
        }

        @Test(
            "a setup refusal under the help leaves the window; the picker is drawn once it closes")
        func setupRefusalWaits() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(over: fake, in: terminal)
            var state = await Help.showing(start)

            try await flow.read(Data(Help.helpKeys.utf8), &state)
            try await flow.handleServerMessage(.error(ShowRig.refusal.keyed(.window(42))), &state)
            let underHelp = terminal.written.count
            try await flow.read(Data("x".utf8), &state)

            #expect(state.shown == nil)
            #expect(underHelp == 3)
            let writes = [
                FrameDrawing.deleteImages, Help.screen, FrameDrawing.deleteImages,
                ShowFlowSetupTests.page,
            ]
            #expect(terminal.written == writes.map { Data($0.utf8) })
            #expect(await Launch.sent(fake, state) == [.hide(windowID: 42), .listRequest(1)])
            flow.stopTicker(&state)
        }

        @Test("a resize under the help draws it again; closing draws the picker at the new size")
        func resizeRedrawsHelp() async throws {
            let short = TerminalWindowSize(rows: 10, columns: 80, pixelWidth: 800, pixelHeight: 200)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(in: terminal)
            var state = start
            try await flow.read(Data(Help.helpKeys.utf8), &state)

            terminal.resize(to: .size(short))
            await state.inbox.post(.signal(.resize))
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)
            try await flow.read(Data("x".utf8), &state)

            let writes = [
                Help.screen, HelpText.screen(columns: 80, rows: 10),
                PickerRig.screen(WindowPicker(), rows: 10),
            ]
            #expect(terminal.written == writes.map { Data($0.utf8) })
        }

        @Test("in the picker, keys read with the ones that open and close the help go on")
        func pickerReadGoesOn() async throws {
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(in: terminal)
            var state = start

            try await flow.read(Data((Help.helpKeys + "xy").utf8), &state)

            var typed = WindowPicker()
            _ = typed.handle(.type("y"), terminalRows: 24)
            let pages = [Help.screen, PickerRig.screen(WindowPicker()), PickerRig.screen(typed)]
            #expect(terminal.written == pages.map { Data($0.utf8) })
        }

        @Test("over a window, keys read with the ones that open and close the help go on")
        func windowReadGoesOn() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(over: fake, in: terminal)
            var state = await Help.showing(start)

            try await flow.read(Data((Help.helpKeys + "xy").utf8), &state)
            // The redrawn frame is written in the background.
            await flow.output.idle()

            let opened = [FrameDrawing.deleteImages, Help.screen].map { Data($0.utf8) }
            #expect(terminal.written == opened + (try Help.redrawn(ShowFlowLoopTests.frame(1))))
            let sent = await Launch.sent(fake, state)
            #expect(ShowRig.inputs(sent) == ShowFlowInputTests.stroke(0x10, "y"))
        }

        @Test(
            "a release under the help reaches the window; a modifier or a stalled tap doesn't close it"
        )
        func releaseReachesWindow() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(over: fake, in: terminal)
            var state = await Help.showing(start, modes: ShowRig.kitty)
            // a going down, sent and held.
            try await flow.read(Data("\u{1B}[97;;97u".utf8), &state)
            try await flow.read(Data(Help.kittyHelpKeys.utf8), &state)

            // Left Shift going down, then a click: dropped.
            try await flow.read(Data("\u{1B}[57441;2u\u{1B}[<0;100;100M".utf8), &state)
            // A lone ESC: Kitty keys send Esc as a CSI sequence.
            try await flow.read(Data("\u{1B}".utf8), &state)
            state.idleTimer?.cancel()
            try await flow.handleIdle(state.idleToken, &state)
            // a going up.
            try await flow.read(Data("\u{1B}[97;1:3u".utf8), &state)

            #expect(state.helpOpen)
            #expect(
                terminal.written == [FrameDrawing.deleteImages, Help.screen].map { Data($0.utf8) })
            let sent = await Launch.sent(fake, state)
            #expect(ShowRig.inputs(sent) == ShowFlowInputTests.stroke(0x00, "a"))
        }

        @Test("a button's release and focus lost under the help reach the window")
        func buttonsReleased() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(over: fake, in: terminal)
            var state = await Help.showing(start, modes: ShowRig.kitty)
            state.shown?.pointer = try ForwarderRig.geometry()
            // Left and right going down at pixel (400, 250), in the picture.
            try await flow.read(Data("\u{1B}[<0;400;250M\u{1B}[<2;400;250M".utf8), &state)
            try await flow.read(Data(Help.kittyHelpKeys.utf8), &state)

            // Middle going down: dropped. Left going up, then focus lost,
            // which lets right go.
            try await flow.read(Data("\u{1B}[<1;400;250M".utf8), &state)
            try await flow.read(Data("\u{1B}[<0;400;250m".utf8), &state)
            try await flow.read(Data("\u{1B}[O".utf8), &state)

            #expect(state.helpOpen)
            let mouse = ShowRig.inputs(await Launch.sent(fake, state)).compactMap { input in
                guard case .mouse(let event) = input else {
                    return nil as MouseEvent?
                }

                return event
            }
            #expect(mouse.map(\.button) == [.left, .right, .left, .right])
            #expect(mouse.map(\.action) == [.down, .down, .up, .up])
        }
    }
}

extension HelpTests {
    // Runs the loop until it has taken every event posted and waits for
    // the next, then ends it: an end posted with them would come before a
    // waiting frame, as the inbox hands out other events first. A child
    // task yields until the loop waits, as `ShowInboxTests` does, so no
    // clock is involved; it stops once the loop has ended.
    static func loopUntilIdle(_ flow: ShowFlow, _ state: inout ShowState) async {
        let inbox = state.inbox
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                while await !inbox.hasWaiter, !Task.isCancelled {
                    await Task.yield()
                }
                await inbox.post(.inputClosed)
            }
            await PickerFlowTests.loop(flow, &state)
            group.cancelAll()
        }
    }
}
