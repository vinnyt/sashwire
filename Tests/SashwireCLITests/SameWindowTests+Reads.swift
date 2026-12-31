import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Launch = LaunchListFlowTests
private typealias Loop = ShowFlowLoopTests
private typealias Split = PaneSplitTests

// What answers the question: the rest of the read that opens it, and
// keys, never a paste (Task 15's review).
extension SameWindowTests {
    // Pane 2's list holds Safari's window 42 as well, which `a` finds.
    // Ctrl-C and `a`, Enter do nothing; Esc answers no, as in a read of
    // its own (owner question 6): the question goes, nothing else.
    @Test(
        "keys after Enter in the read that asks answer it or do nothing, never act in the list",
        arguments: [("\r\u{03}", true), ("\r\u{1B}[27u", false), ("\ra\r", true)])
    func restOfAskingRead(_ keys: String, stillAsks: Bool) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Self.asking(flow, start)
        state.picker.listed([PaneRig.notes.app, AppFixtures.safari])

        try await Self.type(keys, flow, &state)

        let sent = await Launch.sent(fake, state)
        let question = SameWindowQuestion(window: PaneRig.notes, other: Self.one)
        #expect(state.panes.current.question == (stillAsks ? question : nil))
        #expect(state.shown == nil)
        #expect(state.layout.panes.count == 2)
        #expect(sent.isEmpty)
        PaneTicksTests.stopTicks(flow, &state)
    }

    @Test("y after Enter in the read that asks moves the window")
    func yesInAskingRead() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Self.asking(flow, start)

        try await Self.type("\ry", flow, &state)

        let sent = await Launch.sent(fake, state)
        #expect(state.panes.current.question == nil)
        #expect(state.shown?.window == PaneRig.notes)
        #expect(state.panes.pane(Self.one)?.shown == nil)
        #expect(sent == [.listRequest(1), .resize(Self.rightPane)])
        PaneTicksTests.stopTicks(flow, &state)
    }

    @Test("a pasted y doesn't answer; a typed one does")
    func pasteNeverAnswers() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Self.asked(flow, start)

        try await Self.type("\u{1B}[200~y\u{1B}[201~", flow, &state)

        let pasted = await Launch.sent(fake, state)
        #expect(state.panes.current.question != nil)
        #expect(state.shown == nil)
        #expect(pasted.isEmpty)

        try await Self.type("y", flow, &state)

        let typed = await Launch.sent(fake, state)
        #expect(state.panes.current.question == nil)
        #expect(state.shown?.window == PaneRig.notes)
        #expect(typed == [.listRequest(1), .resize(Self.rightPane)])
        PaneTicksTests.stopTicks(flow, &state)
    }
}

// y under the delete policy every session uses (`ImageDeletes.chosen`,
// `.wholeTerminal` until delete by id is checked); the other suites
// delete by id (`PaneRig.split`).
extension SameWindowTests {
    // Pin: the move already deletes so; the whole-branch review of
    // increment 3b asked for it under the shipping policy. Pane 2 is split
    // below: pane 3, under it, shows window 8 with frame 1 drawn whole.
    @Test("whole terminal: y deletes every image once, draws the other panes again, places 7")
    func yesWholeTerminal() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Self.askedBesideThird(flow, start)
        state.deletes = .wholeTerminal
        let third = try #require(state.panes.pane(Self.three))
        let sent = try #require(third.shown?.sent)
        let redrawn = try #require(
            FrameDrawing.whole(
                sent.frame, at: sent.placement, band: third.images,
                clearing: .ids(third.images.ids(tiles: 0))))
        let before = terminal.written.count

        try await flow.read(Data("y".utf8), &state)
        await flow.output.idle()

        let writes = Array(terminal.written.dropFirst(before))
        let first = try #require(state.panes.pane(Self.one))
        let moved = try #require(state.panes.pane(Self.two))
        let cells = try [Self.three, Self.one, Self.two, Self.two].map {
            try Self.canvas(of: $0, state).cells
        }
        let refit = try #require(moved.shown?.pane)
        #expect(await Launch.sent(fake, state) == [.listRequest(1), .resize(refit)])
        #expect(moved.shown?.window == PaneRig.notes && first.shown == nil)
        // Every image deleted once, pane 3's frame drawn again; then pane
        // 1's picker, and pane 2's title row and frame, each in its cells.
        #expect(writes.count == 5 && Split.deletesAll(writes) == 1)
        #expect(Array(writes.prefix(2)) == [Self.deleted, redrawn])
        #expect(Split.each(writes[1...], in: cells, state.terminal))
        let placed = try [Self.one, Self.two, Self.three].map {
            try #require(state.panes.pane($0)).placedTiles
        }
        #expect(placed[0] == 0 && placed[1] > 0 && placed[2] > 0)
        #expect(try Split.placedLive(state, terminal))
        PaneTicksTests.stopTicks(flow, &state)
    }

    // `asking(flow, start)` with pane 2 split below: pane 3, under it,
    // shows window 8, Notes' "Work log", with frame 1 drawn whole. Then
    // Enter in pane 2, focused and current: it asks about 7.
    static func askedBesideThird(_ flow: ShowFlow, _ start: ShowState) async throws
        -> ShowState
    {
        var state = try await asking(flow, start)
        let split = state.layout.split(.below, newPane: three, in: PickerRig.fullTerminal)
        let added = state.panes.add(three)
        try #require(split == .split && added)
        let workLog = ResolvedWindow(
            app: PaneRig.notes.app, window: AppFixtures.window(8, "Work log"))
        state = await PaneRig.showing(
            workLog, in: three, state, frame: Loop.frame(1, windowID: 8))
        try await Split.drawFrames(flow, state)
        try Split.focusTwo(&state)
        try await flow.read(Data("\r".utf8), &state)
        try #require(state.panes.current.question != nil)
        return state
    }
}
