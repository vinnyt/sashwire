import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore
@testable import SashwireCLI

// Setup at the Mac unfinished, as in `EndToEndTests`: the CLI against an
// `AppSession` over a real socket pair. The session refuses with
// `SessionReplies.setupNeeded`, and every `sashwire` command says so.
@Suite("End to end: setup unfinished", .timeLimit(.minutes(1)))
struct SetupEndToEndTests {
    typealias Rig = EndToEndRig
    typealias Picker = PickerEndToEndTests

    // What a one-shot command ends with when the app refuses for setup.
    static let refused = CLIOutcome(
        exitCode: .failure, standardOutput: "",
        standardError: "sashwire: " + SessionReplies.setupNeeded.message + "\n")

    // The picker a setup refusal opens over a `sashwire show` run: the
    // app's message in the header, nothing listed yet, Esc quitting.
    static var picker: WindowPicker {
        var picker = WindowPicker()
        picker.note(PickerNotice(text: SessionReplies.setupNeeded.message))
        return picker
    }

    // The picker once the app refused its list for setup: the message in
    // place of the rows, and none in the header.
    static var refusedPicker: WindowPicker {
        var picker = WindowPicker()
        picker.refused(SessionReplies.setupNeeded.message)
        return picker
    }

    // The text a person sees on `page`, a write of the terminal: its
    // escape sequences gone and each run of spaces one space, so wrapped
    // rows read as one text.
    static func visible(_ page: Data?) -> String {
        let text = page.flatMap { String(bytes: $0, encoding: .utf8) } ?? ""
        return text.replacing(#/\x1B\[[0-9;?]*[A-Za-z]/#, with: "").replacing(#/ +/#, with: " ")
    }

    // The setup message names the menu item, which is always there: no
    // terminal width the picker draws in may cut it off.
    @Test(
        "before setup, sashwire shows the whole setup message, menu item included",
        arguments: [80, 40])
    func pickerShowsWholeMessage(columns: Int) async {
        let size = TerminalWindowSize(
            rows: 24, columns: columns, pixelWidth: columns * 10, pixelHeight: 480)
        let rig = Rig(terminal: FakeTerminal(.size(size)))
        rig.permissions.set(.accessibility, .denied)
        async let outcome = rig.run([])
        await rig.terminal.waitForWrites(1)
        rig.terminal.type(Rig.ok)
        // The probe, entering the session, the first page, the refusal's.
        await rig.terminal.waitForWrites(4)
        rig.terminal.type("\u{3}")

        let result = await outcome
        await rig.transport.finish()
        #expect(result == Picker.quit)
        let refusedPage = rig.terminal.written.dropFirst(3).first
        #expect(Self.visible(refusedPage).contains(SessionReplies.setupNeeded.message))
        #expect(Self.visible(refusedPage).contains(MenuText.setUpTitle))
    }

    @Test(
        "with setup unfinished, sashwire list, launch and show print the setup message and exit 1",
        arguments: [["list"], ["launch", "Notes"], ["show", "Safari"]], PermissionKind.allCases)
    func oneShotsRefused(arguments: [String], missing: PermissionKind) async {
        let rig = Rig(
            windows: [Rig.safari, Picker.notesWindow], bundles: [Picker.notesBundle],
            launcher: FakeLauncher(.started(pid: 77)))
        rig.permissions.set(missing, .denied)

        let outcome = await rig.run(arguments)
        await rig.transport.finish()

        #expect(outcome == Self.refused)
        #expect(rig.launcher.opened.isEmpty)
        #expect(rig.capture.started.isEmpty)
        // `show` stops before the terminal is touched.
        #expect(rig.terminal.calls.isEmpty)
    }

    // Accessibility goes while a window is shown and nobody types: the
    // hint's list, a hint interval on, is refused. The picker's ticker
    // and the probe's timeout, both 2 s, never end; every other sleep
    // waits for `advance()`.
    @Test("a shown window gives way to the picker with the setup message within a hint interval")
    func hintRefused() async throws {
        let sleeper = FakeSleeper(.stepped, holding: WindowPicker.refreshInterval)
        let rig = Rig(terminal: FakeTerminal(.size(Rig.fullSize)))
        async let outcome = rig.run(["show", "Safari"], sleeper: sleeper)
        let start = try await rig.startShowing(answer: Picker.kittyOK)
        start.sink.deliver(Rig.frame)
        await rig.terminal.waitForWrites(Rig.openingWrites + 1)

        rig.permissions.set(.accessibility, .denied)
        // The hint's ticker, the only sleep to park.
        await sleeper.waitForParks(1)
        sleeper.advance()
        // The images deleted, the picker's page, the refusal of its list.
        await rig.terminal.waitForWrites(Rig.openingWrites + 4)
        rig.terminal.type(Picker.kittyEscape)
        // Ends the run if Esc doesn't.
        rig.terminal.endInput()

        let result = await outcome
        await rig.transport.finish()
        #expect(result == Picker.quit)
        let pages = [
            FrameDrawing.deleteImages, Picker.screen(Self.picker),
            Picker.screen(Self.refusedPicker),
        ]
        #expect(
            Array(rig.terminal.written.dropFirst(Rig.openingWrites))
                == [try Picker.drawing] + pages.map { Data($0.utf8) }
                + [Data(Picker.leaveKitty.utf8)])
        // The header's notice is cut at 80 columns; once the list is
        // refused, the rows hold the whole message.
        let refusedPage = rig.terminal.written.dropFirst(Rig.openingWrites + 3).first
        #expect(Self.visible(refusedPage).contains(SessionReplies.setupNeeded.message))
        #expect(rig.terminal.restoreCount == 1)
        #expect(start.stream.stopCount == 1)
        #expect(await rig.registry.current().isEmpty)
    }

