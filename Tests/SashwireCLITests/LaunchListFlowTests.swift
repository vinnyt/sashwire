import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

// The launch list in the session: Launch… opens it, Enter launches the
// selected app and shows its first window, Esc goes back to the window
// list. Driven a step at a time in a Kitty terminal, so Esc needs no idle
// timer: every event is posted before the loop runs, and the loop ends at
// the end of input.
@Suite("Launch list flow", .timeLimit(.minutes(1)))
struct LaunchListFlowTests {
    typealias Rig = PickerRig

    // Kitty-mode keys, from ghostty-1.4.0-macos-kitty.tsv: "enter down",
    // "escape" and "down" going down.
    static let enter = "\u{1B}[13u"
    static let escape = "\u{1B}[27u"
    static let down = "\u{1B}[1;1:1B"

    // Queued after the steps under test: once it is sent, so is everything
    // queued before it.
    static let marker = PickerFlowTests.Steps.marker

    // Notes, then Xcode: Enter on the first row starts Notes.
    static let installed = [
        InstalledApp(
            bundleID: "com.apple.Notes", name: "Notes", folder: .system, fileName: "Notes.app"),
        InstalledApp(
            bundleID: "com.apple.dt.Xcode", name: "Xcode", folder: .applications,
            fileName: "Xcode.app"),
    ]

    // What Enter on Notes sends, as the run's request `id`.
    static func launchNotes(_ id: RequestID) -> Message {
        .launch(
            id, LaunchTarget(bundleID: "com.apple.Notes", folder: .system, fileName: "Notes.app"))
    }

    // Notes once started, with windows 7 and 8.
    static let started = AppEntry(
        pid: 200, bundleID: "com.apple.Notes", name: "Notes",
        windows: [AppFixtures.window(7, "Groceries"), AppFixtures.window(8, "Work log")])

    // The pane under the title row of a 24 × 80 terminal, showing window 7.
    static let notesPane = PaneSize(windowID: 7, pixelWidth: 800, pixelHeight: 460)

    // The app failing the launch. The CLI shows whatever text the app
    // sends, so tests use this rather than repeat the app's text.
    static let failure = ErrorReply(code: .internal, message: "Notes didn't start.")

    // The launch list once `installed` arrived.
    static var listed: LaunchPicker {
        var launcher = LaunchPicker()
        launcher.listed(installed)
        return launcher
    }

    // `listed`, starting Notes.
    static var starting: LaunchPicker {
        var launcher = listed
        _ = launcher.handle(.choose, terminalRows: 24)
        return launcher
    }

    @Test("Launch… asks for the apps and lists them")
    func listsApps() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = Self.steps(over: fake, in: terminal)
        var state = start
        try await flow.enterWindowList(&state)
        let windowTick = state.tickToken

        // Enter on Launch…, the only row while the window list reads. The
        // list's answer comes first, as it was asked first; then a tick of
        // the window list's ticker, with nothing waiting.
        await Self.type(Self.enter, state)
        await state.inbox.post(.server(.listReply(1, PickerFlowTests.apps)))
        await state.inbox.post(.server(.appsReply(2, Self.installed)))
        await state.inbox.post(.tick(windowTick))
        await state.inbox.post(.inputClosed)
        await PickerFlowTests.loop(flow, &state)

