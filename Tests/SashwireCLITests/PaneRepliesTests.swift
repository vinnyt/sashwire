import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Launch = LaunchListFlowTests
private typealias Loop = ShowFlowLoopTests

// The app's answers go to the panes that asked: a list reply to every
// pane, an apps reply to every launch list not starting an app, and a
// launch's reply or refusal, or a list's refusal, to the pane that sent
// the request only. The terminal is split right (`PaneRig`): pane 1 on
// the left, focused, and pane 2 on the right. Driven a step at a time.
@Suite("Pane replies", .timeLimit(.minutes(1)))
struct PaneRepliesTests {
    // Which pane asks for the list the app refuses. Focus is on the other
    // pane, where the refusal's event starts.
    enum Asker: CaseIterable, Sendable {
        // Pane 2's picker; pane 1 shows window 42.
        case picker

        // Pane 1, showing window 42, for its hint; pane 2 is a picker.
        case window
    }

    // What pane 2's launch list does when the apps come.
    enum OtherList: CaseIterable, Sendable {
        // Waits for them, as pane 1's does.
        case reading

        // Starts Notes, from the apps it listed before.
        case starting
    }

    static let one = ShowPane.firstID
    static let two = PaneID(2)

    // Each pane's cells, its title row over its content, in
    // `PickerRig.fullTerminal`: columns 0 to 38, and 40 to 79.
    static let left = CellRect(column: 0, row: 0, columns: 39, rows: 24)
    static let right = CellRect(column: 40, row: 0, columns: 40, rows: 24)

    // Safari, as the launch list lists it.
    static let safari = InstalledApp(
        bundleID: "com.apple.Safari", name: "Safari", folder: .applications,
        fileName: "Safari.app")

    // The app failing a list request.
    static let listFailure = ErrorReply(code: .internal, message: "The list failed.")

    @Test("one list reply lists every picker and counts every shown pane's hint")
    func listReplyToEveryPane() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        // Pane 1 shows 42 of Safari, which had 2 windows at the start;
        // pane 2's picker asks for the list, request 1.
        let safari = WindowHintTests.safari(more: 1)
        let shown = ResolvedWindow(app: safari, window: safari.windows[0])
        var state = await PaneRig.showing(
            shown, in: Self.one, PaneRig.split(start), frame: Loop.frame(1))
        _ = state.panes.act(on: Self.two)
        await flow.ask(.list, &state)
        _ = state.panes.act(on: state.layout.focused)
        let before = terminal.written.count
        // Safari now has 3 windows.
        let apps = [WindowHintTests.safari(more: 2), AppFixtures.notes(7, "Groceries")]

        try await flow.handleServerMessage(.listReply(1, apps), &state)

