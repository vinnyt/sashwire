import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Help = HelpTests
private typealias Launch = LaunchListFlowTests

extension HelpTests {
    // The help names the keys after Ctrl-], so Ctrl-] that closes it also
    // arms the prefix: the key after it is the prefix's, never sent.
    // Driven a step at a time in a legacy terminal.
    @Suite("Help: the prefix closes it", .timeLimit(.minutes(1)))
    struct Prefix {
        // Ctrl-], in legacy keys.
        static let prefix = "\u{1D}"

        @Test("in the picker, Ctrl-] closes the help and arms the prefix: ? reopens it, q quits")
        func pickerArms() async throws {
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(in: terminal)
            var state = start
            try await flow.read(Data(Help.helpKeys.utf8), &state)

            try await flow.read(Data(Self.prefix.utf8), &state)
            let closed = !state.helpOpen
            try await flow.read(Data("?".utf8), &state)
            let reopened = state.helpOpen
            try await flow.read(Data(Self.prefix.utf8), &state)
            let end = await Self.end(reading: "q", flow, &state)

            #expect(closed)
            #expect(reopened)
            #expect(end == .quit)
            let page = PickerRig.screen(WindowPicker())
            let writes = [Help.screen, page, Help.screen, page]
            #expect(terminal.written == writes.map { Data($0.utf8) })
        }

        @Test("in the launch list, Ctrl-] closes the help and arms the prefix: ? reopens it")
        func launchListArms() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(over: fake, in: terminal)
            var state = start
            try await Launch.openListed(flow, &state)
            try await flow.read(Data(Help.helpKeys.utf8), &state)

            try await flow.read(Data(Self.prefix.utf8), &state)
            let closed = !state.helpOpen
            try await flow.read(Data("?".utf8), &state)

            #expect(closed)
            #expect(state.helpOpen)
            let writes = [
                Launch.screen(LaunchPicker()), Launch.screen(Launch.listed), Help.screen,
                Launch.screen(Launch.listed), Help.screen,
            ]
            #expect(terminal.written == writes.map { Data($0.utf8) })
            #expect(await Launch.sent(fake, state) == [.appsRequest(1)])
        }

        @Test("over a window, Ctrl-] closes the help and arms the prefix: w picks, nothing typed")
        func windowArms() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(over: fake, in: terminal)
            var state = await Help.showing(start)
            try await flow.read(Data(Help.helpKeys.utf8), &state)

            try await flow.read(Data(Self.prefix.utf8), &state)
            let closed = !state.helpOpen && state.shown != nil
            try await flow.read(Data("w".utf8), &state)

            #expect(closed)
            #expect(state.shown == nil)
            #expect(state.picker.returnWindow == ShowRig.window)
            #expect(await Launch.sent(fake, state) == [.hide(windowID: 42), .listRequest(1)])
            flow.stopTicker(&state)
        }

        @Test("over a window, Ctrl-] closes the help, then q quits")
        func windowQuits() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let (flow, start) = PickerRig.steps(over: fake)
            var state = await Help.showing(start)
            try await flow.read(Data(Help.helpKeys.utf8), &state)

            try await flow.read(Data(Self.prefix.utf8), &state)
            let end = await Self.end(reading: "q", flow, &state)

            #expect(end == .quit)
            #expect(await Launch.sent(fake, state).isEmpty)
        }

        // How reading `keys` ends the session; nil if it goes on.
        static func end(reading keys: String, _ flow: ShowFlow, _ state: inout ShowState) async
            -> ShowEnd?
        {
            do throws(ShowEnd) {
                try await flow.read(Data(keys.utf8), &state)
            } catch {
                return error
            }
            return nil
        }
    }
}
