import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

@Suite("Picker flow: the window list", .timeLimit(.minutes(1)))
struct PickerFlowTests {
    typealias Rig = PickerRig

    // Safari's window GitHub and Notes' window Groceries, in that order.
    static let apps = [AppFixtures.safari, AppFixtures.notes(7, "Groceries")]

    // The app refusing the list. The CLI shows whatever text the app
    // sends, so tests use this rather than repeat the app's text.
    static let refusal = ErrorReply(code: .permissionMissing, message: "Recording is off.")

    // A quit key, the probe answer that sets the keyboard protocol it is
    // typed in, and the cleanup's last write in that protocol.
    struct QuitCase: Sendable {
        let keys: String
        let answer: String
        let leave: String
    }

    // Ctrl-C in legacy mode; Esc in Kitty mode, as a lone ESC waits for
    // the parser's idle timer; prefix q in legacy mode.
    static let quitCases = [
        QuitCase(keys: "\u{3}", answer: ShowRig.ok, leave: ShowRig.leave),
        QuitCase(keys: "\u{1B}[27u", answer: ShowRig.kittyOK, leave: ShowRig.leaveKitty),
        QuitCase(keys: ShowRig.quitKeys(.legacy), answer: ShowRig.ok, leave: ShowRig.leave),
    ]

    @Test("sashwire with no arguments draws the picker and asks for the list")
    func opensPicker() async {
        let rig = Rig()
        async let outcome = rig.run()

        await rig.open()
        rig.terminal.type("\u{3}")

        #expect(await outcome == ShowRig.quit)
        #expect(rig.link.sent == Rig.openingSends)
        let firstPage = Rig.screen(WindowPicker())
        #expect(rig.writtenText == Rig.openingWrites + [firstPage, ShowRig.leave])
        #expect(firstPage.contains(WindowPicker.reading))
    }

    @Test("the list arrives and is drawn")
    func listDrawn() async {
        let rig = Rig()
        async let outcome = rig.run()
        await rig.open()

        rig.link.push(.listReply(1, Self.apps))
        await rig.terminal.waitForWrites(4)
        rig.terminal.type("\u{3}")

        #expect(await outcome == ShowRig.quit)
        let page = Rig.screen(Rig.listing(Self.apps))
        #expect(rig.writtenText.dropFirst(3).first == page)
        #expect(page.contains("Groceries"))
        #expect(page.contains(WindowPicker.counts(apps: 2, windows: 2)))
    }

    @Test("typing filters the rows")
    func typingFilters() async {
        let rig = Rig()
        async let outcome = rig.run()
        await rig.open()
        rig.link.push(.listReply(1, Self.apps))
        await rig.terminal.waitForWrites(4)

        rig.terminal.type("groc")
        await rig.terminal.waitForWrites(5)
        rig.terminal.type("\u{3}")

        #expect(await outcome == ShowRig.quit)
        var picker = Rig.listing(Self.apps)
        _ = picker.handle(.type("groc"), terminalRows: 24)
        let page = Rig.screen(picker)
        #expect(rig.writtenText.dropFirst(4).first == page)
        #expect(page.contains("Groceries"))
        #expect(!page.contains("GitHub"))
    }

    @Test("Ctrl-C, Esc and prefix q quit and restore the terminal", arguments: quitCases)
    func quitPaths(quit: QuitCase) async {
        let rig = Rig()
        async let outcome = rig.run()
        await rig.open(quit.answer)

        rig.terminal.type(quit.keys)

        #expect(await outcome == ShowRig.quit)
        #expect(rig.writtenText.last == quit.leave)
        #expect(rig.terminal.restoreCount == 1)
        #expect(rig.link.closeCount == 1)
        // The probe's timeout, the ticker and the drain's timeout.
        await rig.sleeper.waitForCancellations(3)
        #expect(rig.sleeper.cancelledCount == 3)
    }

    @Test("a tick asks again only when no list request waits")
    func noRequestPileUp() async throws {
        // Every send waits, as for an app that stopped reading: the first
        // is under way, the rest wait in the sender, so none can be missed.
        let fake = FakeLink([], then: .staysOpen, sending: .heldAfter(0))
        let (flow, start) = Rig.steps(over: fake)
        var state = start
        // The picker's ticker, whose ticks these are.
        flow.startTicker(every: WindowPicker.refreshInterval, &state)

        await state.inbox.post(.tick(state.tickToken))
        await state.inbox.post(.tick(state.tickToken))
        await state.inbox.post(.inputClosed)
        await Self.loop(flow, &state)

        await fake.waitForAttempted { !$0.isEmpty }
        #expect(fake.attempted == [.listRequest(1)])
        #expect(await state.sender.waitingCount == 0)
        flow.stopTicker(&state)
        await fake.close()
    }

