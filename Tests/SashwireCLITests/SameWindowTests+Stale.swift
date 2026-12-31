import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Launch = LaunchListFlowTests
private typealias Split = PaneSplitTests

// A question holds while the pane it names has the window's frames. When
// that pane closes, lets the window go or waits for the app's new one,
// the question goes and the asking pane's page is drawn again. The window
// isn't shown: chosen again, it is shown without asking (the whole-branch
// review of increment 3b).
extension SameWindowTests {
    static let three = PaneID(3)

    // Every image deleted, in a write of its own.
    static let deleted = Data(FrameDrawing.deleteImages.utf8)

    // Pane 2, unfocused, asks about 7; prefix x closes pane 1, which shows
    // it. The pane left is 1.1's lone picker, where Ctrl-C ends the run.
    @Test("closing the pane a question names drops it: the pane left is 1.1's picker")
    func closeDropsQuestion() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Self.askingUnfocused(flow, start)
        let before = terminal.written.count

        try await flow.read(Data("\u{1D}x".utf8), &state)

        let writes = Array(terminal.written.dropFirst(before))
        let page = Data(PickerRig.screen(state.picker).utf8)
        #expect(state.layout.panes == [Self.two] && Split.agrees(state))
        #expect(state.panes.current.question == nil)
        #expect(writes == [Self.deleted, page])
        #expect(Self.hides(await Launch.sent(fake, state)) == [.hide(windowID: 7)])
        let end = await Self.ending("\u{03}", flow, &state)
        #expect(end == .quit)
        PaneTicksTests.stopTicks(flow, &state)
    }

    // Pane 1's window 7 fails, or closes, while focused pane 2 asks about
    // it: pane 1 lets it go, or waits for the app's new window.
    @Test(
        "the pane a question names letting the window go drops it; chosen again, it is shown",
        arguments: [ErrorCode.internal, .permissionMissing, .noSuchWindow])
    func letGoDropsQuestion(_ code: ErrorCode) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Self.asked(flow, start)
        var asked = state.picker
        let page = PaneTitle.pickerScreen(
            asked.page(terminalRows: Self.right.rows), on: Self.right, mark: .focused)
        let before = terminal.written.count
        let failure = ErrorReply(code: code, message: "Groceries went.", key: .window(7))

        try await flow.handleServerMessage(.error(failure), &state)
        _ = state.panes.act(on: state.layout.focused)

        let writes = Array(terminal.written.dropFirst(before))
        #expect(state.panes.current.question == nil)
        #expect(writes.contains(Data(page.utf8)))
        #expect(state.shown == nil)

        try await flow.read(Data("\r".utf8), &state)

        let sent = await Launch.sent(fake, state)
        #expect(state.shown?.window == PaneRig.notes)
        #expect(sent.last == .show(Self.rightPane))
        #expect(!sent.contains(.resize(Self.rightPane)))
        PaneTicksTests.stopTicks(flow, &state)
    }

    // Panes 2 and 3 both ask about 7; y in pane 2 takes it from pane 1,
    // so pane 3's question names a pane that no longer has it.
    @Test("y drops another pane's question about the window it moves")
    func yesDropsOtherQuestion() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Self.askedTwice(flow, start)
        let canvas = try Self.canvas(of: Self.three, state)
        var third = try #require(state.panes.pane(Self.three)?.picker)
        let page = PaneTitle.pickerScreen(
            third.page(terminalRows: canvas.rows), on: canvas, mark: .unfocused)
        let before = terminal.written.count

        try await flow.read(Data("y".utf8), &state)
        await flow.output.idle()

        let writes = Array(terminal.written.dropFirst(before))
        #expect(state.shown?.window == PaneRig.notes)
        #expect(state.panes.pane(Self.three)?.question == nil)
        #expect(writes.contains(Data(page.utf8)))
        #expect(Split.agrees(state))
        PaneTicksTests.stopTicks(flow, &state)
    }
}

extension SameWindowTests {
    // `asking(flow, start)`, then a launch of Notes in pane 2 whose answer
    // comes once focus is on pane 1: pane 2, unfocused, asks about Notes'
    // first window, 7, which pane 1 shows. The flow acts on pane 1, as the
    // loop does after each event.
    static func askingUnfocused(_ flow: ShowFlow, _ start: ShowState) async throws -> ShowState {
        var state = try await asking(flow, start)
        var launcher = Launch.listed
        let outcome = launcher.handle(.choose, terminalRows: right.rows)
        state.launcher = launcher
        _ = try await flow.launchStep(outcome, &state)
        let focused = state.layout.focus(one)
        let acting = state.panes.act(on: one)
        try #require(focused && acting)

        try await flow.handleServerMessage(
            .launchReply(1, AppFixtures.notes(7, "Groceries")), &state)
        _ = state.panes.act(on: state.layout.focused)
        try #require(state.panes.pane(two)?.question != nil)
        return state
    }

    // `asking(flow, start)` with pane 2 split below: pane 3, under it,
    // lists 7 too. Pane 3 is focused and current.
    static func withThird(_ flow: ShowFlow, _ start: ShowState) async throws -> ShowState {
        var state = try await asking(flow, start)
        let split = state.layout.split(.below, newPane: three, in: PickerRig.fullTerminal)
        let added = state.panes.add(three)
        let acting = state.panes.act(on: three)
        try #require(split == .split && added && acting)
        state.picker.listed([PaneRig.notes.app])
        state.schedule.need(WindowPicker.refreshInterval, for: three)
        return state
    }

    // `withThird(flow, start)`, then Enter in pane 3, and in pane 2, each
    // focused in turn: both ask about 7. Pane 2 is focused and current.
    static func askedTwice(_ flow: ShowFlow, _ start: ShowState) async throws -> ShowState {
        var state = try await withThird(flow, start)
        try await flow.read(Data("\r".utf8), &state)
        try Split.focusTwo(&state)
        try await flow.read(Data("\r".utf8), &state)
        try #require(state.panes.pane(three)?.question != nil)
        try #require(state.panes.current.question != nil)
        return state
    }

    // Pane `id`'s canvas in `state.terminal`.
    static func canvas(of id: PaneID, _ state: ShowState) throws -> PaneCanvas {
        let frame = try #require(state.layout.frames(in: state.terminal).first { $0.id == id })
        return PaneCanvas(frame, in: state.terminal)
    }
}
