import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Launch = LaunchListFlowTests
private typealias Loop = ShowFlowLoopTests

// Prefix x, with splits on: the terminal split right (`PaneRig`), pane 1
// on the left showing window 42 and pane 2 on the right, focused, showing
// window 7, each with frame 1 drawn whole, unless a test says otherwise.
extension PaneSplitTests {
    // What pane 2 shows as prefix x closes it.
    enum Closing: CaseIterable, Sendable {
        // Its picker.
        case picker

        // Its launch list, starting Safari.
        case launchStarting

        // Window 7, chosen in its picker, before its first frame.
        case beforeFirstFrame

        // Window 7, which closed: it waits for the app's new window.
        case waiting

        // Whether the pane shows a window, waiting for its follow or not.
        var showsWindow: Bool {
            self == .beforeFirstFrame || self == .waiting
        }
    }

    // Pane 1's window refitted to the whole terminal, and raised.
    static let refit: [Message] = [.resize(ShowRig.pane), .raise(windowID: 42)]

    @Test("prefix x closes the focused pane: its window is hidden and put back, the sibling refits")
    func closesFocused() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Self.twoWindows(flow, start)
        let before = terminal.written.count

        try await flow.read(Data(Self.close.utf8), &state)
        await flow.output.idle()

        #expect(await Launch.sent(fake, state) == [.hide(windowID: 7)] + Self.refit)
        #expect(state.layout.panes == [Self.one])
        #expect(Self.agrees(state))
        // As 1.1 draws its one pane again.
        #expect(Array(terminal.written.dropFirst(before)) == (try HelpTests.redrawn(Loop.frame(1))))
        #expect(try Self.placedLive(state, terminal))
    }

    @Test("prefix x closes a pane whatever it shows", arguments: Closing.allCases)
    func closesWhatever(_ closing: Closing) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Self.twoPanes(flow, start, closing)
        let before = await Launch.sent(fake, state)

        try await flow.read(Data(Self.close.utf8), &state)

        let sent = Array(await Launch.sent(fake, state).dropFirst(before.count))
        let hide: [Message] = closing.showsWindow ? [.hide(windowID: 7)] : []
        #expect(sent == hide + Self.refit)
        #expect(state.layout.panes == [Self.one])
        #expect(state.panes.pane(Self.two) == nil)
        #expect(Self.agrees(state))
        PaneTicksTests.stopTicks(flow, &state)
    }

    @Test("prefix x in the last pane quits and puts the window back")
    func lastPaneQuits() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Self.oneWindow(flow, start)
        state.stage = .session
        // Nothing reads the terminal here, so nothing could be drained.
        state.inputEnded = true

        let end = await Self.ending(Self.close, flow, &state)
        await flow.cleanUp(state)

        #expect(end == .quit)
        #expect(fake.sent == [.hide(windowID: 42)])
    }

    // Review Focus 3.
    @Test("a button held over the closing pane's picture is released before its hide")
    func heldButtonReleasedFirst() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Self.twoWindows(flow, start)
        let (column, row) = try Self.pointing(at: &state)
        // a going down, then the left button going down in 7's picture.
        let leftDown = "\u{1B}[<0;\(column);\(row)M"
        try await flow.read(Data((Self.aDown + leftDown).utf8), &state)
        let held = ShowRig.inputs(await Launch.sent(fake, state))

        try await flow.read(Data(Self.close.utf8), &state)

        guard held.count == 2, case .mouse(let press) = held[1] else {
            Issue.record("held \(held)")
            return
        }
        let buttonUp = MouseEvent(
            windowID: 7, x: press.x, y: press.y, button: .left, action: .up, scrollX: 0,
            scrollY: 0, modifiers: [])
        let ups: [Message] = [.input(.mouse(buttonUp)), .input(.key(Self.key("", for: 7)))]
        let sent = await Launch.sent(fake, state)
        #expect(Array(sent.dropFirst(2)) == ups + [.hide(windowID: 7)] + Self.refit)
    }

    // Review Focus 1.
    @Test("keys after prefix x in the same read reach the heir's window")
    func keysAfterClose() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Self.twoWindows(flow, start)

        try await flow.read(Data((Self.close + Self.abc).utf8), &state)

        let typed = Self.stroke(0x00, "a") + Self.stroke(0x0B, "b") + Self.stroke(0x08, "c")
        #expect(await Launch.sent(fake, state) == [.hide(windowID: 7)] + Self.refit + typed)
        #expect(state.layout.focused == Self.one)
    }

    // Review Focus 2.
    @Test("a launch answered after its pane closed shows nothing")
    func launchAfterClose() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Self.twoPanes(flow, start, .launchStarting)
        guard case .launch(let id, _)? = await Launch.sent(fake, state).last else {
            Issue.record("no launch sent")
            return
        }
        try await flow.read(Data(Self.close.utf8), &state)
        await flow.output.idle()
        let written = terminal.written.count
        let sent = await Launch.sent(fake, state)

        try await flow.handleServerMessage(.launchReply(id, Launch.started), &state)

        #expect(terminal.written.count == written)
        #expect(await Launch.sent(fake, state) == sent)
        #expect(state.panes.pane(Self.one)?.shown?.window == ShowRig.window)
    }

    @Test("closing a pane drops its ticks, and the ticker runs at the heir's pace")
    func closeDropsTicks() async throws {
        let (flow, start) = PickerRig.steps()
        var state = try await Self.oneWindow(flow, start)
        flow.startTicker(every: ShownWindow.hintInterval, &state)
        try await flow.read(Data(Self.splitRight.utf8), &state)
        let splitInterval = state.schedule.interval
        let splitToken = state.tickToken

        try await flow.read(Data(Self.close.utf8), &state)

        #expect(splitInterval == WindowPicker.refreshInterval)
        #expect(state.schedule.need(of: Self.two) == nil)
        #expect(state.schedule.interval == ShownWindow.hintInterval)
        // The ticker started again, at that interval (`stopTicker(_:)`).
        #expect(state.tickToken != splitToken)
        #expect(state.ticker != nil)
        PaneTicksTests.stopTicks(flow, &state)
    }

    // With one pane left, its picker's page deletes no image as it draws.
    @Test("closing a pane takes its pictures off when the pane left shows its picker")
    func closeTakesPicturesOff() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = await PaneRig.showing(
            PaneRig.notes, in: Self.two, PaneRig.split(Self.kitty(start)),
            frame: Loop.frame(1, windowID: 7))
        try await Self.drawFrames(flow, state)
        try Self.focusTwo(&state)
        let closed = try #require(state.panes.pane(Self.two))
        let closedIDs = closed.images.ids(tiles: closed.placedTiles)
        let before = terminal.written.count

        try await flow.read(Data(Self.close.utf8), &state)

        let live = Self.live(terminal, in: PickerRig.fullTerminal)
        let page = PickerRig.screen(try #require(state.panes.pane(Self.one)).picker)
        #expect(!closedIDs.isEmpty)
        #expect(live.isDisjoint(with: closedIDs))
        #expect(live.isEmpty)
        let writes = [FrameDrawing.deleteImages, page].map { Data($0.utf8) }
        #expect(Array(terminal.written.dropFirst(before)) == writes)
        #expect(Self.agrees(state))
    }

    // Under `.wholeTerminal` a pane leaving its window beside another
    // deletes every image and draws the others again (`clearAllImages(_:)`):
    // a close doesn't, as it draws every pane again anyway.
    @Test("where delete by id fails, a close beside other panes deletes every image once")
    func wholeTerminalClose() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = try await Self.threeWindows(flow, start)
        state.deletes = .wholeTerminal
        let before = terminal.written.count

        try await flow.read(Data(Self.close.utf8), &state)
        await flow.output.idle()

        let writes = Array(terminal.written.dropFirst(before))
        #expect(state.layout.panes == [Self.one, Self.two])
        #expect(Self.agrees(state))
        #expect(Self.deletesAll(writes) == 1)
        #expect(writes == (try Self.redrawn(state, in: PickerRig.fullTerminal)))
        #expect(try Self.placedLive(state, terminal))
    }

    // A pane filling the terminal deletes every image as it draws its
    // frame whole, as in 1.1: the one delete-all of the close is in the
    // title row's write before it.
    @Test("where delete by id fails, a close leaving one pane draws it once, as 1.1 does")
    func wholeTerminalCloseToOne() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = try await Self.twoWindows(flow, start)
        state.deletes = .wholeTerminal
        let before = terminal.written.count

        try await flow.read(Data(Self.close.utf8), &state)
        await flow.output.idle()

        let writes = Array(terminal.written.dropFirst(before))
        #expect(writes == (try HelpTests.redrawn(Loop.frame(1))))
        #expect(try Self.placedLive(state, terminal))
    }
}

