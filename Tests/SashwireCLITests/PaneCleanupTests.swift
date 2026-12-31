import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Ticks = PaneTicksTests

// The cleanup with two panes: every window a pane shows is hidden, each
// once, in the layout's reading order, before the link closes, and one
// `hideTimeout` bounds the hides however many there are. The terminal is
// split right: pane 1 on the left showing window 42, pane 2 on the right.
@Suite("Pane cleanup", .timeLimit(.minutes(1)))
struct PaneCleanupTests {
    // Window 7 of Notes, which pane 2 shows unless a test says.
    static let notes = ResolvedWindow(
        app: LaunchListFlowTests.started, window: AppFixtures.window(7, "Groceries"))

    @Test("the run's end hides every shown window, then closes the link")
    func hidesEveryWindow() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Self.twoPanes(start)
        state.stage = .session
        // Nothing reads the terminal here, so nothing could be drained.
        state.inputEnded = true

        let end = await Self.quit(flow, &state)
        await flow.cleanUp(state)

        let hides: [Message] = [.hide(windowID: 42), .hide(windowID: 7)]
        #expect(end == .quit)
        #expect(fake.attempted == hides)
        // A send fails once the link is closed: these went out before.
        #expect(fake.sent == hides)
        #expect(fake.closeCount == 1)
        #expect(terminal.restoreCount == 1)
    }

    // Pin for the timeout (1.1 holds one hide to one hideTimeout); the
    // attempted hides fail on 1.1, which hides only 42.
    @Test("hides stuck on a full socket hold the cleanup one hideTimeout in all")
    func stuckHidesShareTimeout() async throws {
        let timeouts = Gate(.held)
        let sleeper = FakeSleeper(.held(timeouts))
        // The hide of 42 is written; the hide of 7 then waits, as on a
        // socket the app stopped reading.
        let fake = FakeLink([], then: .staysOpen, sending: .heldAfter(1))
        let (flow, start) = PickerRig.steps(over: fake, sleeper: sleeper)
        let state = try await Self.twoPanes(start)

        async let cleanup: Void = flow.cleanUp(state)
        await Self.waitForAttempt(.hide(windowID: 7), on: fake)
        await timeouts.waitForArrivals(1)
        timeouts.release()
        await cleanup

        #expect(sleeper.recorded == [ShowFlow.hideTimeout])
        #expect(fake.attempted == [.hide(windowID: 42), .hide(windowID: 7)])
        #expect(fake.sent == [.hide(windowID: 42)])
        #expect(fake.closeCount == 1)
    }

    @Test("a pane waiting for its window's follow has that window hidden too")
    func waitingPaneHidden() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        let state = try await Self.twoPanes(start, follow: .waiting(ticks: 1))

        await flow.cleanUp(state)

        #expect(fake.sent == [.hide(windowID: 42), .hide(windowID: 7)])
    }

    // Pin: 1.1 hides only the current pane's window, so this holds
    // already; it keeps hiding every pane's from hiding one twice. Pane 1
    // waits for 42's follow while pane 2 shows 42 again.
    @Test("two panes showing one window hide it once")
    func sharedWindowHiddenOnce() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Self.twoPanes(start, showing: ShowRig.window)
        state.shown?.follow = .waiting(ticks: 1)

        await flow.cleanUp(state)

        #expect(fake.sent == [.hide(windowID: 42)])
    }

    // Pin: the cleanup walks `layout.panes` first. Pane 3, split below
    // pane 1, comes before pane 2 in reading order, though not by number.
    @Test("the run's end hides the windows in the layout's reading order")
    func hidesInReadingOrder() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Self.twoPanes(start)
        let three = PaneID(3)
        let split = state.layout.split(.below, newPane: three, in: PickerRig.fullTerminal)
        let added = state.panes.add(three)
        try #require(split == .split && added)
        let workLog = ResolvedWindow(app: Self.notes.app, window: AppFixtures.window(8, "Work log"))
        try Self.show(workLog, in: three, &state)

        await flow.cleanUp(state)

        #expect(state.layout.panes == [Ticks.one, three, Ticks.two])
        #expect(fake.sent == [.hide(windowID: 42), .hide(windowID: 8), .hide(windowID: 7)])
    }

    // The layout and the panes agree after every split and close; the
    // cleanup doesn't rest on that to put every window back.
    @Test("a pane the layout lacks has its window hidden last")
    func paneOutsideLayoutHidden() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = await HelpTests.showing(start)
        let added = state.panes.add(Ticks.two)
        try #require(added)
        try Self.show(Self.notes, in: Ticks.two, &state)

        await flow.cleanUp(state)

        #expect(state.layout.panes == [Ticks.one])
        #expect(fake.sent == [.hide(windowID: 42), .hide(windowID: 7)])
    }

    // `start` split right: pane 1 shows window 42 past its first frame,
    // pane 2 shows `window` from the picker, before its first frame, its
    // follow as `follow` says. Focus is on pane 1, the current pane.
    static func twoPanes(
        _ start: ShowState, showing window: ResolvedWindow = notes, follow: FollowStage? = nil
    ) async throws -> ShowState {
        var state = PaneRig.split(await HelpTests.showing(start))
        try Self.show(window, in: Ticks.two, follow: follow, &state)
        return state
    }

    // Pane `id` set to show `window`, its follow as `follow` says, through
    // `PaneSet`; pane 1 is current again after.
    static func show(
        _ window: ResolvedWindow, in id: PaneID, follow: FollowStage? = nil,
        _ state: inout ShowState
    ) throws {
        let entered = state.panes.act(on: id)
        try #require(entered)
        let forwarder = InputForwarder(windowID: window.window.id, keyboard: .legacy)
        var shown = ShownWindow(window: window, origin: .picker, forwarder: forwarder, pane: nil)
        shown.follow = follow
        state.shown = shown
        let left = state.panes.act(on: Ticks.one)
        try #require(left)
    }

    // Reads prefix q, as the loop does: what it ends the session with.
    static func quit(_ flow: ShowFlow, _ state: inout ShowState) async -> ShowEnd? {
        do throws(ShowEnd) {
            try await flow.read(Data(ShowRig.quitKeys(.legacy).utf8), &state)
        } catch {
            return error
        }

        return nil
    }

    // Returns once a send of `message` was started on `fake`, or once
    // `fake` is closed, after which the cleanup starts no send.
    static func waitForAttempt(_ message: Message, on fake: FakeLink) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await fake.waitForAttempted { $0.contains(message) } }
            group.addTask { await fake.waitForClose() }
            await group.next()
            group.cancelAll()
        }
    }
}
