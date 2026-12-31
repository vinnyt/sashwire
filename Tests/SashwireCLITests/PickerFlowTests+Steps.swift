import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Flow = PickerFlowTests
private typealias Rig = PickerRig

extension PickerFlowTests {
    // The picker's steps driven one at a time: ticks, the ticker, app
    // messages, frames and keys.
    @Suite("Picker flow: steps", .timeLimit(.minutes(1)))
    struct Steps {
        // A message queued after the step under test. Every send waits in
        // these tests, so the first message queued is the only one tried:
        // when it is the marker, the step queued nothing.
        static let marker = Message.clientInfo(ClientInfo(sshClient: nil))

        @Test("a tick of an earlier ticker asks for nothing")
        func staleTickIgnored() async {
            let fake = FakeLink([], then: .staysOpen, sending: .heldAfter(0))
            let (flow, start) = Rig.steps(over: fake)
            var state = start
            flow.startTicker(every: WindowPicker.refreshInterval, &state)
            let stale = state.tickToken
            flow.startTicker(every: WindowPicker.refreshInterval, &state)

            await state.inbox.post(.tick(stale))
            await state.inbox.post(.inputClosed)
            await Flow.loop(flow, &state)
            await state.sender.queue(Self.marker)

            await fake.waitForAttempted { !$0.isEmpty }
            #expect(fake.attempted == [Self.marker])
            #expect(state.requests.isEmpty)
            flow.stopTicker(&state)
            await fake.close()
        }

        @Test("an error with no request waiting, and other messages, change nothing")
        func unaskedErrorDropped() async throws {
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = Rig.steps(in: terminal)
            var state = start

            await state.inbox.post(.server(.error(Flow.refusal.keyed(.request(1)))))
            await state.inbox.post(.server(.status(ShowFlowEndTests.status)))
            await state.inbox.post(.inputClosed)
            await Flow.loop(flow, &state)

            #expect(terminal.written.isEmpty)
        }

        @Test("the ticker posts a tick every refresh interval until it is stopped")
        func tickerTicks() async {
            let sleeper = FakeSleeper(.stepped)
            let (flow, start) = Rig.steps(sleeper: sleeper)
            var state = start
            flow.startTicker(every: WindowPicker.refreshInterval, &state)
            let token = state.tickToken
            let ticker = state.ticker

            sleeper.advance()
            let first = await state.inbox.next()
            sleeper.advance()
            let second = await state.inbox.next()
            flow.stopTicker(&state)
            await ticker?.value

            #expect(first == .tick(token))
            #expect(second == .tick(token))
            #expect(state.tickToken != token)
            #expect(sleeper.recorded.allSatisfy { $0 == WindowPicker.refreshInterval })
        }

        @Test("entering the window list while a launch waits sends the list request at once")
        func listSentWhileLaunchWaits() async throws {
            // Sends go out here, so the marker is tried after what the step
            // queued.
            let fake = FakeLink([], then: .staysOpen)
            let (flow, start) = Rig.steps(over: fake)
            var state = start
            let notes = LaunchTarget(
                bundleID: "com.apple.Notes", folder: .system, fileName: "Notes.app")
            // Put out past the sender, numbered by the link as the run's
            // request 1, so the list request is its 2.
            state.requests.sent(await flow.link.nextRequestID(), as: .launch(notes))

            try await flow.enterWindowList(&state)
            await state.sender.queue(Self.marker)

            await fake.waitForAttempted { $0.contains(Self.marker) }
            #expect(fake.attempted == [.listRequest(2), Self.marker])
            #expect(state.requests.waits(.list))
            flow.stopTicker(&state)
            await fake.close()
        }

        @Test("a lone Esc in legacy mode quits once the parser's wait is over")
        func legacyEscapeQuits() async {
            let (flow, start) = Rig.steps()
            var state = start

            // The loop takes the probe's leftover input as one read, then
            // the Esc as the next: the event its idle timer would post.
            let escapeRead = state.idleToken + 2
            await state.inbox.post(.input(Data("\u{1B}".utf8)))
            await state.inbox.post(.inputIdle(escapeRead))
            // Ends the loop if the Esc doesn't.
            await state.inbox.post(.inputClosed)
            let end = await PickerSwitchTests.end(of: flow, &state)

            #expect(end == .quit)
            state.idleTimer?.cancel()
        }

        @Test("Enter swaps the picker's ticker for the hint's: a tick of the picker's asks nothing")
        func enterStopsTicker() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let sleeper = FakeSleeper(.never)
            let (flow, start) = Rig.steps(over: fake, sleeper: sleeper)
            var state = start
            try await flow.enterWindowList(&state)
            try await flow.handleServerMessage(.listReply(1, Flow.apps), &state)
            let pickerToken = state.tickToken

