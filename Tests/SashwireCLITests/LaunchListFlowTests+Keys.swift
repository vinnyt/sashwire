import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Flow = LaunchListFlowTests

extension LaunchListFlowTests {
    // Keys that leave the launch list alone or end the session, and an
    // apps list that comes after the launch list went.
    @Suite("Launch list flow: keys", .timeLimit(.minutes(1)))
    struct Keys {
        // Kitty-mode keys: Ctrl-C, from ghostty-1.4.0-macos-kitty.tsv
        // "ctrl+c"; the prefix, then ?, as Kitty reports Shift-/.
        static let interrupt = "\u{1B}[99;5u"
        static let help = "\u{1B}[93;5u\u{1B}[47:63;2;63u"

        @Test("Ctrl-C quits while an app starts, with the help open")
        func quitWhileStarting() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = Flow.steps(over: fake, in: terminal)
            var state = start
            try await Flow.openListed(flow, &state)

            await Flow.type(Flow.enter, state)
            await Flow.type(Self.help, state)
            await Flow.type(Self.interrupt, state)
            // Ends the loop if Ctrl-C doesn't.
            await state.inbox.post(.inputClosed)
            let end = await PickerSwitchTests.end(of: flow, &state)

            #expect(end == .quit)
            let pages = [
                Flow.screen(LaunchPicker()), Flow.screen(Flow.listed), Flow.screen(Flow.starting),
                HelpTests.screen,
            ]
            #expect(terminal.written == pages.map { Data($0.utf8) })
        }

        @Test("an apps answer that comes after Esc changes nothing")
        func appsAfterEscape() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = Flow.steps(over: fake, in: terminal)
            var state = start
            try await flow.openLaunchList(&state)

            await Flow.type(Flow.escape, state)
            await state.inbox.post(.server(.appsReply(1, Flow.installed)))
            await state.inbox.post(.server(.listReply(2, PickerFlowTests.apps)))
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)

            #expect(state.launcher == nil)
            let pages = [
                Flow.screen(LaunchPicker()), PickerRig.screen(WindowPicker()),
                PickerRig.screen(PickerRig.listing(PickerFlowTests.apps)),
            ]
            #expect(terminal.written == pages.map { Data($0.utf8) })
            #expect(await Flow.sent(fake, state) == [.appsRequest(1), .listRequest(2)])
            flow.stopTicker(&state)
        }
    }
}
