import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

extension ShowFlowInputTests {
    // Input right behind a paste's end (CAS-99), through the show's own
    // reads and idle flushes. Each read is stamped with when it arrived,
    // as the loop stamps it, and the parser is flushed once its wait is
    // over, as the idle timer does. Window 42 is shown, a frame drawn and
    // mapped; Kitty keys unless a test says otherwise.
    @Suite("Show flow: input right after a paste", .timeLimit(.minutes(1)))
    struct AfterPaste {
        // A paste whose text holds the end marker: it ends after `x`, and
        // what follows is read as input.
        static let endedEarly = "\u{1B}[200~x\u{1B}[201~"

        // What typing the paste's `x` sends.
        static let pastedX = ShowFlowInputTests.stroke(0x07, "x")

        // Cmd-Q as a Kitty key, and what sending it sends.
        static let commandQ = "\u{1B}[113;9u"
        static let commandQDown = InputEvent.key(
            KeyEvent(windowID: 42, keyCode: 0x0C, text: "", modifiers: .command, phase: .down))

        // A left click at terminal pixel (400, 250), and what sending it
        // sends.
        static let click = "\u{1B}[<0;400;250M"
        static let clickDown = InputEvent.mouse(
            MouseEvent(
                windowID: 42, x: 8, y: 5, button: .left, action: .down, scrollX: 0, scrollY: 0,
                modifiers: []))

        @Test("Cmd-Q in the read that ends a paste isn't sent")
        func commandInSameRead() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let (flow, start) = try await Self.showing(over: fake)
            var state = start

            try await Self.read(Self.endedEarly + Self.commandQ, at: 0, flow, &state)

            #expect(await Self.inputs(fake, state) == Self.pastedX)
        }

        @Test(
            "Cmd-Q in a read 5 ms after the one that ends a paste isn't sent",
            arguments: [
                (endedEarly, commandQ),
                (endedEarly + "\u{1B}[113;", "9u"),
            ]
        )
        func commandInLaterRead(first: String, second: String) async throws {
            let fake = FakeLink([], then: .staysOpen)
            let (flow, start) = try await Self.showing(over: fake)
            var state = start

            try await Self.read(first, at: 0, flow, &state)
            try await Self.read(second, at: 5, flow, &state)

            #expect(await Self.inputs(fake, state) == Self.pastedX)
        }

        @Test(
            "prefix q right after a paste's end doesn't quit; the q is typed",
            arguments: [
                (ShowRig.kitty, pastedX + [.key(Self.down(0x0C, "q"))]),
                (ShowRig.legacy, pastedX + ShowFlowInputTests.stroke(0x0C, "q")),
            ]
        )
        func prefixDropped(modes: InputModes, sent: [InputEvent]) async throws {
            let fake = FakeLink([], then: .staysOpen)
            let (flow, start) = try await Self.showing(over: fake, modes: modes)
            var state = start

            let quitKeys = Rig.quitKeys(modes.keyboard)
            try await Self.read(Self.endedEarly + quitKeys, at: 0, flow, &state)

            #expect(await Self.inputs(fake, state) == sent)
        }

        // A paste can pad its rest with bytes the parser makes no input
        // of, an OSC string here, to push a key past the window: reads
        // still coming keep the guard up.
        @Test("Cmd-Q behind a paste's end padded past the window isn't sent")
        func paddedRest() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let (flow, start) = try await Self.showing(over: fake)
            var state = start
            let pad = String(repeating: "A", count: 1_000)

            try await Self.read(Self.endedEarly + "\u{1B}]0;" + pad, at: 0, flow, &state)
            for time in stride(from: 15, through: 75, by: 15) {
                try await Self.read(pad, at: time, flow, &state)
            }
            try await Self.read("\u{7}" + Self.commandQ, at: 90, flow, &state)

