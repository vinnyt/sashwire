import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Help = HelpTests
private typealias Launch = LaunchListFlowTests

// The new-window hint: while a window is shown the CLI asks for the list
// every `ShownWindow.hintInterval`, and the title row counts the windows
// the shown app has beyond those it had when the show started.
@Suite("Window hint", .timeLimit(.minutes(1)))
struct WindowHintTests {
    @Test("one more window adds the singular hint")
    func oneMore() {
        #expect(WindowTitle.hint(1) == "  +1 window, prefix w")
    }

    @Test("more windows add the plural hint; none adds nothing")
    func plural() {
        #expect(WindowTitle.hint(2) == "  +2 windows, prefix w")
        #expect(WindowTitle.hint(0).isEmpty)
        #expect(WindowTitle.row(ShowRig.title, extra: 0, columns: 80) == ShowRig.title)
    }

    @Test("the hint survives a long title")
    func longTitle() {
        let title = String(repeating: "a", count: 200)

        let row = WindowTitle.row(title, extra: 1, columns: 40)

        #expect(row.hasSuffix(WindowTitle.hint(1)))
        #expect(CellWidth.of(row) == 40)
    }

    @Test("the title is fitted before the hint; a hint wider than the row is cut")
    func rowFitted() {
        let title = "x\u{1B}[2Jy"
        let hint = WindowTitle.hint(2)
        let titleCells = 80 - CellWidth.of(hint)

        #expect(
            WindowTitle.row(title, extra: 2, columns: 80)
                == TerminalText.fitted(title, toCells: titleCells) + hint)
        #expect(
            WindowTitle.row(title, extra: 2, columns: 10) == TerminalText.fitted(hint, toCells: 10))
        #expect(WindowTitle.row(title, extra: 2, columns: -1).isEmpty)
    }

    @Test("a tick asks for the list once at a time")
    func hintPolls() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = start
        try await flow.showWindow(ShowRig.window, origin: .picker, &state)
        // Its first frame came: the hint asks only after it.
        state.shown?.lastFrame = ShowFlowLoopTests.frame(1)

        // The second tick finds the first one's request waiting.
        await state.inbox.post(.tick(state.tickToken))
        await state.inbox.post(.tick(state.tickToken))
        await state.inbox.post(.inputClosed)
        await PickerFlowTests.loop(flow, &state)
        let asked = await Launch.sent(fake, state)

        // Answered, so the next tick asks again.
        await state.inbox.post(.server(Self.listing(more: 0, answering: 1)))
        await state.inbox.post(.tick(state.tickToken))
        await state.inbox.post(.inputClosed)
        await PickerFlowTests.loop(flow, &state)

        #expect(asked == [.show(ShowRig.pane), .listRequest(1)])
        #expect(
            await Launch.sent(fake, state) == [
                .show(ShowRig.pane), .listRequest(1), .listRequest(2),
            ])
        flow.stopTicker(&state)
    }

    @Test("showing a window starts a ticker that ticks every hint interval")
    func hintTicker() async throws {
        let sleeper = FakeSleeper(.stepped)
        let (flow, start) = PickerRig.steps(sleeper: sleeper)
        var state = start
        try await flow.showWindow(ShowRig.window, origin: .picker, &state)
        let token = state.tickToken
        let ticker = state.ticker

        sleeper.advance()
        let first = await state.inbox.next()
        sleeper.advance()
        let second = await state.inbox.next()
        flow.stopTicker(&state)
        await ticker?.value

        #expect(first == .tick(token))
        #expect(second == .tick(token))
        #expect(sleeper.recorded.allSatisfy { $0 == ShownWindow.hintInterval })
    }

    @Test("a new window in the shown app redraws the title row")
    func hintDrawn() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = await Help.showing(start)

        // The same count again draws nothing; with the app gone, none.
        let notes = AppFixtures.notes(7, "Groceries")
        let lists = [
            Self.listing(more: 1, answering: 1), Self.listing(more: 1, answering: 2),
            Self.listing(more: 2, answering: 3),
        ]
        for list in lists + [.listReply(4, [notes])] {
            try await Self.answerTick(list, flow, &state)
        }

        let rows = [1, 2, 0].map { Data(Self.titleRow($0).utf8) }
        #expect(terminal.written == rows)
        #expect(state.shown?.extraWindows == 0)
    }

    @Test("only a list answering a list request counts the windows")
    func unaskedListIgnored() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = await Help.showing(start)

        // None waiting, then the launch list's apps request waiting.
        // Neither list answers a list request: the second comes while the
        // apps request, the link's request 1, waits.
        try await flow.handleServerMessage(Self.listing(more: 1, answering: 1), &state)
        await flow.ask(.apps, &state)
        try await flow.handleServerMessage(Self.listing(more: 1, answering: 1), &state)

        #expect(state.requests.isEmpty)
        #expect(state.shown?.extraWindows == 0)
        #expect(terminal.written.isEmpty)
    }

    @Test("a tick asks for the list while only an apps request and a launch wait")
    func otherRequestsWait() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = start
        let notes = LaunchTarget(
            bundleID: "com.apple.Notes", folder: .system, fileName: "Notes.app")
        // Out before the show: the launch list's apps request and a launch.
        await flow.ask(.apps, &state)
        await flow.ask(.launch(notes), &state)
        try await flow.showWindow(ShowRig.window, origin: .picker, &state)
        // Its first frame came: the hint asks only after it.
        state.shown?.lastFrame = ShowFlowLoopTests.frame(1)

        await flow.handleTick(state.tickToken, &state)

        #expect(
            await Launch.sent(fake, state) == [
                .appsRequest(1), Launch.launchNotes(2), .show(ShowRig.pane), .listRequest(3),
            ])
        flow.stopTicker(&state)
    }

    @Test("a new show starts the count at zero")
    func hintResets() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = start
        try await flow.showWindow(ShowRig.window, origin: .picker, &state)
        state.shown?.lastFrame = ShowFlowLoopTests.frame(1)
        try await Self.answerTick(Self.listing(more: 1, answering: 1), flow, &state)
        let counted = state.shown?.extraWindows

        try await flow.pickAnother(&state)
        try await flow.showWindow(ShowRig.window, origin: .picker, &state)

        #expect(counted == 1)
        #expect(state.shown?.extraWindows == 0)
        let shownAgain = TerminalControl.clearScreen + Self.titleRow(0)
        #expect(terminal.written.last == Data(shownAgain.utf8))
        flow.stopTicker(&state)
    }

    @Test("the count starts from the windows the app had in the list the show came from")
    func countFromList() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = start
        let safari = Self.safari(more: 1)
        let window = ResolvedWindow(app: safari, window: safari.windows[0])
        try await flow.showWindow(window, origin: .picker, &state)
        state.shown?.lastFrame = ShowFlowLoopTests.frame(1)

        try await Self.answerTick(Self.listing(more: 1, answering: 1), flow, &state)
        let unchanged = terminal.written.count
        try await Self.answerTick(Self.listing(more: 2, answering: 2), flow, &state)

        #expect(state.shown?.startWindows == 2)
        #expect(unchanged == 1)
        #expect(terminal.written.last == Data(Self.titleRow(1).utf8))
        flow.stopTicker(&state)
    }

    @Test("a new window under the help is drawn once it closes")
    func hintUnderHelp() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = await Help.showing(start)

        try await flow.read(Data(Help.helpKeys.utf8), &state)
        try await Self.answerTick(Self.listing(more: 1, answering: 1), flow, &state)
        try await flow.read(Data("x".utf8), &state)
        // The redrawn frame is written in the background.
        await flow.output.idle()

        let opened = [FrameDrawing.deleteImages, Help.screen].map { Data($0.utf8) }
        let title = WindowTitle.row(ShowRig.title, extra: 1, columns: 80)
        let closed = try Help.redrawn(ShowFlowLoopTests.frame(1), title: title)
        #expect(terminal.written == opened + closed)
    }

    // The probe's timeout waits until it is cancelled, the ticker's first
    // sleep waits for `advance()`, and every sleep after that throws: the
    // ticker stops after one tick, and the cleanup's timeouts end at once.
    // The tick comes once the first frame is drawn, as the hint asks only
    // after it.
    @Test("sashwire show asks for the list every hint interval too, and draws the hint")
    func showPolls() async {
        let sleeper = FakeSleeper(.stepped, limit: 2, holding: KittyProbe.timeout)
        let rig = ShowRig(sleeper: sleeper)
        async let outcome = rig.run()
        await rig.answerProbe()
        rig.link.push(.frame(ShowFlowLoopTests.frame(1)))
        await rig.terminal.waitForWrites(4)

        await sleeper.waitForParks(1)
        sleeper.advance()
        // The first list request found the window to show.
        await rig.link.waitForSent { PickerRig.listRequests($0) == 2 }
        // The run's lookup was request 1; the hint's list is 2.
        rig.link.push(Self.listing(more: 2, answering: 2))
        await rig.terminal.waitForWrites(5)
        rig.terminal.type(ShowRig.quitKeys(.legacy))

        #expect(await outcome == ShowRig.quit)
        #expect(rig.writtenText.dropFirst(4).first == Self.titleRow(2))
        #expect(sleeper.recorded.contains(ShownWindow.hintInterval))
    }

    // Safari, the app of window 42: its window GitHub and `more` new ones.
    static func safari(more: Int) -> AppEntry {
        let safari = AppFixtures.safari
        let added = (0..<more).map { AppFixtures.window(UInt32(50 + $0), "New") }
        return AppEntry(
            pid: safari.pid, bundleID: safari.bundleID, name: safari.name,
            windows: safari.windows + added)
    }

    // The app's list, where Safari has `more` new windows and Notes one.
    static func listing(more: Int, answering id: RequestID) -> Message {
        .listReply(id, [safari(more: more), AppFixtures.notes(7, "Groceries")])
    }

    // Window 42's title row in 80 columns with `extra` new windows.
    static func titleRow(_ extra: Int) -> String {
        TerminalControl.drawRow(0, WindowTitle.row(ShowRig.title, extra: extra, columns: 80))
    }

    // A tick of the running ticker, then the app's `reply` to the list
    // request it sent.
    static func answerTick(_ reply: Message, _ flow: ShowFlow, _ state: inout ShowState)
        async throws(ShowEnd)
    {
        await flow.handleTick(state.tickToken, &state)
        try await flow.handleServerMessage(reply, &state)
    }
}