        let pages = [
            Rig.screen(WindowPicker()), Self.screen(LaunchPicker()), Self.screen(Self.listed),
        ]
        #expect(terminal.written == pages.map { Data($0.utf8) })
        #expect(pages[1].contains(LaunchPicker.reading))
        #expect(pages[2].contains(LaunchPicker.counts(2)))
        #expect(state.ticker == nil)
        #expect(await Self.sent(fake, state) == [.listRequest(1), .appsRequest(2)])
        flow.stopTicker(&state)
    }

    @Test("Enter sends launch and the reply shows the first window")
    func launchShows() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = Self.steps(over: fake, in: terminal)
        var state = start
        try await Self.openListed(flow, &state)

        await Self.type(Self.enter, state)
        await state.inbox.post(.server(.launchReply(2, Self.started)))
        await state.inbox.post(.inputClosed)
        await PickerFlowTests.loop(flow, &state)

        let window = ResolvedWindow(app: Self.started, window: Self.started.windows[0])
        #expect(state.shown?.window == window)
        #expect(state.shown?.origin == .picker)
        #expect(state.launcher == nil)
        let title =
            TerminalControl.clearScreen + TerminalControl.titleRow(window.title, columns: 80)
        let writes = [
            Self.screen(LaunchPicker()), Self.screen(Self.listed), Self.screen(Self.starting),
            title,
        ]
        #expect(terminal.written == writes.map { Data($0.utf8) })
        #expect(writes[2].contains(LaunchPicker.starting("Notes")))
        #expect(
            await Self.sent(fake, state) == [
                .appsRequest(1),
                .launch(
                    2,
                    LaunchTarget(
                        bundleID: "com.apple.Notes", folder: .system, fileName: "Notes.app")),
                .show(Self.notesPane),
            ])
    }

    @Test("a launch error shows in the header")
    func launchError() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = Self.steps(over: fake, in: terminal)
        var state = start
        try await Self.openListed(flow, &state)

        await Self.type(Self.enter, state)
        await state.inbox.post(.server(.error(Self.failure.keyed(.request(2)))))
        await state.inbox.post(.inputClosed)
        await PickerFlowTests.loop(flow, &state)

        var failed = Self.starting
        failed.failed(Self.failure.message)
        let page = Self.screen(failed)
        #expect(terminal.written.last == Data(page.utf8))
        #expect(page.contains(Self.failure.message))
        #expect(state.launcher?.status == .listed)
        #expect(state.shown == nil)
        #expect(await Self.sent(fake, state) == [.appsRequest(1), Self.launchNotes(2)])
    }

    @Test("Esc while starting goes back and the late reply is ignored")
    func escapeWhileStarting() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = Self.steps(over: fake, in: terminal)
        var state = start
        try await Self.openListed(flow, &state)

        await Self.type(Self.enter, state)
        await Self.type(Self.escape, state)
        await state.inbox.post(.server(.launchReply(2, Self.started)))
        await state.inbox.post(.inputClosed)
        await PickerFlowTests.loop(flow, &state)

        #expect(state.shown == nil)
        #expect(state.launcher == nil)
        let writes = [
            Self.screen(LaunchPicker()), Self.screen(Self.listed), Self.screen(Self.starting),
            Rig.screen(WindowPicker()),
        ]
        #expect(terminal.written == writes.map { Data($0.utf8) })
        // The window list's request went out at once.
        #expect(
            await Self.sent(fake, state) == [.appsRequest(1), Self.launchNotes(2), .listRequest(3)])
        flow.stopTicker(&state)
    }

    @Test("the window list's request goes out while a launch waits")
    func listSentWhileLaunchWaits() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = Self.steps(over: fake, in: terminal)
        var state = start
        try await Self.openListed(flow, &state)
        await Self.type(Self.enter, state)
        await Self.type(Self.escape, state)
        await state.inbox.post(.inputClosed)
        await PickerFlowTests.loop(flow, &state)

        // The window list is up and its ticker runs: a tick, then Enter on
        // Launch…, the only row while the window list reads.
        await state.inbox.post(.tick(state.tickToken))
        await Self.type(Self.enter, state)
        await state.inbox.post(.inputClosed)
        await PickerFlowTests.loop(flow, &state)

        #expect(
            await Self.sent(fake, state) == [
                .appsRequest(1), Self.launchNotes(2), .listRequest(3), .appsRequest(4),
            ])
        let reopened = Data(Self.screen(LaunchPicker()).utf8)
        #expect(terminal.written.last == reopened)

        // The launch's answer, an error the new list isn't waiting for,
        // sends nothing more; the tick asked nothing, as the window list's
        // request waited.
        await state.inbox.post(.server(.error(Self.failure.keyed(.request(2)))))
        await state.inbox.post(.inputClosed)
        await PickerFlowTests.loop(flow, &state)

        #expect(terminal.written.last == reopened)
        #expect(
            await Self.sent(fake, state) == [
                .appsRequest(1), Self.launchNotes(2), .listRequest(3), .appsRequest(4),
            ])
    }

    @Test("the window list's ticker asks for the list while only an apps request waits")
    func listTickBesideApps() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = Self.steps(over: fake, in: FakeTerminal(.size(ShowRig.fullSize)))
        var state = start
        try await flow.openLaunchList(&state)

        // Esc before the apps come, the window list's answer, then a tick:
        // only the apps request waits.
        await Self.type(Self.escape, state)
        await state.inbox.post(.server(.listReply(2, PickerFlowTests.apps)))
        await state.inbox.post(.inputClosed)
        await PickerFlowTests.loop(flow, &state)
        await flow.handleTick(state.tickToken, &state)

        #expect(state.requests.waits(.apps))
        #expect(
            await Self.sent(fake, state) == [.appsRequest(1), .listRequest(2), .listRequest(3)])
        flow.stopTicker(&state)
    }

    // A session driven a step at a time over `fake`, drawing in
    // `terminal`, with the input modes of a Kitty terminal.
    static func steps(over fake: FakeLink, in terminal: FakeTerminal) -> (ShowFlow, ShowState) {
        let (flow, start) = Rig.steps(over: fake, in: terminal)
        var state = start
        state.modes = ShowRig.kitty
        state.keys = PickerKeys(modes: ShowRig.kitty)
        return (flow, state)
    }

    // Opens the launch list and lists `installed`: its two pages drawn, the
    // apps request sent and answered.
    static func openListed(_ flow: ShowFlow, _ state: inout ShowState) async throws {
        try await flow.openLaunchList(&state)
        try await flow.handleServerMessage(.appsReply(1, installed), &state)
    }

    // The page `launcher` draws on a terminal of `rows` rows by 80
    // columns.
    static func screen(_ launcher: LaunchPicker, rows: Int = 24) -> String {
        var launcher = launcher
        return PickerText.screen(
            launcher.page(terminalRows: rows), on: .whole(columns: 80, rows: rows))
    }

    // Posts `keys` as one read of the terminal.
    static func type(_ keys: String, _ state: ShowState) async {
        await state.inbox.post(.input(Data(keys.utf8)))
    }

    // Every message sent so far, once all that was queued went out.
    static func sent(_ fake: FakeLink, _ state: ShowState) async -> [Message] {
        let markers = fake.sent.filter { $0 == marker }.count + 1
        await state.sender.queue(marker)
        await fake.waitForSent { $0.filter { $0 == marker }.count >= markers }
        return fake.sent.filter { $0 != marker }
    }
}