        let writes = Array(terminal.written.dropFirst(before))
        let size = PickerRig.fullTerminal
        let frame = try #require(state.layout.frames(in: size).first { $0.id == Self.two })
        let canvas = PaneCanvas(frame, in: size)
        var listing = PickerRig.listing(apps)
        let page = PaneTitle.pickerScreen(
            listing.page(terminalRows: canvas.rows), on: canvas, mark: .unfocused)
        let title = try #require(writes.first)
        #expect(state.latestList == apps)
        #expect(state.panes.pane(Self.two)?.picker.list.rows == listing.list.rows)
        #expect(writes.count == 2)
        #expect(writes.last == Data(page.utf8))
        #expect(DrawnCells(Data(page.utf8), in: size).lie(in: Self.right))
        #expect(state.panes.pane(Self.one)?.shown?.extraWindows == 1)
        #expect(String(bytes: title, encoding: .utf8)?.contains(WindowTitle.hint(1)) == true)
        #expect(DrawnCells(title, in: size).lie(in: Self.left))
    }

    @Test(
        "an apps reply fills every launch list not starting an app",
        arguments: OtherList.allCases)
    func appsReplyToEveryList(_ other: OtherList) async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = PaneRig.split(start)
        // Pane 1's launch list asks for the apps, request 1.
        try await flow.openLaunchList(&state)
        _ = state.panes.act(on: Self.two)
        switch other {
        case .reading:
            try await flow.openLaunchList(&state)
        case .starting:
            state.launcher = Launch.starting
        }
        _ = state.panes.act(on: state.layout.focused)
        let before = terminal.written.count

        try await flow.handleServerMessage(.appsReply(1, [Self.safari]), &state)

        var listed = LaunchPicker()
        listed.listed([Self.safari])
        let first = try #require(state.panes.pane(Self.one)?.launcher)
        let second = try #require(state.panes.pane(Self.two)?.launcher)
        let writes = terminal.written.dropFirst(before).map {
            DrawnCells($0, in: PickerRig.fullTerminal)
        }
        // Each list drawn in its own pane's cells, in the layout's order.
        let panes = other == .reading ? [Self.left, Self.right] : [Self.left]
        let secondList = other == .reading ? listed : Launch.starting
        #expect(Launch.screen(first) == Launch.screen(listed))
        #expect(Launch.screen(second) == Launch.screen(secondList))
        #expect(writes.count == panes.count)
        #expect(zip(writes, panes).allSatisfy { $0.lie(in: $1) })
    }

    // A list that has its apps keeps them, and its pace, when the apps
    // are refused for another pane: the refusal is for lists without them.
    @Test("an apps refusal changes only launch lists still without their apps")
    func appsRefusalToListsReading() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = PaneRig.split(start)
        // Pane 1's launch list asks for the apps, request 1, and lists them.
        try await flow.openLaunchList(&state)
        try await flow.handleServerMessage(.appsReply(1, [Self.safari]), &state)
        // Pane 2: Launch… asks, request 2; Esc, then Launch… again, whose
        // request is held back while request 2 waits.
        _ = state.panes.act(on: Self.two)
        try await flow.openLaunchList(&state)
        _ = try await flow.launchStep(.back, &state)
        try await flow.openLaunchList(&state)
        _ = state.panes.act(on: state.layout.focused)
        let before = terminal.written.count

        try await flow.handleServerMessage(.error(ShowRig.refusal.keyed(.request(2))), &state)

        var listed = LaunchPicker()
        listed.listed([Self.safari])
        let first = try #require(state.panes.pane(Self.one)?.launcher)
        let second = try #require(state.panes.pane(Self.two)?.launcher)
        let output = terminal.written.dropFirst(before).reduce(Data(), +)
        let drawn = DrawnCells(output, in: PickerRig.fullTerminal)
        #expect(Launch.screen(first) == Launch.screen(listed))
        #expect(first.status == .listed)
        #expect(state.schedule.need(of: Self.one) == nil)
        #expect(second.status == .refused(ShowRig.refusal.message))
        #expect(state.schedule.need(of: Self.two) == WindowPicker.refreshInterval)
        #expect(!drawn.cells.isEmpty && drawn.lie(in: Self.right))
        PaneTicksTests.stopTicks(flow, &state)
    }

    // Pin: a launch list whose own apps request was held back, while
    // another pane's waited, takes that request's refusal too, and asks
    // again on its own ticks. Were the refusal the asker's only, the list
    // would read for good, with no ticks.
    @Test("an apps refusal reaches a launch list whose own request was held back")
    func appsRefusalToHeldBackList() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = PaneRig.split(start)
        // Pane 1's Launch… asks for the apps, request 1; pane 2's Launch…
        // asks nothing while request 1 waits.
        try await flow.openLaunchList(&state)
        _ = state.panes.act(on: Self.two)
        try await flow.openLaunchList(&state)
        _ = state.panes.act(on: state.layout.focused)
        let sent = await Launch.sent(fake, state)

        try await flow.handleServerMessage(.error(ShowRig.refusal.keyed(.request(1))), &state)

        let first = try #require(state.panes.pane(Self.one)?.launcher)
        let second = try #require(state.panes.pane(Self.two)?.launcher)
        #expect(sent == [.appsRequest(1)])
        #expect(first.status == .refused(ShowRig.refusal.message))
        #expect(second.status == .refused(ShowRig.refusal.message))
        #expect(state.schedule.need(of: Self.one) == WindowPicker.refreshInterval)
        #expect(state.schedule.need(of: Self.two) == WindowPicker.refreshInterval)
        PaneTicksTests.stopTicks(flow, &state)
    }

    // Owner question 3.
    @Test("a list refusal changes only the pane that asked", arguments: Asker.allCases)
    func listRefusalToAsker(_ asker: Asker) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = await PaneRig.showing(
            ShowRig.window, in: Self.one, PaneRig.split(start), frame: Loop.frame(1))
        let (asking, other) = asker == .picker ? (Self.two, Self.one) : (Self.one, Self.two)
        _ = state.layout.focus(other)
        _ = state.panes.act(on: asking)
        await flow.ask(.list, &state)
        // The refusal's event starts on the focused pane.
        _ = state.panes.act(on: state.layout.focused)
        let page = PickerRig.screen(try #require(state.panes.pane(Self.two)?.picker))
        let before = terminal.written.count
        let refusal = asker == .picker ? ShowRig.refusal : Self.listFailure

        try await flow.handleServerMessage(.error(refusal.keyed(.request(1))), &state)

        let output = terminal.written.dropFirst(before).reduce(Data(), +)
        let drawn = DrawnCells(output, in: PickerRig.fullTerminal)
        let first = try #require(state.panes.pane(Self.one))
        let second = try #require(state.panes.pane(Self.two))
        #expect(!drawn.cells.isEmpty)
        switch asker {
        case .picker:
            #expect(second.picker.status == .refused(refusal.message))
            #expect(first.shown?.window == ShowRig.window)
            #expect(!(await Launch.sent(fake, state)).contains(.hide(windowID: 42)))
            #expect(drawn.lie(in: Self.right))
        case .window:
            #expect(first.shown == nil)
            #expect(first.picker.notice == PickerNotice(text: refusal.message))
            #expect(first.picker.returnWindow == ShowRig.window)
            #expect(PickerRig.screen(second.picker) == page)
            #expect(drawn.lie(in: Self.left))
        }
        PaneTicksTests.stopTicks(flow, &state)
    }
}

