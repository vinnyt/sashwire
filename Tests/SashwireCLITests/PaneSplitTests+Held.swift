import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Launch = LaunchListFlowTests

// What a split lets go of, with splits on: one pane shows window 42 with
// frame 1 drawn whole (`oneWindow(_:_:in:)`).
extension PaneSplitTests {
    // Leaving a pane releases its held input: focus moves to the new
    // pane's picker, so 42 must not keep a key or button down.
    @Test("a split lets go of the key and button held in the pane's window, before its resize")
    func splitReleasesHeld() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Self.oneWindow(flow, start)
        let (column, row) = try Self.pointing(at: &state)
        // a going down, then the left button going down in 42's picture.
        let leftDown = "\u{1B}[<0;\(column);\(row)M"
        try await flow.read(Data((Self.aDown + leftDown).utf8), &state)
        let held = ShowRig.inputs(await Launch.sent(fake, state))

        try await flow.read(Data(Self.splitRight.utf8), &state)

        guard held.count == 2, case .mouse(let press) = held[1] else {
            Issue.record("held \(held)")
            return
        }
        let buttonUp = MouseEvent(
            windowID: 42, x: press.x, y: press.y, button: .left, action: .up, scrollX: 0,
            scrollY: 0, modifiers: [])
        let ups: [Message] = [.input(.mouse(buttonUp)), .input(.key(Self.key("")))]
        let sent = await Launch.sent(fake, state)
        #expect(Array(sent.dropFirst(2)) == ups + [.resize(Self.leftPane), .listRequest(1)])
        #expect(Self.agrees(state))
        PaneTicksTests.stopTicks(flow, &state)
    }
}