            #expect(await Self.inputs(fake, state) == Self.pastedX)
            state.idleTimer?.cancel()
        }

        @Test("a click right after a paste's end isn't sent")
        func clickDropped() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let (flow, start) = try await Self.showing(over: fake)
            var state = start

            try await Self.read(Self.endedEarly + Self.click, at: 0, flow, &state)

            #expect(await Self.inputs(fake, state) == Self.pastedX)
        }

        // A paste types Return and Tab into the window anyway.
        @Test("text, Return and Tab right after a paste's end are typed")
        func typableSent() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let (flow, start) = try await Self.showing(over: fake)
            var state = start

            // a, Return and Tab, each pressed and released.
            let keys = "\u{1B}[97;;97u\u{1B}[97;1:3u\u{1B}[13u\u{1B}[13;1:3u\u{1B}[9u\u{1B}[9;1:3u"
            try await Self.read(Self.endedEarly + keys, at: 0, flow, &state)

            let typed = [(0x00, "a"), (0x24, ""), (0x30, "")].flatMap {
                ShowFlowInputTests.stroke($0, $1)
            }
            #expect(await Self.inputs(fake, state) == Self.pastedX + typed)
        }

        // After Cmd-V, Kitty keys report V's release, with Command, then
        // Command's: each keeps the guard up, so a Return pressed soon
        // after still lands in it, and must be typed.
        @Test("Return pressed soon after your own key releases behind a paste is typed")
        func ownReleases() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let (flow, start) = try await Self.showing(over: fake)
            var state = start

            try await Self.read(Self.endedEarly, at: 0, flow, &state)
            try await Self.read("\u{1B}[118;9:3u", at: 40, flow, &state)
            try await Self.read("\u{1B}[57444;1:3u", at: 85, flow, &state)
            try await Self.read("\u{1B}[13u\u{1B}[13;1:3u", at: 120, flow, &state)

            let typed = ShowFlowInputTests.stroke(0x24, "")
            #expect(await Self.inputs(fake, state) == Self.pastedX + typed)
        }

        @Test(
            "Cmd-Q or a click once the window is over is sent",
            arguments: [(commandQ, commandQDown), (click, clickDown)]
        )
        func afterWindow(text: String, sent: InputEvent) async throws {
            let fake = FakeLink([], then: .staysOpen)
            let (flow, start) = try await Self.showing(over: fake)
            var state = start

            try await Self.read(Self.endedEarly, at: 0, flow, &state)
            try await Self.read(text, at: 50, flow, &state)

            #expect(await Self.inputs(fake, state) == Self.pastedX + [sent])
        }

        @Test("a paste that starts right after a paste's end is typed")
        func pasteInWindow() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let (flow, start) = try await Self.showing(over: fake)
            var state = start

            try await Self.read(Self.endedEarly, at: 0, flow, &state)
            try await Self.read("\u{1B}[200~y\u{1B}[201~", at: 5, flow, &state)

            let typed = Self.pastedX + ShowFlowInputTests.stroke(0x10, "y")
            #expect(await Self.inputs(fake, state) == typed)
        }

        // A lone ESC is Escape only once the idle timer flushes the parser,
        // 50 ms after it arrived: past the window, but it came with it.
        // Legacy keys, where a timed-out ESC is sent.
        @Test(
            "an ESC that arrives right after a paste's end isn't sent when the flush ends it",
            arguments: [(0, pastedX), (50, pastedX + ShowFlowInputTests.stroke(0x35))]
        )
        func escapeFlushed(milliseconds: Int, sent: [InputEvent]) async throws {
            let fake = FakeLink([], then: .staysOpen)
            let (flow, start) = try await Self.showing(over: fake, modes: ShowRig.legacy)
            var state = start

            try await Self.read(Self.endedEarly, at: 0, flow, &state)
            try await Self.read("\u{1B}", at: milliseconds, flow, &state)
            state.idleTimer?.cancel()
            state.eventPostedAt = .milliseconds(milliseconds) + TerminalInputParser.sequenceTimeout
            try await flow.handleIdle(state.idleToken, &state)

            #expect(await Self.inputs(fake, state) == sent)
        }

        // The whole loop, with the inbox stamping each read: the paste's
        // read at 0, the quit keys once the window is over.
        @Test("in a running show, Cmd-Q behind a paste's end isn't sent; later keys are")
        func runningShow() async {
            let rig = Rig()
            async let outcome = rig.run()
            await rig.showFrame()

            rig.terminal.type(Self.endedEarly + Self.commandQ)
            await rig.waitForInputs(2)
            rig.stopwatch.advance(by: PasteGuard.window)
            rig.terminal.type(Rig.quitKeys(.kitty))

            #expect(await outcome == Rig.quit)
            #expect(rig.inputsSent == Self.pastedX)
        }

        // A show of window 42 in `modes`, its frame drawn and mapped, over
        // `fake`.
        static func showing(
            over fake: FakeLink, modes: InputModes = ShowRig.kitty
        ) async throws -> (ShowFlow, ShowState) {
            let (flow, start) = Rig.steps(over: fake)
            var state = await HelpTests.showing(start, modes: modes)
            state.shown?.pointer = try ForwarderRig.geometry()
            return (flow, state)
        }

        // Reads `text` as the loop does a read that arrived `milliseconds`
        // into the show.
        static func read(
            _ text: String, at milliseconds: Int, _ flow: ShowFlow, _ state: inout ShowState
        ) async throws(ShowEnd) {
            state.eventPostedAt = .milliseconds(milliseconds)
            try await flow.read(Data(text.utf8), &state)
        }

        // The input events sent to the app so far.
        static func inputs(_ fake: FakeLink, _ state: ShowState) async -> [InputEvent] {
            Rig.inputs(await LaunchListFlowTests.sent(fake, state))
        }

        // Key `keyCode` going down with `text`, for window 42.
        static func down(_ keyCode: UInt16, _ text: String) -> KeyEvent {
            KeyEvent(windowID: 42, keyCode: keyCode, text: text, modifiers: [], phase: .down)
        }
    }
}
