import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Flow = LaunchListFlowTests
private typealias Loop = ShowFlowLoopTests

extension LaunchListFlowTests {
    // While a launch waits the CLI sends as it does at any other time: a
    // window chosen then is shown, and its show, input and hide go out at
    // once; the lists' tickers ask again, and a launch of another app goes
    // out, while the same app isn't launched again. The launch's answer,
    // when it comes, answers the launch alone.
    @Suite("Launch list flow: while a launch waits", .timeLimit(.minutes(1)))
    struct Waiting {
        // Kitty-mode keys, from ghostty-1.4.0-macos-kitty.tsv: Ctrl-C, from
        // "ctrl+c"; up going down, from "up down, up"; a going down, from
        // "a with its text".
        static let interrupt = "\u{1B}[99;5u"
        static let up = "\u{1B}[1;1:1A"
        static let typedA = "\u{1B}[97;;97u"

        // The app refusing a second launch while it starts the first.
        static let alreadyStarting = "Sashwire.app is already starting an app."

        @Test("a window chosen while a launch waits is shown, and its show goes out at once")
        func showAtOnce() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = Flow.steps(over: fake, in: terminal)
            var state = start
            try await Self.chooseWhileStarting(flow, &state)

            // No launch answer yet.
            #expect(state.shown?.window == ShowRig.window)
            #expect(terminal.written.last == Data(PickerSwitchTests.titleWrite.utf8))
            #expect(
                await Flow.sent(fake, state) == [
                    .appsRequest(1), Flow.launchNotes(2), .listRequest(3), .show(ShowRig.pane),
                ])
            flow.stopTicker(&state)
        }

        @Test("the launch's late answer after a window was chosen changes nothing")
        func lateAnswer() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = Flow.steps(over: fake, in: terminal)
            var state = start
            try await Self.chooseWhileStarting(flow, &state)
            let sent = await Flow.sent(fake, state)

            await state.inbox.post(.server(.launchReply(2, Flow.started)))
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)

            #expect(state.shown?.window == ShowRig.window)
            #expect(terminal.written.last == Data(PickerSwitchTests.titleWrite.utf8))
            #expect(await Flow.sent(fake, state) == sent)
            flow.stopTicker(&state)
        }

        @Test("a show, then prefix w, while a launch waits: show and hide go out at once")
        func showThenHide() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let (flow, start) = Flow.steps(over: fake, in: FakeTerminal(.size(ShowRig.fullSize)))
            var state = start
            try await Self.chooseWhileStarting(flow, &state)

            await Flow.type(PickerSwitchTests.kittyWindowsKeys, state)
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)

            // No launch answer yet; the window list's request still waits.
            #expect(state.shown == nil)
            #expect(
                await Flow.sent(fake, state) == [
                    .appsRequest(1), Flow.launchNotes(2), .listRequest(3), .show(ShowRig.pane),
                    .hide(windowID: 42),
                ])
            flow.stopTicker(&state)
        }

        // Spec: input goes out while a launch waits.
        @Test("input goes out while a launch waits")
        func inputGoesOut() async throws {
            let rig = PickerRig()
            async let outcome = rig.run()
            await Self.chooseWhileStarting(in: rig)

            // No launch answer: the window's first frame, then a typed a.
            rig.link.push(.frame(Loop.frame(1)))
            await rig.terminal.waitForWrites(10)
            rig.terminal.type(Self.typedA)
            await rig.link.waitForSent { $0.contains(where: PickerRequestsTests.Session.isInput) }
            // The end of input ends the run if prefix q doesn't.
            rig.terminal.type(ShowRig.quitKeys(.kitty))
            rig.terminal.endInput()

            #expect(await outcome == ShowRig.quit)
            let sent = rig.link.sent
            let show = try #require(sent.firstIndex(of: .show(ShowRig.pane)))
            let input = try #require(sent.firstIndex(where: PickerRequestsTests.Session.isInput))
            #expect(input > show)
        }

        @Test("Ctrl-C while a launch waits hides the shown window and restores the terminal")
        func quitWhileWaiting() async {
            let rig = PickerRig()
            async let outcome = rig.run()
            await Self.chooseWhileStarting(in: rig)

            // The cleanup sends the hide only when no send is under way.
            // Waiting for the show to be recorded doesn't prove that:
            // FakeLink records it before its send returns, and the sender
            // goes idle a few actor hops later. No test seam shows the
            // sender idle; Ctrl-C's way to the cleanup is longer. The end
            // of input ends the run if Ctrl-C doesn't.
            await rig.link.waitForSent { $0.contains(where: ShowRig.isShow) }
            rig.terminal.type(Self.interrupt)
            rig.terminal.endInput()

            #expect(await outcome == ShowRig.quit)
            #expect(rig.writtenText.dropFirst(8).first == PickerSwitchTests.titleWrite)
            #expect(rig.writtenText.last == ShowRig.leaveKitty)
            #expect(rig.terminal.restoreCount == 1)
            #expect(
                Array(rig.link.sent.dropFirst(PickerRig.openingSends.count)) == [
                    .appsRequest(2), Flow.launchNotes(3), .listRequest(4), .show(ShowRig.pane),
                    .hide(windowID: 42),
                ])
        }

        // Owner default: refresh while a launch waits.
        @Test("the window list's ticker asks for the list while a launch waits")
        func windowListTicks() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let (flow, start) = Flow.steps(over: fake, in: FakeTerminal(.size(ShowRig.fullSize)))
            var state = start
            try await Flow.openListed(flow, &state)

            // Enter on Notes, Esc, the window list's answer, then a tick.
            await Flow.type(Flow.enter, state)
            await Flow.type(Flow.escape, state)
            await state.inbox.post(.server(.listReply(3, PickerFlowTests.apps)))
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)
            await flow.handleTick(state.tickToken, &state)

            #expect(await Flow.sent(fake, state).last == .listRequest(4))
            flow.stopTicker(&state)
        }

        @Test("the launch list's ticker, refused for setup, asks for the apps while a launch waits")
        func launchListTicks() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let (flow, start) = Flow.steps(over: fake, in: FakeTerminal(.size(ShowRig.fullSize)))
            var state = start
            try await Flow.openListed(flow, &state)

            // Enter on Notes, Esc, Enter on Launch…, the only row while the
            // window list reads; its apps refused for setup, then a tick.
            await Flow.type(Flow.enter, state)
            await Flow.type(Flow.escape, state)
            await Flow.type(Flow.enter, state)
            await state.inbox.post(.server(.error(Flow.Answers.refusal.keyed(.request(4)))))
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)
            await flow.handleTick(state.tickToken, &state)

            #expect(await Flow.sent(fake, state).last == .appsRequest(5))
            flow.stopTicker(&state)
        }

        // Owner default: a launch of another app goes out.
        @Test(
            "a launch of another app while one starts goes out; its refusal shows in the header")
        func secondLaunch() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = Flow.steps(over: fake, in: terminal)
            var state = start
            try await Self.chooseAgain(Flow.down + Flow.enter, flow, &state)
            let sent = await Flow.sent(fake, state)

            await state.inbox.post(.server(.error(Self.busy(5))))
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)

            #expect(sent.last == .launch(5, Flow.installed[1].target))
            var failed = Flow.listed
            _ = failed.handle(.move(1), terminalRows: 24)
            _ = failed.handle(.choose, terminalRows: 24)
            failed.failed(Self.alreadyStarting)
            let page = Flow.screen(failed)
            #expect(terminal.written.last == Data(page.utf8))
            #expect(page.contains(Self.alreadyStarting))
            #expect(state.launcher?.status == .listed)
            flow.stopTicker(&state)
        }

        // 1.1 held the second launch, so the first's answer showed the
        // window. Sent, the app would refuse it as busy, the list would
        // stop starting, and the first's answer would be dropped.
        @Test(
            "the same app chosen again while it starts isn't launched again; its window shows")
        func sameAppAgain() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = Flow.steps(over: fake, in: terminal)
            var state = start
            try await Self.chooseAgain(Flow.enter, flow, &state)

            // The app's refusal had a second launch gone out, as request 5,
            // then the first launch's answer.
            await state.inbox.post(.server(.error(Self.busy(5))))
            await state.inbox.post(.server(.launchReply(2, Flow.started)))
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)

            let window = ResolvedWindow(app: Flow.started, window: Flow.started.windows[0])
            #expect(state.shown?.window == window)
            let title =
                TerminalControl.clearScreen + TerminalControl.titleRow(window.title, columns: 80)
            let writes = [Flow.screen(Flow.starting), title].map { Data($0.utf8) }
            #expect(Array(terminal.written.suffix(2)) == writes)
            let sent = await Flow.sent(fake, state)
            #expect(
                sent == [
                    .appsRequest(1), Flow.launchNotes(2), .listRequest(3), .appsRequest(4),
                    .show(Flow.notesPane),
                ])
            flow.stopTicker(&state)
        }

        // The app refusing request `id`, a launch, while one starts.
        static func busy(_ id: RequestID) -> ErrorReply {
            ErrorReply(code: .internal, message: alreadyStarting, key: .request(id))
        }

        // Starts Notes in the launch list, goes back with Esc, opens a
        // fresh launch list with Enter on Launch…, the only row while the
        // window list reads, lists the apps there, and types `keys`.
        static func chooseAgain(_ keys: String, _ flow: ShowFlow, _ state: inout ShowState)
            async throws
        {
            try await Flow.openListed(flow, &state)
            await Flow.type(Flow.enter, state)
            await Flow.type(Flow.escape, state)
            await Flow.type(Flow.enter, state)
            await state.inbox.post(.server(.appsReply(4, Flow.installed)))
            await Flow.type(keys, state)
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)
        }

        // In a run in a Kitty terminal, lists Safari's window 42 first,
        // goes down to Launch…, starts Notes, goes back with Esc, where
        // Launch… is still selected, and goes up to window 42 and chooses
        // it while the launch waits: its title row is the ninth write.
        // Requests 2, 3 and 4 follow the opening list's 1.
        static func chooseWhileStarting(in rig: PickerRig) async {
            await rig.open(ShowRig.kittyOK)
            rig.link.push(.listReply(1, PickerSwitchTests.apps))
            await rig.terminal.waitForWrites(4)
            rig.terminal.type(Flow.down + Flow.down + Flow.enter)
            await rig.link.waitForSent { $0.contains(.appsRequest(2)) }
            rig.link.push(.appsReply(2, Flow.installed))
            await rig.terminal.waitForWrites(6)
            rig.terminal.type(Flow.enter)
            await rig.link.waitForSent { $0.contains(Flow.launchNotes(3)) }
            rig.terminal.type(Flow.escape)
            await rig.terminal.waitForWrites(8)
            rig.terminal.type(Self.up + Self.up + Flow.enter)
            await rig.terminal.waitForWrites(9)
        }

        // The same steps driven one at a time, with the window list
        // listing Safari's window 42 first.
        static func chooseWhileStarting(_ flow: ShowFlow, _ state: inout ShowState)
            async throws
        {
            state.picker.listed(PickerSwitchTests.apps)
            try await Flow.openListed(flow, &state)
            await Flow.type(Flow.enter, state)
            await Flow.type(Flow.escape, state)
            await Flow.type(Flow.enter, state)
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)
        }
    }
}