    // Accessibility goes while a window is shown, and a key is typed: the
    // app stops the share and refuses. Once Accessibility is back, the
    // picker's next tick lists the windows. The hint's ticker never ticks;
    // every other sleep waits for `advance()`.
    @Test("input once setup is unfinished brings the picker, which lists once setup is done")
    func inputRefusedThenListed() async throws {
        let sleeper = FakeSleeper(.stepped, holding: ShownWindow.hintInterval)
        let rig = Rig(terminal: FakeTerminal(.size(Rig.fullSize)))
        async let outcome = rig.run(["show", "Safari"], sleeper: sleeper)
        let start = try await rig.startShowing(answer: Picker.kittyOK)
        start.sink.deliver(Rig.frame)
        await rig.terminal.waitForWrites(Rig.openingWrites + 1)

        rig.permissions.set(.accessibility, .denied)
        // a, as a Kitty key event.
        rig.terminal.type("\u{1B}[97;;97u")
        // The status question the key brings, the images deleted, the
        // picker's page, the refusal of its list.
        await rig.terminal.waitForWrites(Rig.openingWrites + 5)
        rig.permissions.set(.accessibility, .granted)
        sleeper.advance()
        await rig.terminal.waitForWrites(Rig.openingWrites + 6)
        rig.terminal.type(Picker.kittyEscape)
        // Ends the run if Esc doesn't.
        rig.terminal.endInput()

        let result = await outcome
        await rig.transport.finish()
        #expect(result == Picker.quit)
        // The setup notice ends at each list answer: refused, then listed.
        var listed = WindowPicker()
        listed.listed([Picker.safari])
        let pages = [
            FrameDrawing.deleteImages, Picker.screen(Self.picker),
            Picker.screen(Self.refusedPicker), Picker.screen(listed),
        ]
        #expect(
            Array(rig.terminal.written.dropFirst(Rig.openingWrites))
                == [try Picker.drawing, Data(TerminalControl.statusQuery.utf8)]
                + pages.map { Data($0.utf8) } + [Data(Picker.leaveKitty.utf8)])
        #expect(rig.terminal.restoreCount == 1)
        #expect(rig.poster.posted.isEmpty)
        #expect(start.stream.stopCount == 1)
        #expect(await rig.registry.current().isEmpty)
    }
}
