import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Flow = LaunchListFlowTests

extension PickerRequestsTests {
    // The session's requests as the app gets them: none lost to a full
    // sender, so each answer still finds its request, and none asked
    // again while one of its kind is out. Driven a step at a time in a
    // Kitty terminal.
    @Suite("Picker requests: in the session", .timeLimit(.minutes(1)))
    struct Session {
        @Test("with the sender's queue full, requests, show and hide go, and the picker works on")
        func fullSender() async throws {
            let fake = FakeLink([], then: .staysOpen, sending: .heldAfter(0))
            let (flow, start) = Flow.steps(over: fake, in: FakeTerminal(.size(ShowRig.fullSize)))
            var state = start
            await LinkSenderTests.fill(state.sender, fake)

            // The window list, then Launch…, its only row while it reads,
            // and both answers; Enter on Notes and its window; prefix w.
            try await flow.enterWindowList(&state)
            await Flow.type(Flow.enter, state)
            await state.inbox.post(.server(.listReply(1, PickerFlowTests.apps)))
            await state.inbox.post(.server(.appsReply(2, Flow.installed)))
            await Flow.type(Flow.enter, state)
            await state.inbox.post(.server(.launchReply(3, Flow.started)))
            await Flow.type(PickerSwitchTests.kittyWindowsKeys, state)
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)

            #expect(state.shown == nil)
            #expect(state.requests.oldest == .list)
            fake.releaseSends()
            await fake.waitForSent { $0.count > LinkSender.pendingLimit }
            let sent = await Flow.sent(fake, state).filter { !Self.isInput($0) }
            #expect(
                sent == [
                    .listRequest(1), .appsRequest(2), Flow.launchNotes(3), .show(Flow.notesPane),
                    .hide(windowID: 7), .listRequest(4),
                ])
            flow.stopTicker(&state)
        }

        @Test("with a silent app, Launch… and Esc again and again ask for the apps once")
        func launchToggles() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = Flow.steps(over: fake, in: terminal)
            var state = start
            try await flow.enterWindowList(&state)

            // Launch…, the window list's only row while it reads, and Esc,
            // five times; Launch… once more, then the app's answers.
            for _ in 1...5 {
                await Flow.type(Flow.enter, state)
                await Flow.type(Flow.escape, state)
            }
            await Flow.type(Flow.enter, state)
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)
            let asked = await Flow.sent(fake, state)
            await state.inbox.post(.server(.listReply(1, PickerFlowTests.apps)))
            await state.inbox.post(.server(.appsReply(2, Flow.installed)))
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)

            #expect(asked == [.listRequest(1), .appsRequest(2)])
            // The one answer lists the apps in the launch list up now.
            #expect(terminal.written.last == Data(Flow.screen(Flow.listed).utf8))
            #expect(state.requests.isEmpty)
            flow.stopTicker(&state)
        }

        // Ruling P2: ids count the requests that go out.
        @Test("a request dropped as a repeat takes no id: the next one sent takes the next")
        func droppedTakesNoID() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let (flow, start) = Flow.steps(over: fake, in: FakeTerminal(.size(ShowRig.fullSize)))
            var state = start
            try await flow.enterWindowList(&state)

            // Launch…, the window list's only row while it reads, then Esc
            // and Launch… again: their list and apps requests are dropped,
            // as theirs wait. Once both are answered, Esc asks for the list.
            await Flow.type(Flow.enter, state)
            await Flow.type(Flow.escape, state)
            await Flow.type(Flow.enter, state)
            await state.inbox.post(.server(.listReply(1, PickerFlowTests.apps)))
            await state.inbox.post(.server(.appsReply(2, Flow.installed)))
            await Flow.type(Flow.escape, state)
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)
            let sent = await Flow.sent(fake, state)

            #expect(sent == [.listRequest(1), .appsRequest(2), .listRequest(3)])
            flow.stopTicker(&state)
        }

        @Test("with a silent app, prefix w and Esc again and again ask for the windows no more")
        func windowToggles() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let (flow, start) = Flow.steps(over: fake, in: FakeTerminal(.size(ShowRig.fullSize)))
            var state = start
            state.picker.listed(PickerSwitchTests.apps)
            try await flow.enterWindowList(&state)

            // Enter on window 42; then prefix w and Esc back to it, five
            // times, while the list request waits.
            await Flow.type(Flow.enter, state)
            for _ in 1...5 {
                await Flow.type(PickerSwitchTests.kittyWindowsKeys, state)
                await Flow.type(Flow.escape, state)
            }
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)

            #expect(state.shown?.window == ShowRig.window)
            let toggle: [Message] = [.hide(windowID: 42), .show(ShowRig.pane)]
            let toggles = Array(repeating: toggle, count: 5).flatMap { $0 }
            #expect(
                await Flow.sent(fake, state) == [.listRequest(1), .show(ShowRig.pane)] + toggles)
            #expect(state.requests.oldest == .list)
            flow.stopTicker(&state)
        }

        // Whether `message` is input, as the messages filling a sender
        // are (`LinkSenderTests.fill(_:_:)`).
        static func isInput(_ message: Message) -> Bool {
            guard case .input = message else {
                return false
            }

            return true
        }
    }
}
