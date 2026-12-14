import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Launch = LaunchListFlowTests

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
