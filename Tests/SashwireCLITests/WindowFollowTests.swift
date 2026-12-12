import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Help = HelpTests
private typealias Hint = WindowHintTests
private typealias Launch = LaunchListFlowTests
private typealias Loop = ShowFlowLoopTests

// Following the app's new window (CAS-64): after the shown window's
// first frame, the app's noSuchWindow starts a wait of up to
// `WindowFollow.limit`, in which the session asks for the list every
// `WindowFollow.interval` and shows the first window of the same app
// that it didn't have when the show started. Otherwise the picker comes
// back with the closed notice.
@Suite("Window follow", .timeLimit(.minutes(1)))
struct WindowFollowTests {
    // Safari's windows: GitHub (42), the one shown, and Untitled (43),
    // which Safari opens as GitHub closes.
    static let github = ShowRig.window.window
    static let untitled = AppFixtures.window(43, "Untitled")

    // The pane for window 43 in `ShowRig.fullSize`.
    static let untitledPane = PaneSize(windowID: 43, pixelWidth: 800, pixelHeight: 460)

    // The title row while the session waits: window 42's pane title, closed.
    static let closedRow = TerminalControl.drawRow(0, "Safari — GitHub closed")

    // What following window 42 to window 43 writes: the screen cleared
    // under the follow notice.
    static let followWrite =
        TerminalControl.clearScreen
        + TerminalControl.titleRow("GitHub closed, showing Untitled", columns: 80)

    // How many ticks of the follow's ticker the wait lasts.
    static let waitTicks = Int(WindowFollow.limit / WindowFollow.interval)

    // The picker the wait ends in: the closed notice, and Esc quits.
    static var closedPage: String {
        var picker = WindowPicker()
        picker.note(WindowPicker.closedNotice(ShowRig.title))
        return PickerRig.screen(picker)
    }

