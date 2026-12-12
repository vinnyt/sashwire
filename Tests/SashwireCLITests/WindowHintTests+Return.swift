import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Hint = WindowHintTests

extension WindowHintTests {
    // Esc back to the window prefix w left: a new show, whose count
    // starts from the list the picker showed, not the first show's.
    @Suite("Window hint: Esc back", .timeLimit(.minutes(1)))
    struct Return {
        @Test("a list refreshes the window Esc goes back to: its app and its title")
        func listRefreshesReturn() {
            let safari = AppEntry(
                pid: AppFixtures.safari.pid, bundleID: AppFixtures.safari.bundleID,
                name: AppFixtures.safari.name,
                windows: [
                    WindowEntry(id: 42, title: "Docs", width: 1440, height: 900),
                    AppFixtures.window(50, "New"),
                ])
            var picker = WindowPicker()
            picker.returnWindow = ShowRig.window

            picker.listed([AppFixtures.notes(7, "Groceries"), safari])

            #expect(picker.returnWindow == ResolvedWindow(app: safari, window: safari.windows[0]))
        }

        @Test("Esc back after prefix w counts the windows from the picker's list")
        func escapeBackRecounts() async throws {
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = PickerRig.steps(in: terminal)
            var state = start
            state.modes = ShowRig.kitty
            state.keys = PickerKeys(modes: ShowRig.kitty)
            let three = Hint.safari(more: 2)
            let window = ResolvedWindow(app: three, window: three.windows[0])
            try await flow.showWindow(window, origin: .picker, &state)
            state.shown?.lastFrame = ShowFlowLoopTests.frame(1)

            // The app opened a fourth window; the picker lists it.
            try await flow.pickAnother(&state)
            try await flow.handlePickerMessage(Hint.listing(more: 3, answering: 1), &state)
            try await flow.read(Data(PickerSwitchTests.kittyEscape.utf8), &state)
            state.shown?.lastFrame = ShowFlowLoopTests.frame(2)
            let startWindows = state.shown?.startWindows
            try await Hint.answerTick(Hint.listing(more: 3, answering: 2), flow, &state)
            let fourCounted = state.shown?.extraWindows
            try await Hint.answerTick(Hint.listing(more: 4, answering: 3), flow, &state)

            #expect(startWindows == 4)
            #expect(fourCounted == 0)
            #expect(terminal.written.last == Data(Hint.titleRow(1).utf8))
            flow.stopTicker(&state)
        }
    }
}