    @Test("a refused list shows the message, then the list once granted")
    func refusalThenList() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = Rig.steps(over: fake, in: terminal)
        var state = start
        try await flow.enterWindowList(&state)

        await state.inbox.post(.server(.error(Self.refusal.keyed(.request(1)))))
        await state.inbox.post(.tick(state.tickToken))
        await state.inbox.post(.server(.listReply(2, Self.apps)))
        await state.inbox.post(.inputClosed)
        await Self.loop(flow, &state)

        var refused = WindowPicker()
        refused.refused(Self.refusal.message)
        let pages = [
            Rig.screen(WindowPicker()), Rig.screen(refused), Rig.screen(Rig.listing(Self.apps)),
        ]
        #expect(terminal.written == pages.map { Data($0.utf8) })
        #expect(pages[1].contains(Self.refusal.message))
        await fake.waitForSent { Rig.listRequests($0) == 2 }
        flow.stopTicker(&state)
    }

    @Test("quitting works while a list request waits", arguments: quitCases)
    func quitWhileListWaits(quit: QuitCase) async {
        // Hello and client info go out; the list request waits, as for an
        // app that has stopped reading.
        let rig = Rig(sending: .heldAfter(2))
        async let outcome = rig.run()
        await rig.open(quit.answer)

        rig.terminal.type(quit.keys)

        #expect(await outcome == ShowRig.quit)
        #expect(rig.writtenText.last == quit.leave)
        #expect(rig.terminal.restoreCount == 1)
        #expect(Rig.listRequests(rig.link.sent) == 0)
    }

    @Test("a resize redraws the picker")
    func resizeRedrawsPicker() async {
        let windows = (1...30).map { AppFixtures.window(UInt32($0), "Message \($0)") }
        let apps = [AppFixtures.app("Mail", windows: windows)]
        let short = TerminalWindowSize(rows: 3, columns: 80, pixelWidth: 800, pixelHeight: 60)
        let rig = Rig()
        async let outcome = rig.run()
        await rig.open()
        rig.link.push(.listReply(1, apps))
        await rig.terminal.waitForWrites(4)
        // End: the last row, Launch…, scrolled to.
        rig.terminal.type("\u{1B}[F")
        await rig.terminal.waitForWrites(5)

        rig.terminal.resize(to: .size(short))
        await rig.terminal.waitForWrites(6)
        rig.terminal.type("\u{3}")

        #expect(await outcome == ShowRig.quit)
        var picker = Rig.listing(apps)
        _ = picker.handle(.last, terminalRows: 24)
        let redraw = Rig.screen(picker, rows: 3)
        #expect(rig.writtenText.dropFirst(5).first == redraw)
        #expect(redraw.contains(WindowPicker.title))
        #expect(redraw.contains("> "))
        #expect(redraw.contains(WindowPicker.launchLabel))
    }

    @Test("a terminal too small for a pane at the start is an error")
    func tooSmallAtStart() async {
        let small = TerminalWindowSize(rows: 2, columns: 8, pixelWidth: 80, pixelHeight: 40)
        let rig = Rig(terminal: FakeTerminal(.size(small)))
        async let outcome = rig.run()

        await rig.terminal.waitForWrites(1)
        rig.terminal.type(ShowRig.ok)

        #expect(await outcome == ShowRig.failure(CLIFailure.terminalTooSmall.message))
        #expect(rig.writtenText == [ShowFlowEntryTests.probe])
        #expect(Rig.listRequests(rig.link.attempted) == 0)
        #expect(rig.terminal.restoreCount == 1)
    }

    @Test("without a terminal nothing is changed")
    func notATerminal() async {
        let rig = Rig(terminal: FakeTerminal(.notATerminal))

        let outcome = await rig.run()

        #expect(outcome == ShowRig.failure(CLIFailure.noTerminal.message))
        #expect(rig.terminal.rawModeCount == 0)
        #expect(rig.terminal.written.isEmpty)
        #expect(rig.link.closeCount == 1)
    }

    // Runs the loop over what the inbox holds, until an event ends it.
    static func loop(_ flow: ShowFlow, _ state: inout ShowState) async {
        do throws(ShowEnd) {
            try await flow.loop(&state)
        } catch {
            #expect(error == .ended)
        }
    }
}
