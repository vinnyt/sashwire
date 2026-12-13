import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Launch = LaunchListFlowTests
private typealias Loop = ShowFlowLoopTests
private typealias Split = PaneSplitTests

// Esc and Ctrl-C where 1.1 ends the run, with splits on, in a Kitty
// terminal split right (`PaneRig`): pane 1 on the left shows window 42
// with frame 1 drawn whole, and pane 2 on the right, focused, shows what
// a test says (`PaneSplitTests.twoPanes`). There they close the focused
// pane, as prefix x does, and the run goes on in pane 1; in the last
// pane they quit, as in 1.1. Prefix q quits every pane. Driven a step at
// a time.
@Suite("Pane interrupts", .timeLimit(.minutes(1)))
struct PaneInterruptTests {
    // Where Esc or Ctrl-C ends a run of one pane in 1.1.
    enum LastPane: CaseIterable, Sendable {
        // Esc in the picker, with no window to go back to.
        case pickerEscape

        // Ctrl-C in the picker.
        case picker

        // Ctrl-C in the launch list.
        case launchList

        // Ctrl-C before the first frame of window 7, chosen in the picker.
        case beforeFirstFrame

        // Ctrl-C while 42, which closed, waits for the app's new window.
        case waiting

        // Ctrl-C with the help open over the picker.
        case help

        // The window the cleanup hides: the one the pane shows.
        var hides: [Message] {
            switch self {
            case .beforeFirstFrame:
                return [.hide(windowID: 7)]
            case .waiting:
                return [.hide(windowID: 42)]
            case .pickerEscape, .picker, .launchList, .help:
                return []
            }
        }
    }

    // Kitty keys: Esc and Ctrl-C going down; the prefix, then q, then w,
    // as ghostty-1.4.0-macos-kitty.tsv "a with its text" reports a.
    static let escape = PickerSwitchTests.kittyEscape
    static let interrupt = LaunchListFlowTests.Keys.interrupt
    static let prefixQ = Split.prefix + "\u{1B}[113;;113u"
    static let prefixW = Split.prefix + "\u{1B}[119;;119u"

    @Test("Esc in a picker with nothing to go back to closes the pane")
    func escapeClosesPicker() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Split.twoPanes(flow, start, .picker)
        let before = terminal.written.count

        try await flow.read(Data(Self.escape.utf8), &state)
        await flow.output.idle()

