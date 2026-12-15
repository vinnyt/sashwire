import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Follow = WindowFollowTests
private typealias Launch = LaunchListFlowTests

// Two panes ticking from the one ticker (`TickSchedule`): each pane's
// tick comes at its own interval, and does what 1.1's one pane's did.
// The terminal is split right: pane 1 on the left, pane 2 on the right.
@Suite("Pane ticks", .timeLimit(.minutes(1)))
struct PaneTicksTests {
    static let one = PaneID(1)
    static let two = PaneID(2)

    @Test("a picker and a shown window tick at their own paces from one ticker")
    func ownPaces() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = PaneRig.split(await HelpTests.showing(start))
        // Pane 1 shows 42, past its first frame, on the hint's 3 s.
        flow.startTicker(every: ShownWindow.hintInterval, &state)
        // Pane 2's picker, on its 2 s, with its first list answered.
        _ = state.panes.act(on: Self.two)
        try await flow.enterWindowList(&state)
        try await flow.handleServerMessage(.listReply(1, PickerFlowTests.apps), &state)
        _ = state.panes.act(on: Self.one)
        let interval = state.schedule.interval

        // At 2 s, pane 2's tick asks; at 4 s both are due, and the list
        // asked at 2 s still waits.
        try await flow.tick(state.tickToken, &state)
        let asked = await Launch.sent(fake, state)
        try await flow.tick(state.tickToken, &state)

        #expect(interval == WindowPicker.refreshInterval)
        #expect(asked == [.listRequest(1), .listRequest(2)])
        #expect(await Launch.sent(fake, state) == asked)
        Self.stopTicks(flow, &state)
    }

    @Test("a pane's tick still runs when the pane before it restarted the ticker")
    func laterPaneRuns() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Self.followBesideLaunch(flow, start)
        for _ in 1..<Follow.waitTicks {
            try await flow.tick(state.tickToken, &state)
        }
        let token = state.tickToken
        let before = await Launch.sent(fake, state)

        // At 2 s both are due. Pane 1's wait ends, and its picker's ticker
        // starts, moving the token; pane 2's tick runs all the same.
        try await flow.tick(state.tickToken, &state)

        #expect(state.tickToken != token)
        #expect(state.panes.pane(Self.one)?.shown == nil)
        #expect(
            state.panes.pane(Self.one)?.picker.notice == WindowPicker.closedNotice(ShowRig.title))
        #expect(await Launch.sent(fake, state) == before + [.hide(windowID: 42), .appsRequest(3)])
        Self.stopTicks(flow, &state)
    }

    @Test("a closed window's follow counts its own ticks")
    func followCountsOwnTicks() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Self.followBesideLaunch(flow, start)

        var stages: [FollowStage?] = []
        for _ in 1..<Follow.waitTicks {
            try await flow.tick(state.tickToken, &state)
            stages.append(state.panes.pane(Self.one)?.shown?.follow)
        }
        let waiting = await Launch.sent(fake, state)
        try await flow.tick(state.tickToken, &state)

        #expect(stages == (1..<Follow.waitTicks).map { .waiting(ticks: $0) })
        #expect(waiting == [.listRequest(1), .appsRequest(2)])
        #expect(state.panes.pane(Self.one)?.shown == nil)
        #expect(await Launch.sent(fake, state) == waiting + [.hide(windowID: 42), .appsRequest(3)])
        Self.stopTicks(flow, &state)
    }

    // Owner question 3: a list asked on a tick is the due pane's, which
    // the tick acted on. Here that is the focused pane.
    @Test("a list asked on a tick is the focused pane's")
    func tickListFocused() async throws {
        let (flow, start) = PickerRig.steps()
        // Pane 2 shows window 7, past its first frame, on the hint's 3 s.
        var state = await PaneRig.showing(
            PaneRig.notes, in: Self.two, PaneRig.split(start),
            frame: ShowFlowLoopTests.frame(1, windowID: 7))
        _ = state.panes.act(on: Self.two)
        flow.startTicker(every: ShownWindow.hintInterval, &state)
        // Pane 1's picker, focused, on its 2 s.
        _ = state.panes.act(on: Self.one)
        try await Self.listAnswered(flow, &state)

        // At 2 s only pane 1 is due; its tick asks, as request 2.
        try await flow.tick(state.tickToken, &state)

        #expect(state.requests.answer(2) == PickerRequests.Answer(kind: .list, pane: Self.one))
        Self.stopTicks(flow, &state)
    }

    // Owner question 3, refined: an unfocused pane's tick asks for itself.
    @Test("a list asked on an unfocused pane's tick is that pane's")
    func tickListUnfocused() async throws {
        let (flow, start) = PickerRig.steps()
        // Pane 1, focused, shows 42, past its first frame, on the hint's 3 s.
        var state = PaneRig.split(await HelpTests.showing(start))
        flow.startTicker(every: ShownWindow.hintInterval, &state)
        // Pane 2's picker, on its 2 s.
        _ = state.panes.act(on: Self.two)
        try await Self.listAnswered(flow, &state)

        // At 2 s only pane 2 is due; its tick asks, as request 2.
        try await flow.tick(state.tickToken, &state)

        #expect(state.requests.answer(2) == PickerRequests.Answer(kind: .list, pane: Self.two))
        Self.stopTicks(flow, &state)
    }

    // Pin: 1.1's tests drive `handleTick(_:_:)`, which checks the token,
    // then asks as `tickAsk(_:)` does.
    @Test("handleTick ignores an earlier ticker's token and asks on the running one's")
    func handleTickChecksToken() async {
        let (flow, start) = PickerRig.steps()
        var state = start
        flow.startTicker(every: WindowPicker.refreshInterval, &state)
        let stale = state.tickToken
        flow.startTicker(every: WindowPicker.refreshInterval, &state)

        await flow.handleTick(stale, &state)
        let askedOnStale = !state.requests.isEmpty
        await flow.handleTick(state.tickToken, &state)

        #expect(!askedOnStale)
        #expect(state.requests.waits(.list))
        flow.stopTicker(&state)
    }

    // Pane 1's window 42 closed after its first frame: the follow waits on
    // its 250 ms, with list request 1 out. Pane 2's launch list had its
    // apps refused for setup (request 2), and asks again on its 2 s. Focus
    // is on pane 1.
    static func followBesideLaunch(_ flow: ShowFlow, _ start: ShowState) async throws
        -> ShowState
    {
        var state = PaneRig.split(await HelpTests.showing(start))
        try await Follow.close(flow, &state)
        _ = state.panes.act(on: Self.two)
        try await flow.openLaunchList(&state)
        try await flow.handleServerMessage(.error(ShowRig.refusal.keyed(.request(2))), &state)
        _ = state.panes.act(on: Self.one)
        return state
    }

    // Puts the current pane's window list up, on its 2 s, and answers its
    // list request, the run's first. The focused pane is current after.
    static func listAnswered(_ flow: ShowFlow, _ state: inout ShowState) async throws {
        try await flow.enterWindowList(&state)
        try await flow.handleServerMessage(.listReply(1, PickerFlowTests.apps), &state)
        _ = state.panes.act(on: state.layout.focused)
    }

    // Drops every pane's ticks, which stops the ticker.
    static func stopTicks(_ flow: ShowFlow, _ state: inout ShowState) {
        for id in state.panes.ids where state.panes.act(on: id) {
            flow.stopTicker(&state)
        }
    }
}