            try await flow.read(Data("\r".utf8), &state)
            // Its first frame came: the hint asks only after it.
            state.shown?.lastFrame = ShowFlowLoopTests.frame(1)
            let hintToken = state.tickToken
            await state.inbox.post(.tick(pickerToken))
            await state.inbox.post(.tick(hintToken))
            await state.inbox.post(.inputClosed)
            await Flow.loop(flow, &state)
            await state.sender.queue(Self.marker)

            #expect(state.shown != nil)
            #expect(state.ticker != nil)
            #expect(hintToken != pickerToken)
            // Sent in order: only the hint's tick asked for the list.
            await fake.waitForSent { $0.last == Self.marker }
            #expect(
                fake.sent == [.listRequest(1), .show(ShowRig.pane), .listRequest(2), Self.marker])
            // The picker's ticker's sleep, then the hint's, cancelled.
            flow.stopTicker(&state)
            await sleeper.waitForCancellations(2)
            #expect(
                sleeper.recorded.sorted() == [
                    WindowPicker.refreshInterval, ShownWindow.hintInterval,
                ])
        }

        @Test("a frame that arrives while the picker is up is dropped")
        func framesDropped() async throws {
            let (flow, start) = Rig.steps()
            var state = start
            try await flow.startPicker(client: ClientInfo(sshClient: nil), &state)

            await state.inbox.post(.frame(ShowFlowLoopTests.frame(1)))
            await state.inbox.post(.frame(ShowFlowLoopTests.frame(2)))

            // A kept frame would have been replaced by the next.
            #expect(await state.inbox.counts.replaced == 0)
            flow.stopTicker(&state)
        }

        // The spec's "Asking": nothing is sent before the second Enter, and
        // only that show says the person agreed.
        @Test("Enter on a row in the Dock asks first; only the second Enter shows it, agreed")
        func askBeforeShow() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let (flow, start) = Rig.steps(over: fake)
            var state = start
            try await flow.enterWindowList(&state)
            let docked = AppFixtures.notes(7, "Groceries", at: .dock)
            try await flow.handleServerMessage(.listReply(1, [docked]), &state)

            try await flow.read(Data("\r".utf8), &state)
            #expect(state.shown == nil)
            #expect(state.picker.asking?.window.id == 7)

            try await flow.read(Data("\r".utf8), &state)
            await fake.waitForSent { !Self.shows($0).isEmpty }
            let pane = PaneSize(windowID: 7, pixelWidth: 800, pixelHeight: 460)
            let agreed = PaneSize(
                windowID: 7, pixelWidth: 800, pixelHeight: 460, bringHere: .agreed)
            // In order: one show only, after both Enters, and it agreed.
            #expect(fake.sent == [.listRequest(1), .show(agreed)])
            // The pane kept for the resize check carries no agreement.
            #expect(state.shown?.pane == pane)
            flow.stopTicker(&state)
        }

        // Two Enters in one read, as a quick double press over a slow link
        // brings: the first asks, and the ask is drawn before any key can
        // answer it, so the second is dropped.
        @Test("two Enters in one read on a row in the Dock draw the ask and send nothing")
        func doubleEnterOnlyAsks() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = Rig.steps(over: fake, in: terminal)
            var state = start
            try await flow.enterWindowList(&state)
            let docked = AppFixtures.notes(7, "Groceries", at: .dock)
            try await flow.handleServerMessage(.listReply(1, [docked]), &state)

            try await flow.read(Data("\r\r".utf8), &state)
            await state.sender.queue(Self.marker)

            // Sent in order: the marker after the list request alone.
            await fake.waitForSent { $0.last == Self.marker }
            #expect(fake.sent == [.listRequest(1), Self.marker])
            #expect(state.picker.asking?.window.id == 7)
            #expect(state.shown == nil)
            let drawn = terminal.written.last.flatMap { String(bytes: $0, encoding: .utf8) }
            #expect(drawn?.contains(PlaceText.ask(.dock).text) == true)
            flow.stopTicker(&state)
        }

        // Review Focus 1.
        @Test("Esc back before the list arrives sends its show without agreement")
        func escBackSendsNoAgreement() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = Rig.steps(over: fake, in: terminal)
            var state = start
            state.modes = ShowRig.kitty
            state.keys = PickerKeys(modes: ShowRig.kitty)
            try await flow.showWindow(ShowRig.window, origin: .picker, &state)
            state.shown?.lastFrame = ShowFlowLoopTests.frame(1)

            // The window went to the Dock; Esc comes before any list.
            try await flow.pickAnother(&state)
            try await flow.read(Data(PickerSwitchTests.kittyEscape.utf8), &state)

            await fake.waitForSent { Self.shows($0).count == 2 }
            #expect(Self.shows(fake.sent) == [ShowRig.pane, ShowRig.pane])
            #expect(Self.shows(fake.sent).allSatisfy { $0.bringHere == nil })
            flow.stopTicker(&state)
        }

        // The panes of the `show` messages among `messages`, in order.
        private static func shows(_ messages: [Message]) -> [PaneSize] {
            messages.compactMap { message in
                guard case .show(let pane) = message else {
                    return nil
                }

                return pane
            }
        }
    }
}