        #expect(await Launch.sent(fake, state) == Split.refit)
        #expect(state.layout.panes == [Split.one])
        #expect(Split.agrees(state))
        // As 1.1 draws its one pane again.
        let redrawn = try HelpTests.redrawn(Loop.frame(1))
        #expect(Array(terminal.written.dropFirst(before)) == redrawn)
        #expect(try Split.placedLive(state, terminal))
    }

    @Test(
        "Ctrl-C in a picker or a launch list closes the pane",
        arguments: [Split.Closing.picker, .launchStarting])
    func interruptClosesList(_ closing: PaneSplitTests.Closing) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Split.twoPanes(flow, start, closing)
        let before = await Launch.sent(fake, state)

        try await flow.read(Data(Self.interrupt.utf8), &state)

        let sent = Array(await Launch.sent(fake, state).dropFirst(before.count))
        #expect(sent == Split.refit)
        #expect(state.layout.panes == [Split.one])
        #expect(state.panes.pane(Split.two) == nil)
        #expect(Split.agrees(state))
        PaneTicksTests.stopTicks(flow, &state)
    }

    // a goes down first: before the first frame its down and its up, as
    // the pane lets go of it, are dropped.
    @Test("Ctrl-C before a picked window's first frame hides it and closes the pane")
    func interruptBeforeFirstFrame() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Split.twoPanes(flow, start, .beforeFirstFrame)

        try await flow.read(Data((Split.aDown + Self.interrupt).utf8), &state)

        #expect(await Launch.sent(fake, state) == [.hide(windowID: 7)] + Split.refit)
        #expect(state.layout.panes == [Split.one])
        #expect(state.panes.pane(Split.two) == nil)
        #expect(Split.agrees(state))
    }

    @Test("Ctrl-C while waiting for the app's new window closes the pane")
    func interruptWhileWaiting() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Split.twoPanes(flow, start, .waiting)
        let before = await Launch.sent(fake, state)

        try await flow.read(Data(Self.interrupt.utf8), &state)

        let sent = Array(await Launch.sent(fake, state).dropFirst(before.count))
        #expect(sent == [.hide(windowID: 7)] + Split.refit)
        #expect(state.layout.panes == [Split.one])
        #expect(state.panes.pane(Split.two) == nil)
        #expect(Split.agrees(state))
        PaneTicksTests.stopTicks(flow, &state)
    }

    // The help is opened directly: while a pane waits, its keys can't.
    @Test(
        "Ctrl-C with the help open where it would quit closes the help and the pane",
        arguments: Split.Closing.allCases)
    func interruptUnderHelp(_ closing: PaneSplitTests.Closing) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Split.twoPanes(flow, start, closing)
        try await flow.openHelp(&state)
        let before = await Launch.sent(fake, state)
        let written = terminal.written.count

        try await flow.read(Data(Self.interrupt.utf8), &state)
        await flow.output.idle()

        let sent = Array(await Launch.sent(fake, state).dropFirst(before.count))
        let hide: [Message] = closing.showsWindow ? [.hide(windowID: 7)] : []
        #expect(!state.helpOpen)
        #expect(sent == hide + Split.refit)
        #expect(state.layout.panes == [Split.one])
        #expect(Split.agrees(state))
        // The help went first: pane 1 is drawn once, as 1.1 draws its one
        // pane again.
        let redrawn = try HelpTests.redrawn(Loop.frame(1))
        #expect(Array(terminal.written.dropFirst(written)) == redrawn)
        #expect(try Split.placedLive(state, terminal))
        PaneTicksTests.stopTicks(flow, &state)
    }

    // Review Focus 1: as after prefix x, so a read split in two does the
    // same as one read.
    @Test(
        "keys after the Ctrl-C that closed a pane, in the same read, reach the heir's window",
        arguments: Split.Closing.allCases, [false, true])
    func keysAfterInterrupt(_ closing: PaneSplitTests.Closing, underHelp: Bool) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Split.twoPanes(flow, start, closing)
        if underHelp {
            try await flow.openHelp(&state)
        }
        let before = await Launch.sent(fake, state)

        try await flow.read(Data((Self.interrupt + Split.abc).utf8), &state)

        let sent = Array(await Launch.sent(fake, state).dropFirst(before.count))
        let hide: [Message] = closing.showsWindow ? [.hide(windowID: 7)] : []
        let typed = Split.stroke(0x00, "a") + Split.stroke(0x0B, "b") + Split.stroke(0x08, "c")
        #expect(sent == hide + Split.refit + typed)
        #expect(state.layout.panes == [Split.one])
        #expect(Split.agrees(state))
        PaneTicksTests.stopTicks(flow, &state)
    }

    // Pin: 1.1 sends them to the window.
    @Test("in a shown window Esc and Ctrl-C go to the window")
    func keysReachShownWindow() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Split.twoWindows(flow, start)

        try await flow.read(Data((Self.escape + Self.interrupt).utf8), &state)

        let downs = [Self.down(0x35, []), Self.down(0x08, .control)]
        #expect(await Launch.sent(fake, state) == downs.map { .input(.key($0)) })
        #expect(state.layout.panes == [Split.one, Split.two])
        #expect(state.layout.focused == Split.two)
        #expect(Split.agrees(state))
    }

    // Pin: Task 8 made this pass.
    @Test("prefix q quits every pane")
    func prefixQuitsEvery() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Split.twoWindows(flow, start)
        state.stage = .session
        // Nothing reads the terminal here, so nothing could be drained.
        state.inputEnded = true

        let end = await Split.ending(Self.prefixQ, flow, &state)
        await flow.cleanUp(state)

        #expect(end == .quit)
        #expect(fake.sent == [.hide(windowID: 42), .hide(windowID: 7)])
        #expect(terminal.restoreCount == 1)
    }

    @Test("prefix w in one pane takes only its window to its picker")
    func prefixWindowsInOne() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Split.twoWindows(flow, start)

        try await flow.read(Data(Self.prefixW.utf8), &state)

        let left = try #require(state.panes.pane(Split.one))
        #expect(await Launch.sent(fake, state) == [.hide(windowID: 7), .listRequest(1)])
        #expect(state.shown == nil)
        #expect(state.picker.returnWindow == PaneRig.notes)
        #expect(left.shown?.window == ShowRig.window)
        #expect(left.shown?.lastFrame == Loop.frame(1))
        #expect(state.layout.panes == [Split.one, Split.two])
        #expect(Split.agrees(state))
        PaneTicksTests.stopTicks(flow, &state)
    }

    // Pin: 1.1 quits here. Nothing is drawn or sent before the cleanup,
    // which hides the window the pane shows and restores the terminal.
    @Test("in the last pane Esc and Ctrl-C quit, as in 1.1", arguments: LastPane.allCases)
    func lastPaneQuits(_ site: LastPane) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Self.onePane(site, flow, start)
        state.stage = .session
        state.inputEnded = true
        let sent = await Launch.sent(fake, state)
        let written = terminal.written.count

        let keys = site == .pickerEscape ? Self.escape : Self.interrupt
        let end = await Split.ending(keys, flow, &state)
        let drawn = terminal.written.count
        let afterRead = await Launch.sent(fake, state)
        let attempts = fake.sent.count
        await flow.cleanUp(state)

        #expect(end == .quit)
        #expect(drawn == written)
        #expect(afterRead == sent)
        #expect(state.layout.panes == [Split.one])
        #expect(Array(fake.sent.dropFirst(attempts)) == site.hides)
        #expect(terminal.restoreCount == 1)
    }
}

extension PaneInterruptTests {
    // `start` in Kitty modes with splits on, its one pane where `site`
    // says.
    static func onePane(_ site: LastPane, _ flow: ShowFlow, _ start: ShowState) async throws
        -> ShowState
    {
        var state = Split.kitty(start)
        switch site {
        case .pickerEscape, .picker:
            break
        case .launchList:
            try await flow.openLaunchList(&state)
        case .beforeFirstFrame:
            state = await PaneRig.showing(PaneRig.notes, in: Split.one, state, frame: nil)
        case .waiting:
            state = try await Split.oneWindow(flow, start)
            try await flow.waitForNewWindow(after: try #require(state.shown), &state)
        case .help:
            try await flow.openHelp(&state)
        }
        return state
    }

    // Key `keyCode` of window 7 going down with `modifiers`, as the
    // forwarder sends Esc and Ctrl-C.
    static func down(_ keyCode: UInt16, _ modifiers: Modifiers) -> KeyEvent {
        KeyEvent(windowID: 7, keyCode: keyCode, text: "", modifiers: modifiers, phase: .down)
    }
}
