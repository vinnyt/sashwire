import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Help = HelpTests
private typealias Hint = WindowHintTests

// Apps macOS doesn't let Sashwire control: their windows are shown but
// take no input. The picker and the title row say so from the app's list,
// and the app's refusal of input says how to change it.
@Suite("View only", .timeLimit(.minutes(1)))
struct ViewOnlyTests {
    private static let refusal = ErrorReply(
        code: .viewOnly, message: "View only: allow Safari in Sashwire's setup.")

    @Test("the picker marks a window of an app that takes no input")
    func pickerMarks() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = start
        await flow.ask(.list, &state)

        try await flow.handleServerMessage(
            .listReply(1, [Self.safari(.denied), AppFixtures.notes(7, "Groceries")]), &state)

        let page = String(bytes: terminal.written.last ?? Data(), encoding: .utf8) ?? ""
        #expect(page.contains("view only · GitHub"))
        #expect(!page.contains("view only · Groceries"))
    }

    @Test("the title row follows the list as the app is allowed or not")
    func titleFollowsList() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = await Help.showing(start)

        // The same answer again draws nothing; with the app gone, nor
        // does its absence.
        let lists = [
            Message.listReply(1, [Self.safari(.denied)]), .listReply(2, [Self.safari(.denied)]),
            .listReply(3, []), .listReply(4, [Self.safari(.granted)]),
        ]
        for list in lists {
            try await Hint.answerTick(list, flow, &state)
        }

        let marked = WindowTitle.row(ShowRig.title, suffix: "  view only", columns: 80)
        let rows = [marked, ShowRig.title].map { TerminalControl.drawRow(0, $0) }
        #expect(terminal.written == rows.map { Data($0.utf8) })
    }

    @Test("a window picked from the list is marked from the start")
    func markedFromStart() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = start
        let app = Self.safari(.denied)
        let window = ResolvedWindow(app: app, window: app.windows[0])

        try await flow.showWindow(window, origin: .picker, &state)

        let written = terminal.written.compactMap { String(bytes: $0, encoding: .utf8) }.joined()
        #expect(written.contains(ShowRig.title + "  view only"))
        flow.stopTicker(&state)
    }

    @Test("the mark comes before the new-window hint")
    func markBeforeHint() {
        let row = WindowTitle.row("Safari", extra: 1, control: .denied, columns: 80)

        #expect(row == "Safari  view only  +1 window, prefix w")
    }

    @Test("refused input keeps the window, and the title row says why for a while")
    func refusalKeepsWindow() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = await Help.showing(start)
        flow.startTicker(every: ShownWindow.hintInterval, &state)

        try await flow.handleServerMessage(.error(Self.refusal.keyed(.window(42))), &state)
        let said = terminal.written
        try await flow.tick(state.tickToken, &state)
        try await flow.tick(state.tickToken, &state)

        #expect(state.shown?.window == ShowRig.window)
        #expect(said == [Data(TerminalControl.drawRow(0, Self.refusal.message).utf8)])
        #expect(
            terminal.written == said + [
                Data(TerminalControl.drawRow(0, ShowRig.title).utf8)
            ])
        flow.stopTicker(&state)
    }

    @Test("a refusal for a window that just closed leaves the wait for the next one")
    func refusalWhileWaiting() async throws {
        let (flow, start) = PickerRig.steps()
        var state = await Help.showing(start)
        try await WindowFollowTests.close(flow, &state)

        try await flow.handleServerMessage(.error(Self.refusal.keyed(.window(42))), &state)

        #expect(state.shown?.waitsForFollow == true)
        flow.stopTicker(&state)
    }

    @Test("a refusal under the help is said once the help closes")
    func refusalUnderHelp() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = await Help.showing(start)
        try await flow.read(Data(Help.helpKeys.utf8), &state)
        let opened = terminal.written.count

        try await flow.handleServerMessage(.error(Self.refusal.keyed(.window(42))), &state)
        let underHelp = terminal.written.count
        try await flow.read(Data("x".utf8), &state)

        #expect(underHelp == opened)
        let closed = terminal.written.dropFirst(opened)
            .compactMap { String(bytes: $0, encoding: .utf8) }.joined()
        #expect(closed.contains(Self.refusal.message))
    }

    // Safari with window 42, which Sashwire may control or not.
    private static func safari(_ control: Permission) -> AppEntry {
        let safari = AppFixtures.safari
        return AppEntry(
            pid: safari.pid, bundleID: safari.bundleID, name: safari.name,
            windows: safari.windows, control: control)
    }
}
