import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Rig = PaneMouseRig
private typealias Sent = PaneMouseRig.Sent

// A click on a pane that doesn't have focus (ShowFlow+InputReads), in the
// panes `PaneMouseRig` makes. Every test runs with cell reports and with
// pixel reports.
@Suite("Pane click", .timeLimit(.minutes(1)))
struct PaneClickTests {
    // Row 3 of pane 1's page is a window's: a click passed on would show it.
    @Test("a click on another picker pane only focuses it", arguments: Rig.encodings)
    func clickFocusesPicker(_ encoding: MouseEncoding) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = Rig.lowerPicker(start, encoding)

        try await flow.read(Data(Rig.click(column: 12, row: 3, encoding).utf8), &state)

        #expect(state.layout.focused == Rig.one)
        #expect(state.panes.current.id == Rig.one)
        #expect(state.shown == nil)
        #expect(state.picker.list.selectedIndex == 0)
        #expect(await LaunchListFlowTests.sent(fake, state).isEmpty)
    }

    // On 7's title row, then on its picture. The second click is 7's own.
    @Test(
        "a click on another pane raises its window, and only the next reaches it",
        arguments: Rig.encodings)
    func clickFocusesWindow(_ encoding: MouseEncoding) async throws {
        for onTitle in [true, false] {
            let fake = FakeLink([], then: .staysOpen)
            let (flow, start) = PickerRig.steps(over: fake)
            var state = await Rig.twoWindows(start, encoding)
            let spot = try Rig.pointing(in: Rig.two, encoding, &state)
            let title = Rig.click(column: 12, row: 12, encoding)
            let picture = Rig.buttons("M", "m", at: spot)

            try await flow.read(Data((onTitle ? title : picture).utf8), &state)
            let first = await LaunchListFlowTests.sent(fake, state)
            try await flow.read(Data(picture.utf8), &state)

            let sent = await LaunchListFlowTests.sent(fake, state)
            #expect(first == [.raise(windowID: 7)])
            #expect(state.layout.focused == Rig.two)
            #expect(Rig.mouse(sent) == [Sent(7, .down), Sent(7, .up)])
        }
    }

    @Test(
        "keys before a click reach the pane left, keys after it the pane clicked",
        arguments: Rig.encodings)
    func keysAroundClick(_ encoding: MouseEncoding) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = await Rig.twoWindows(start, encoding)
        let spot = try Rig.pointing(in: Rig.two, encoding, &state)

        try await flow.read(Data(("a" + Rig.buttons("M", "m", at: spot) + "b").utf8), &state)

        let keys = await LaunchListFlowTests.sent(fake, state).map { message -> String in
            switch message {
            case .input(.key(let key)):
                "\(key.windowID) \(key.phase)"
            case .raise(let windowID):
                "raise \(windowID)"
            default:
                "\(message)"
            }
        }
        #expect(keys == ["42 down", "42 up", "raise 7", "7 down", "7 up"])
    }

    // The left button goes down over 42's picture, the right one is clicked
    // over 7's, and the left goes up there: 42 gets both ends of its drag.
    @Test(
        "a button held in the focused pane keeps focus there until it is up",
        arguments: Rig.encodings)
    func heldButtonKeepsFocus(_ encoding: MouseEncoding) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = await Rig.twoWindows(start, encoding)
        let mine = try Rig.pointing(in: Rig.one, encoding, &state)
        let other = try Rig.pointing(in: Rig.two, encoding, &state)
        let read =
            Rig.buttons("M", at: mine) + Rig.buttons("M", "m", at: other, button: 2)
            + Rig.buttons("m", at: other)

        try await flow.read(Data(read.utf8), &state)

        let sent = await LaunchListFlowTests.sent(fake, state)
        #expect(Rig.mouse(sent) == [Sent(42, .down), Sent(42, .up)])
        #expect(sent.count == 2)
        #expect(state.layout.focused == Rig.one)
    }

    // Another press of the button held means its release was lost: without
    // this, no click would move focus again.
    @Test(
        "a button whose release never came doesn't hold focus", arguments: Rig.encodings)
    func lostReleaseFreesFocus(_ encoding: MouseEncoding) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = await Rig.twoWindows(start, encoding)
        let mine = try Rig.pointing(in: Rig.one, encoding, &state)
        let other = try Rig.pointing(in: Rig.two, encoding, &state)

        try await flow.read(
            Data((Rig.buttons("M", at: mine) + Rig.buttons("M", at: other)).utf8), &state)

        let sent = await LaunchListFlowTests.sent(fake, state)
        #expect(Rig.mouse(sent) == [Sent(42, .down), Sent(42, .up)])
        #expect(sent.last == .raise(windowID: 7))
        #expect(state.layout.focused == Rig.two)
    }

    @Test(
        "a wheel step or a move over another pane's picture reaches no window",
        arguments: Rig.encodings
    )
    func wheelOverOtherPicture(_ encoding: MouseEncoding) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = await Rig.twoWindows(start, encoding)
        let other = try Rig.pointing(in: Rig.two, encoding, &state)

        try await flow.read(
            Data("\u{1B}[<65;\(other.x);\(other.y)M\u{1B}[<35;\(other.x);\(other.y)M".utf8), &state)

        #expect(await LaunchListFlowTests.sent(fake, state).isEmpty)
        #expect(state.layout.focused == Rig.one)
    }

    @Test("a click on a divider does nothing", arguments: Rig.encodings)
    func dividerDoesNothing(_ encoding: MouseEncoding) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = PaneRig.split(Rig.reading(start, encoding))
        let divider = try #require(state.layout.dividers(in: state.terminal).first)

        try await flow.read(
            Data(Rig.click(column: divider.column, row: 5, encoding).utf8), &state)

        #expect(state.layout.focused == Rig.one)
        #expect(terminal.written.isEmpty)
        #expect(await LaunchListFlowTests.sent(fake, state).isEmpty)
    }

    // The question reads only its answer (ShowFlow+SameWindow), the help
    // only a key.
    @Test(
        "a click on another pane does nothing under a question or the help",
        arguments: Rig.encodings)
    func blockedClick(_ encoding: MouseEncoding) async throws {
        for helpOpen in [true, false] {
            let fake = FakeLink([], then: .staysOpen)
            let (flow, start) = PickerRig.steps(over: fake)
            var state = Rig.lowerPicker(start, encoding)
            let question = SameWindowQuestion(window: PaneRig.notes, other: Rig.one)
            state.helpOpen = helpOpen
            state.panes.current.question = helpOpen ? nil : question

            try await flow.read(Data(Rig.click(column: 12, row: 3, encoding).utf8), &state)

            #expect(state.layout.focused == Rig.two)
            #expect(state.helpOpen == helpOpen)
            #expect(state.panes.current.question == (helpOpen ? nil : question))
        }
    }
}