extension PaneSplitTests {
    // `start` split right, in Kitty modes with splits on: pane 1 shows 42
    // with frame 1 drawn whole, and pane 2, focused, shows what `closing`
    // says, its frame, if any, drawn whole too.
    static func twoPanes(_ flow: ShowFlow, _ start: ShowState, _ closing: Closing) async throws
        -> ShowState
    {
        var state = await PaneRig.showing(
            ShowRig.window, in: one, PaneRig.split(kitty(start)), frame: Loop.frame(1))
        switch closing {
        case .picker:
            break
        case .launchStarting:
            _ = state.panes.act(on: two)
            var launcher = LaunchPicker()
            launcher.listed([PaneRepliesTests.safari])
            let outcome = launcher.handle(.choose, terminalRows: PickerRig.fullTerminal.rows)
            state.launcher = launcher
            _ = try await flow.launchStep(outcome, &state)
        case .beforeFirstFrame:
            state = await PaneRig.showing(PaneRig.notes, in: two, state, frame: nil)
        case .waiting:
            state = await PaneRig.showing(
                PaneRig.notes, in: two, state, frame: Loop.frame(1, windowID: 7))
            _ = state.panes.act(on: two)
            try await flow.waitForNewWindow(after: try #require(state.shown), &state)
        }
        try await drawFrames(flow, state)
        try focusTwo(&state)
        return state
    }

    // `twoPanes(flow, start, _)` with pane 2 showing 7 with frame 1 drawn.
    static func twoWindows(_ flow: ShowFlow, _ start: ShowState) async throws -> ShowState {
        var state = await PaneRig.showing(
            ShowRig.window, in: one, PaneRig.split(kitty(start)), frame: Loop.frame(1))
        state = await PaneRig.showing(
            PaneRig.notes, in: two, state, frame: Loop.frame(1, windowID: 7))
        try await drawFrames(flow, state)
        try focusTwo(&state)
        return state
    }

    // `twoWindows(flow, start)` with pane 2 split below: pane 3, under it
    // and focused, shows window 8 with frame 1 drawn whole too.
    static func threeWindows(_ flow: ShowFlow, _ start: ShowState) async throws -> ShowState {
        var state = await PaneRig.showing(
            ShowRig.window, in: one, PaneRig.split(kitty(start)), frame: Loop.frame(1))
        state = await PaneRig.showing(
            PaneRig.notes, in: two, state, frame: Loop.frame(1, windowID: 7))
        try focusTwo(&state)
        let three = PaneID(3)
        let split = state.layout.split(.below, newPane: three, in: PickerRig.fullTerminal)
        let added = state.panes.add(three)
        try #require(split == .split && added)
        let workLog = ResolvedWindow(
            app: PaneRig.notes.app, window: AppFixtures.window(8, "Work log"))
        state = await PaneRig.showing(
            workLog, in: three, state, frame: Loop.frame(1, windowID: 8))
        try await drawFrames(flow, state)
        return state
    }

    // Moves focus to pane 2, which the flow then acts on.
    static func focusTwo(_ state: inout ShowState) throws {
        let focused = state.layout.focus(two)
        try #require(focused)
        _ = state.panes.act(on: two)
    }

    // Maps the mouse over the current pane's frame, as drawing it does,
    // and gives the terminal pixel at the middle of its picture.
    static func pointing(at state: inout ShowState) throws -> (column: Int, row: Int) {
        let placement = try #require(state.shown?.sent?.placement)
        let pointer = try #require(
            PointerGeometry(
                placement: placement, cell: state.cell, frameWidth: 16, frameHeight: 10,
                encoding: .pixels))
        state.shown?.pointer = pointer
        let column = (placement.column * 2 + placement.columns) * state.cell.width / 2
        let row = (placement.row * 2 + placement.rows) * state.cell.height / 2
        return (column, row)
    }

    // Key `keyCode` of window 42 going down with `text`, then up.
    static func stroke(_ keyCode: UInt16, _ text: String) -> [Message] {
        [.down, .up].map { (phase: KeyPhase) in
            let typed = phase == .down ? text : ""
            let event = KeyEvent(
                windowID: 42, keyCode: keyCode, text: typed, modifiers: [], phase: phase)
            return .input(.key(event))
        }
    }

    // Reads `keys`, as the loop does: what it ends the session with.
    static func ending(_ keys: String, _ flow: ShowFlow, _ state: inout ShowState) async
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
