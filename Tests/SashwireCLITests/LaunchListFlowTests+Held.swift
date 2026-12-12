import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Flow = LaunchListFlowTests
private typealias Loop = ShowFlowLoopTests

extension LaunchListFlowTests {
    // While a launch waits the CLI sends nothing: a window chosen then is
    // shown at once, but its show, and whatever follows it, goes out only
    // once the launch is answered, in the order it was queued.
    @Suite("Launch list flow: held sends", .timeLimit(.minutes(1)))
    struct Held {
        // Kitty-mode keys: Ctrl-C, from ghostty-1.4.0-macos-kitty.tsv
        // "ctrl+c"; up going down, from its "up down, up".
        static let interrupt = "\u{1B}[99;5u"
        static let up = "\u{1B}[1;1:1A"

        @Test(
            "a window chosen while a launch waits is shown, its show sent after the launch's answer"
        )
        func showHeld() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = Flow.steps(over: fake, in: terminal)
            var state = start
            try await Self.chooseWhileStarting(flow, &state)

            #expect(state.shown?.window == ShowRig.window)
            #expect(terminal.written.last == Data(PickerSwitchTests.titleWrite.utf8))
            #expect(await Flow.sent(fake, state) == [.appsRequest(1), Flow.launchNotes(2)])

            // The launch's late answer lets the window list's request and
            // the show go, in that order; the window stays.
            await state.inbox.post(.server(.launchReply(2, Flow.started)))
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)

            #expect(state.shown?.window == ShowRig.window)
            #expect(terminal.written.last == Data(PickerSwitchTests.titleWrite.utf8))
            #expect(
                await Flow.sent(fake, state) == [
                    .appsRequest(1), Flow.launchNotes(2), .listRequest(3), .show(ShowRig.pane),
                ])
        }

        @Test("a held show, then prefix w: show and hide go out in order after the launch's answer")
        func showThenHideHeld() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = Flow.steps(over: fake, in: terminal)
            var state = start
            try await Self.chooseWhileStarting(flow, &state)

            await Flow.type(PickerSwitchTests.kittyWindowsKeys, state)
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)

            #expect(state.shown == nil)
            #expect(await Flow.sent(fake, state) == [.appsRequest(1), Flow.launchNotes(2)])

            await state.inbox.post(.server(.error(Flow.failure.keyed(.request(2)))))
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)

            #expect(
                await Flow.sent(fake, state) == [
                    .appsRequest(1), Flow.launchNotes(2), .listRequest(3), .show(ShowRig.pane),
                    .hide(windowID: 42),
                ])
            flow.stopTicker(&state)
        }

        @Test("a refusal that comes while a show is held answers the launch, not the window")
        func refusalAnswersLaunch() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = Flow.steps(over: fake, in: terminal)
            var state = start
            try await Self.chooseWhileStarting(flow, &state)

            // The launch's failure leaves the window shown; the list
            // request and the show then go out, and are answered in turn.
            await state.inbox.post(.server(.error(Flow.failure.keyed(.request(2)))))
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)

            #expect(state.shown?.window == ShowRig.window)
            #expect(terminal.written.last == Data(PickerSwitchTests.titleWrite.utf8))
            #expect(
                await Flow.sent(fake, state) == [
                    .appsRequest(1), Flow.launchNotes(2), .listRequest(3), .show(ShowRig.pane),
                ])

            await state.inbox.post(.server(.listReply(3, PickerSwitchTests.apps)))
            let refusal = PickerSwitchTests.showRefusal.keyed(.window(42))
            await state.inbox.post(.server(.error(refusal)))
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)

            var picker = PickerRig.listing(PickerSwitchTests.apps)
            picker.note(PickerNotice(text: PickerSwitchTests.showRefusal.message))
            #expect(terminal.written.last == Data(PickerRig.screen(picker).utf8))
            flow.stopTicker(&state)
        }

        @Test("once the launch is answered, the held show goes out and the window's frame is drawn")
        func frameAfterAnswer() async throws {
            let rig = PickerRig()
            async let outcome = rig.run()
            await Self.chooseWhileStarting(in: rig)

            rig.link.push(.launchReply(3, Flow.started))
            await rig.link.waitForSent { $0.contains(where: ShowRig.isShow) }
            rig.link.push(.frame(Loop.frame(1)))
            await rig.terminal.waitForWrites(10)
            // The end of input ends the run if prefix q doesn't.
            rig.terminal.type(ShowRig.quitKeys(.kitty))
            rig.terminal.endInput()

            #expect(await outcome == ShowRig.quit)
            #expect(rig.terminal.written.dropFirst(9).first == (try Loop.drawing(Loop.frame(1))))
            #expect(
                Array(rig.link.sent.dropFirst(PickerRig.openingSends.count)) == [
                    .appsRequest(2), Flow.launchNotes(3), .listRequest(4), .show(ShowRig.pane),
                    .hide(windowID: 42),
                ])
        }

        @Test("Ctrl-C while sends are held quits at once and restores the terminal")
        func quitWhileHeld() async {
            let rig = PickerRig()
            async let outcome = rig.run()
            await Self.chooseWhileStarting(in: rig)

            // The end of input ends the run if Ctrl-C doesn't.
            rig.terminal.type(Self.interrupt)
            rig.terminal.endInput()

            #expect(await outcome == ShowRig.quit)
            #expect(rig.writtenText.dropFirst(8).first == PickerSwitchTests.titleWrite)
            #expect(rig.writtenText.last == ShowRig.leaveKitty)
            #expect(rig.terminal.restoreCount == 1)
            // Nothing after the launch: not the held list request and
            // show, nor a hide of a window the app was never asked to show.
            #expect(
                Array(rig.link.sent.dropFirst(PickerRig.openingSends.count)) == [
                    .appsRequest(2), Flow.launchNotes(3),
                ])
        }

        // In a run in a Kitty terminal, lists Safari's window 42 first,
        // goes down to Launch…, starts Notes, goes back with Esc, where
        // Launch… is still selected, and goes up to window 42 and chooses
        // it while the launch waits: its title row is the ninth write, and
        // its show is held. Requests 2 and 3 follow the opening list's 1.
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
