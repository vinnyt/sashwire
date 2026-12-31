import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Follow = WindowFollowTests
private typealias Launch = LaunchListFlowTests
private typealias Loop = ShowFlowLoopTests

// The new-window hint and the follow pass over the windows other panes
// show: neither counts nor follows to one. The terminal is split right
// (`PaneRig`): pane 1 on the left shows Safari's 42, "GitHub"; pane 2 on
// the right shows another of Safari's windows, or nothing. Driven a step
// at a time.
@Suite("Panes skip each other's windows", .timeLimit(.minutes(1)))
struct PaneSkipTests {
    static let one = ShowPane.firstID
    static let two = PaneID(2)

    // Window 51 in the left pane, 39 columns by 23 rows.
    static let leftPane = PaneSize(windowID: 51, pixelWidth: 390, pixelHeight: 460)

    @Test("the follow skips a new window another pane shows")
    func followSkips() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        // Pane 1 shows 42, frame 1 drawn; pane 2 shows 50, Safari's new
        // window.
        var state = await PaneRig.showing(
            ShowRig.window, in: Self.one, PaneRig.split(start), frame: Loop.frame(1))
        state = await PaneRig.showing(
            Self.window(50, among: [42, 50]), in: Self.two, state, frame: nil)
        try await Follow.close(flow, &state)

        // 42 is gone; Safari has 50 and 51.
        try await flow.handleServerMessage(.listReply(1, [Self.safari([50, 51])]), &state)

        let first = try #require(state.panes.pane(Self.one))
        #expect(first.shown?.window == Self.window(51, among: [50, 51]))
        #expect(first.question == nil)
        #expect(state.panes.pane(Self.two)?.shown?.window == Self.window(50, among: [42, 50]))
        #expect(
            await Launch.sent(fake, state) == [
                .listRequest(1), .hide(windowID: 42), .show(Self.leftPane),
            ])
        PaneTicksTests.stopTicks(flow, &state)
    }

    @Test(
        "the hint doesn't count a new window another pane shows",
        arguments: [
            HintCase([42, 43], [42, 43, 50], [], 1), HintCase([42, 43], [42, 43, 50], [50], 0),
            HintCase([42, 43], [42, 43, 50], [43], 1), HintCase([42, 43], [42, 50], [], 0),
        ])
    func hintSkips(_ hint: HintCase) async throws {
        let (flow, start) = PickerRig.steps()
        var state = await PaneRig.showing(
            Self.window(42, among: hint.started), in: Self.one, PaneRig.split(start), frame: nil)
        if let other = hint.elsewhere.first {
            state = await PaneRig.showing(
                Self.window(other, among: hint.listed), in: Self.two, state, frame: nil)
        }
        await flow.ask(.list, &state)

        try await flow.handleServerMessage(.listReply(1, [Self.safari(hint.listed)]), &state)

        #expect(state.panes.pane(Self.one)?.shown?.extraWindows == hint.expected)
    }

    // Pin: 1.1's counts; this fails only to compile until the skipping parameters exist.
    // Safari's 42 was shown among 42 and 43. The hint counts windows
    // beyond the start's 2, never below 0; the follow takes the first
    // window not among them. With none listed, Safari isn't.
    @Test(
        "with nothing shown elsewhere, the hint and the follow are 1.1's",
        arguments: [
            OneOneCase([], 0, nil), OneOneCase([42], 0, nil), OneOneCase([42, 43, 44], 1, 44),
            OneOneCase([44, 45], 0, 44), OneOneCase([43, 44, 45, 46], 2, 44),
        ])
    func nothingElsewhere(_ counts: OneOneCase) {
        let window = Self.window(42, among: [42, 43])
        let forwarder = InputForwarder(windowID: 42, keyboard: ShowRig.legacy.keyboard)
        let shown = ShownWindow(window: window, origin: .picker, forwarder: forwarder, pane: nil)
        let apps = Follow.apps(counts.listed.map(Self.entry))

        let followed = WindowFollow.newWindow(after: window, in: apps, skipping: [])

        #expect(shown.newWindows(in: apps, skipping: []) == counts.hint)
        #expect(followed?.window.id == counts.follow)
    }

    // Safari's window `id`: 42 is GitHub, as `ShowRig.window`; any other
    // is "Window <id>".
    static func entry(_ id: UInt32) -> WindowEntry {
        id == Follow.github.id ? Follow.github : AppFixtures.window(id, "Window \(id)")
    }

    // Safari listing the windows `ids`.
    static func safari(_ ids: [UInt32]) -> AppEntry {
        Follow.safari(ids.map(entry))
    }

    // Window `id` of `safari(ids)`.
    static func window(_ id: UInt32, among ids: [UInt32]) -> ResolvedWindow {
        ResolvedWindow(app: safari(ids), window: entry(id))
    }
}

extension PaneSkipTests {
    // A case of the hint: Safari's windows when pane 1's show started, in
    // the list now, and shown by pane 2 (one at most); then pane 1's
    // count.
    struct HintCase: Sendable {
        let started: [UInt32]
        let listed: [UInt32]
        let elsewhere: [UInt32]
        let expected: Int

        init(_ started: [UInt32], _ listed: [UInt32], _ elsewhere: [UInt32], _ expected: Int) {
            self.started = started
            self.listed = listed
            self.elsewhere = elsewhere
            self.expected = expected
        }
    }

    // A case of 1.1's counts: Safari's windows in the list, then the
    // hint's count and the window followed to, if any.
    struct OneOneCase: Sendable {
        let listed: [UInt32]
        let hint: Int
        let follow: UInt32?

        init(_ listed: [UInt32], _ hint: Int, _ follow: UInt32?) {
            self.listed = listed
            self.hint = hint
            self.follow = follow
        }
    }
}