// Launches from two panes at once: each goes out, and each answer goes to
// the pane that sent it.
extension PaneRepliesTests {
    @Test("a launch's reply shows its window in the pane that sent it")
    func launchReplyToSender() async throws {
        let (flow, start) = PickerRig.steps()
        var state = try await Self.startingSafari(flow, start)

        try await flow.handleServerMessage(.launchReply(1, AppFixtures.safari), &state)

        let first = try #require(state.panes.pane(Self.one))
        #expect(state.panes.pane(Self.two)?.shown?.window == ShowRig.window)
        #expect(first.shown == nil)
        #expect(first.launcher?.startingTarget == Self.safari.target)
        PaneTicksTests.stopTicks(flow, &state)
    }

    @Test("a launch from one pane goes out while another pane's waits")
    func launchesFromTwoPanes() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        let state = try await Self.startingSafari(flow, start)

        let sent = await Launch.sent(fake, state)

        #expect(sent == [.launch(1, Self.safari.target), .launch(2, Self.safari.target)])
    }

    @Test("a launch refused while another pane's waits shows the app's message in its pane")
    func launchRefusalToSender() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = try await Self.startingSafari(flow, start)
        let before = terminal.written.count
        let busy = Launch.Waiting.busy(2)

        try await flow.handleServerMessage(.error(busy), &state)

        let output = terminal.written.dropFirst(before).reduce(Data(), +)
        let drawn = DrawnCells(output, in: PickerRig.fullTerminal)
        let first = try #require(state.panes.pane(Self.one)?.launcher)
        let second = try #require(state.panes.pane(Self.two)?.launcher)
        #expect(first.notice == Launch.Waiting.alreadyStarting)
        #expect(first.status == .listed)
        #expect(second.startingTarget == Self.safari.target)
        #expect(second.notice == nil)
        #expect(!drawn.cells.isEmpty && drawn.lie(in: Self.left))
    }

    // Pin: an answer is never taken as another pane's. Pane 1 starts
    // Safari too, so its launch's answer would show there.
    @Test("a launch's reply or a list's refusal for a pane that closed is dropped")
    func closedPaneAnswersDropped() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Self.startingSafari(flow, start)
        // Pane 2 asks for the list too, as request 3, then closes.
        _ = state.panes.act(on: Self.two)
        await flow.ask(.list, &state)
        _ = state.layout.focus(Self.two)
        _ = state.layout.closeFocused()
        _ = state.panes.act(on: state.layout.focused)
        _ = state.panes.remove(Self.two)
        let sent = await Launch.sent(fake, state)
        let before = terminal.written.count

        try await flow.handleServerMessage(.launchReply(1, AppFixtures.safari), &state)
        try await flow.handleServerMessage(.error(ShowRig.refusal.keyed(.request(3))), &state)

        let first = try #require(state.panes.pane(Self.one))
        #expect(first.shown == nil)
        #expect(first.launcher?.startingTarget == Self.safari.target)
        #expect(first.picker.status == .reading)
        #expect(terminal.written.count == before)
        #expect(await Launch.sent(fake, state) == sent)
        // Only pane 1's launch, request 2, still waits.
        let launch = PickerRequests.Answer(kind: .launch(Self.safari.target), pane: Self.one)
        #expect(state.requests.answer(2) == launch)
        #expect(state.requests.isEmpty)
    }

    // `start` split right, each pane's launch list listing Safari and
    // starting it with Enter: pane 2 first, as request 1, then pane 1, as
    // request 2. Focus is on pane 1, the current pane.
    static func startingSafari(_ flow: ShowFlow, _ start: ShowState) async throws -> ShowState {
        var state = PaneRig.split(start)
        for pane in [two, one] {
            _ = state.panes.act(on: pane)
            var launcher = LaunchPicker()
            launcher.listed([safari])
            let outcome = launcher.handle(.choose, terminalRows: PickerRig.fullTerminal.rows)
            state.launcher = launcher
            _ = try await flow.launchStep(outcome, &state)
        }
        _ = state.panes.act(on: state.layout.focused)
        return state
    }
}