    @Test("the follow notice says which window closed and which shows")
    func noticeText() {
        #expect(
            WindowFollow.notice(closed: "Open", showing: "Untitled")
                == "Open closed, showing Untitled")
    }

    @Test("a closed window is followed to the app's new window")
    func followsNewWindow() async throws {
        let rig = ShowRig()
        async let outcome = rig.run()
        await rig.showFrame(answer: ShowRig.ok)

        rig.link.push(.error(Loop.Errors.windowClosed.keyed(.window(42))))
        await rig.link.waitForSent { PickerRig.listRequests($0) == 2 }
        // The run's lookup was request 1; the follow's list is 2.
        rig.link.push(Self.listing([Self.untitled], answering: 2))
        await rig.link.waitForSent { $0.filter(ShowRig.isShow).count == 2 }
        rig.link.push(.frame(Loop.frame(2, windowID: 43)))
        await rig.terminal.waitForWrites(8)
        rig.terminal.type(ShowRig.quitKeys(.legacy))

        #expect(await outcome == ShowRig.quit)
        let rows = [Self.closedRow, FrameDrawing.deleteImages, Self.followWrite]
        #expect(
            Array(rig.terminal.written.dropFirst(4))
                == rows.map { Data($0.utf8) } + [
                    try Loop.drawing(Loop.frame(2, windowID: 43)), Loop.leave,
                ])
        #expect(
            Array(rig.link.sent.dropFirst(ShowRig.openingSends)) == [
                .listRequest(2), .hide(windowID: 42), .show(Self.untitledPane), .hide(windowID: 43),
            ])
    }

    @Test("the follow asks again until the new window appears")
    func asksAgain() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = await Help.showing(start)
        try await Self.close(flow, &state)

        // For a moment Safari has no listable window, so it isn't listed.
        try await Self.answerThenTick(Self.listing([], answering: 1), flow, &state)
        try await flow.handleServerMessage(Self.listing([Self.untitled], answering: 2), &state)

        #expect(state.shown?.window == Self.listed(Self.untitled, among: [Self.untitled]))
        #expect(state.shown?.origin == .picker)
        #expect(
            await Launch.sent(fake, state) == [
                .listRequest(1), .listRequest(2), .hide(windowID: 42), .show(Self.untitledPane),
            ])
        flow.stopTicker(&state)
    }

    @Test("with no new window in time the picker opens with the closed notice")
    func limitOpensPicker() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = await Help.showing(start)
        try await Self.close(flow, &state)

        // Safari missing, then with only GitHub, which it had at the
        // start, by turns. Each tick asks the next request.
        for tick in 1..<Self.waitTicks {
            let windows = tick.isMultiple(of: 2) ? [] : [Self.github]
            try await Self.answerThenTick(
                Self.listing(windows, answering: Self.request(tick)), flow, &state)
        }
        let waited = state.shown != nil
        try await Self.answerThenTick(
            Self.listing([], answering: Self.request(Self.waitTicks)), flow, &state)

        #expect(waited)
        #expect(state.shown == nil)
        #expect(state.picker.returnWindow == nil)
        let writes = [Self.closedRow, FrameDrawing.deleteImages, Self.closedPage]
        #expect(terminal.written == writes.map { Data($0.utf8) })
        let sent = await Launch.sent(fake, state)
        #expect(PickerRig.listRequests(sent) <= 9)
        #expect(!sent.contains(where: ShowRig.isShow))
        flow.stopTicker(&state)
    }

    @Test("an app missing from the list is waited out")
    func missingAppWaitedOut() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = await Help.showing(start)
        try await Self.close(flow, &state)

        for tick in 1..<Self.waitTicks {
            try await Self.answerThenTick(
                Self.listing([], answering: Self.request(tick)), flow, &state)
        }
        let waiting = state.shown?.window == ShowRig.window
        let writtenWhileWaiting = terminal.written
        try await Self.answerThenTick(
            Self.listing([], answering: Self.request(Self.waitTicks)), flow, &state)

        #expect(waiting)
        #expect(writtenWhileWaiting == [Data(Self.closedRow.utf8)])
        #expect(state.shown == nil)
        #expect(terminal.written.last == Data(Self.closedPage.utf8))
        flow.stopTicker(&state)
    }

    @Test("windows the app had at the start are not followed")
    func startWindowsNotFollowed() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = start
        let downloads = AppFixtures.window(44, "Downloads")
        let shown = Self.listed(Self.github, among: [Self.github, downloads])
        try await flow.showWindow(shown, origin: .picker, &state)
        state.shown?.lastFrame = Loop.frame(1)
        try await Self.close(flow, &state)

        try await Self.answerThenTick(Self.listing([downloads], answering: 1), flow, &state)
        let waiting = state.shown?.window == shown
        for tick in 2...Self.waitTicks {
            try await Self.answerThenTick(
                Self.listing([downloads], answering: Self.request(tick)), flow, &state)
        }

        #expect(waiting)
        #expect(state.shown == nil)
        #expect(state.picker.notice == WindowPicker.closedNotice(ShowRig.title))
        #expect(await Launch.sent(fake, state).filter(ShowRig.isShow).count == 1)
        flow.stopTicker(&state)
    }

    @Test("a window opened during the show is followed; its hint counts from that list")
    func windowOfTheShowFollowed() async throws {
        let (flow, start) = PickerRig.steps()
        var state = await Help.showing(start)
        let bookmarks = AppFixtures.window(45, "Bookmarks")
        try await Hint.answerTick(
            Self.listing([Self.github, bookmarks], answering: 1), flow, &state)
        let hinted = state.shown?.extraWindows

        try await Self.close(flow, &state)
        try await flow.handleServerMessage(Self.listing([bookmarks], answering: 2), &state)

        #expect(hinted == 1)
        #expect(state.shown?.window == Self.listed(bookmarks, among: [bookmarks]))
        #expect(state.shown?.startWindows == 1)
        #expect(state.shown?.extraWindows == 0)
        flow.stopTicker(&state)
    }

    @Test("the wait's ticker ticks every follow interval")
    func waitTicker() async throws {
        let sleeper = FakeSleeper(.stepped)
        let (flow, start) = PickerRig.steps(sleeper: sleeper)
        var state = await Help.showing(start)
        try await Self.close(flow, &state)
        let token = state.tickToken
        let ticker = state.ticker

        sleeper.advance()
        let first = await state.inbox.next()
        flow.stopTicker(&state)
        await ticker?.value

        #expect(first == .tick(token))
        #expect(!sleeper.recorded.isEmpty)
        #expect(sleeper.recorded.allSatisfy { $0 == WindowFollow.interval })
    }

    @Test("blank titles in the follow notice use the app name")
    func blankTitles() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = start
        let blank = WindowEntry(id: 42, title: "", width: 1440, height: 900)
        let alsoBlank = AppFixtures.window(43, " \u{200B}")
        try await flow.showWindow(Self.listed(blank, among: [blank]), origin: .picker, &state)
        state.shown?.lastFrame = Loop.frame(1)

        try await Self.close(flow, &state)
        try await flow.handleServerMessage(Self.listing([alsoBlank], answering: 1), &state)

        let writes = [
            TerminalControl.clearScreen + TerminalControl.titleRow("Safari", columns: 80),
            TerminalControl.drawRow(0, "Safari closed"), FrameDrawing.deleteImages,
            TerminalControl.clearScreen
                + TerminalControl.titleRow("Safari closed, showing Safari", columns: 80),
        ]
        #expect(terminal.written == writes.map { Data($0.utf8) })
        flow.stopTicker(&state)
    }

    // A bidi override and a terminal escape in the closed window's 4 KiB
    // title, an OSC title-setting sequence and another override in the new
    // window's.
    @Test("hostile titles in the closed row and the follow notice are fitted", arguments: [10, 80])
    func hostileTitles(columns: Int) async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = start
        state.terminal = TerminalSize(columns: columns, rows: 24, cellWidth: 10, cellHeight: 20)
        let longTitle = "\u{202E}Open\u{1B}[2J" + String(repeating: "x", count: 4096)
        let closed = WindowEntry(id: 42, title: longTitle, width: 1440, height: 900)
        let opened = AppFixtures.window(43, "\u{1B}]0;pwned\u{07}Untitled\u{202D}")
        try await flow.showWindow(Self.listed(closed, among: [closed]), origin: .picker, &state)
        state.shown?.lastFrame = Loop.frame(1)

        try await Self.close(flow, &state)
        try await flow.handleServerMessage(Self.listing([opened], answering: 1), &state)

        let texts = terminal.written.map { String(bytes: $0, encoding: .utf8) ?? "" }
        let rowStart = TerminalControl.drawRow(0, "")
        let closedRow = try Self.text(of: texts[1], after: rowStart)
        let followRow = try Self.text(of: texts[3], after: TerminalControl.clearScreen + rowStart)
        #expect(closedRow.hasSuffix(WindowPicker.closedSuffix))
        for row in [closedRow, followRow] {
            #expect(CellWidth.of(row) <= columns)
            #expect(!row.unicodeScalars.contains(where: Self.isUnsafe))
        }
        let notice = WindowFollow.notice(closed: longTitle, showing: opened.title)
        #expect(followRow == TerminalText.fitted(notice, toCells: columns))
        flow.stopTicker(&state)
    }

    // Safari, pid 100, with `windows`.
    static func safari(_ windows: [WindowEntry]) -> AppEntry {
        let safari = AppFixtures.safari
        return AppEntry(
            pid: safari.pid, bundleID: safari.bundleID, name: safari.name, windows: windows)
    }

    // The app's list answering request `id`: Safari with `windows`, then
    // Notes. With none, Safari isn't listed, as Sashwire.app lists only
    // apps with a listable window.
    static func listing(_ windows: [WindowEntry], answering id: RequestID) -> Message {
        .listReply(id, apps(windows))
    }

    // The id of the run's request `number`, counting from 1.
    static func request(_ number: Int) -> RequestID {
        RequestID(UInt32(number))
    }

    // The apps in `listing(windows)`.
    static func apps(_ windows: [WindowEntry]) -> [AppEntry] {
        let notes = AppFixtures.notes(7, "Groceries")
        return windows.isEmpty ? [notes] : [safari(windows), notes]
    }

    // `window` of Safari, as `listing(windows)` lists it.
    static func listed(_ window: WindowEntry, among windows: [WindowEntry]) -> ResolvedWindow {
        ResolvedWindow(app: safari(windows), window: window)
    }

    // The app's noSuchWindow for the shown window, 42: it closed.
    static func close(_ flow: ShowFlow, _ state: inout ShowState) async throws(ShowEnd) {
        let closed = Loop.Errors.windowClosed.keyed(.window(42))
        try await flow.handleServerMessage(.error(closed), &state)
    }

    // The app's `reply` to the list request out, then a tick of the
    // running ticker.
    static func answerThenTick(_ reply: Message, _ flow: ShowFlow, _ state: inout ShowState)
        async throws(ShowEnd)
    {
        try await flow.handleServerMessage(reply, &state)
        try await flow.tick(state.tickToken, &state)
    }

    // What `write` draws after `prefix`, the control sequences the CLI
    // writes itself.
    private static func text(of write: String, after prefix: String) throws -> String {
        try #require(write.hasPrefix(prefix))
        return String(write.dropFirst(prefix.count))
    }

    // Whether `scalar` is a control character or a bidi control, which no
    // sanitised text holds.
    private static func isUnsafe(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.generalCategory == .control || scalar.properties.isBidiControl
    }
}
