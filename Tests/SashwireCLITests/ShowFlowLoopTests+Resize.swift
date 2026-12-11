import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Loop = ShowFlowLoopTests

extension ShowFlowLoopTests {
    // The terminal changing size while a window is shown.
    @Suite("Show flow: resizing", .timeLimit(.minutes(1)))
    struct Resize {
        // 30 rows by 100 columns of 10 × 20-pixel cells.
        static let larger = FakeTerminal.Size.size(
            TerminalWindowSize(rows: 30, columns: 100, pixelWidth: 1000, pixelHeight: 600))

        // 2 rows by 8 columns: too small for a pane.
        static let tiny = FakeTerminal.Size.size(
            TerminalWindowSize(rows: 2, columns: 8, pixelWidth: 80, pixelHeight: 40))

        static let full = FakeTerminal.Size.size(ShowRig.fullSize)

        // The pane of `larger`.
        static let largerPane = PaneSize(windowID: 42, pixelWidth: 1000, pixelHeight: 580)

        // What a resize writes before anything else: every image deleted,
        // the screen cleared and the title row drawn `columns` wide.
        static func redraw(columns: Int) -> Data {
            let text =
                KittyGraphics.deleteAll + TerminalControl.clearScreen
                + TerminalControl.titleRow(ShowRig.title, columns: columns)
            return Data(text.utf8)
        }

        // The `.resize` messages among `messages`.
        static func resizes(_ messages: [Message]) -> [PaneSize] {
            messages.compactMap { message in
                guard case .resize(let pane) = message else {
                    return nil
                }

                return pane
            }
        }

        @Test("a resize redraws the title row and tells the app the new pane size")
        func resizeRedrawsAndTellsApp() async {
            let rig = ShowRig()
            async let outcome = rig.run()
            await rig.answerProbe()

            rig.terminal.resize(to: Self.larger)
            await rig.link.waitForSent { $0.contains(.resize(Self.largerPane)) }
            rig.terminal.type(ShowRig.quitKeys(.legacy))

            #expect(await outcome == ShowRig.quit)
            #expect(rig.terminal.written.dropFirst(3).first == Self.redraw(columns: 100))
            #expect(Self.resizes(rig.link.sent) == [Self.largerPane])
        }

        @Test(
            "after a resize the last frame is drawn again, whole, where it now fits"
        )
        func resizeRedrawsLastFrame() async throws {
            let rig = ShowRig()
            async let outcome = rig.run()
            await rig.answerProbe()
            rig.link.push(.frame(Loop.frame(1)))
            await rig.terminal.waitForWrites(4)

            rig.terminal.resize(to: Self.larger)
            await rig.terminal.waitForWrites(6)
            rig.link.push(.frame(Loop.frame(2)))
            await rig.terminal.waitForWrites(7)
            rig.terminal.type(ShowRig.quitKeys(.legacy))

            #expect(await outcome == ShowRig.quit)
            let terminal = TerminalSize(columns: 100, rows: 30, cellWidth: 10, cellHeight: 20)
            let placement = try #require(
                ShowGeometry.placement(frameWidth: 16, frameHeight: 10, in: .onePane(in: terminal)))
            let expected = [
                try Loop.drawing(Loop.frame(1)), Self.redraw(columns: 100),
                try Loop.drawing(Loop.frame(1), at: placement),
                try Loop.drawing(Loop.frame(2), at: placement, since: Loop.frame(1)),
            ]
            #expect(Array(rig.terminal.written.dropFirst(3).prefix(4)) == expected)
        }

        @Test("a pane too small to use pauses drawing and tells the app nothing")
        func resizeToUnusableSendsNothing() async throws {
            let rig = ShowRig()
            async let outcome = rig.run()
            await rig.answerProbe()

            rig.terminal.resize(to: Self.tiny)
            await rig.terminal.waitForWrites(4)
            rig.link.push(.frame(Loop.frame(1)))
            await rig.waitForReplies(1)
            rig.terminal.resize(to: Self.full)
            await rig.terminal.waitForWrites(6)
            await rig.link.waitForSent { Self.resizes($0) == [ShowRig.pane] }
            rig.terminal.type(ShowRig.quitKeys(.legacy))

            #expect(await outcome == ShowRig.quit)
            let expected = [
                Self.redraw(columns: 8), Self.redraw(columns: 80), try Loop.drawing(Loop.frame(1)),
            ]
            #expect(Array(rig.terminal.written.dropFirst(3).prefix(3)) == expected)
            #expect(Self.resizes(rig.link.sent) == [ShowRig.pane])
        }

        @Test("growing back from too small draws the last frame again")
        func growBackRedrawsLastFrame() async throws {
            let rig = ShowRig()
            async let outcome = rig.run()
            await rig.answerProbe()
            rig.link.push(.frame(Loop.frame(1)))
            await rig.terminal.waitForWrites(4)

            rig.terminal.resize(to: Self.tiny)
            await rig.terminal.waitForWrites(5)
            rig.terminal.resize(to: Self.full)
            await rig.terminal.waitForWrites(7)
            await rig.link.waitForSent { Self.resizes($0) == [ShowRig.pane] }
            rig.terminal.type(ShowRig.quitKeys(.legacy))

            #expect(await outcome == ShowRig.quit)
            let expected = [
                Self.redraw(columns: 8), Self.redraw(columns: 80),
                try Loop.drawing(Loop.frame(1)),
            ]
            #expect(Array(rig.terminal.written.dropFirst(4).prefix(3)) == expected)
            #expect(Self.resizes(rig.link.sent) == [ShowRig.pane])
        }

        @Test("resizes that don't change the size do nothing")
        func resizeStormSendsOnlyChanges() async {
            let rig = ShowRig()
            async let outcome = rig.run()
            await rig.answerProbe()

            // Each resize is read when it is handled, so the only fixed
            // point is that the size changes twice.
            rig.terminal.raise(.resize)
            rig.terminal.resize(to: Self.larger)
            await rig.link.waitForSent { $0.contains(.resize(Self.largerPane)) }
            rig.terminal.raise(.resize)
            rig.terminal.resize(to: Self.full)
            await rig.link.waitForSent { Self.resizes($0).count == 2 }
            rig.terminal.type(ShowRig.quitKeys(.legacy))

            #expect(await outcome == ShowRig.quit)
            #expect(Self.resizes(rig.link.sent) == [Self.largerPane, ShowRig.pane])
            let redraws = [Self.redraw(columns: 100), Self.redraw(columns: 80)]
            #expect(Array(rig.terminal.written.dropFirst(3)) == redraws + [Loop.leave])
        }

        @Test("an app that stopped reading holds up neither the show nor quitting")
        func stalledAppStillQuits() async {
            let rig = ShowRig(sending: .heldAfter(ShowRig.openingSends))
            async let outcome = rig.run()
            await rig.answerProbe()

            rig.terminal.resize(to: Self.larger)
            await rig.link.waitForAttempted { $0.contains(.resize(Self.largerPane)) }
            rig.terminal.resize(to: Self.full)
            await rig.terminal.waitForWrites(5)
            rig.terminal.type(ShowRig.quitKeys(.legacy))

            #expect(await outcome == ShowRig.quit)
            #expect(rig.terminal.restoreCount == 1)
            #expect(rig.link.closeCount == 1)
            // The hide would wait behind the stuck send; closing ends the
            // session instead.
            #expect(rig.link.attempted.last == .resize(Self.largerPane))
        }

        @Test("a terminal whose size can't be read after a resize is lost")
        func resizeLosesTerminal() async {
            let rig = ShowRig()
            async let outcome = rig.run()
            await rig.answerProbe()

            rig.terminal.resize(to: .notATerminal)

            #expect(await outcome == ShowRig.failure("lost the terminal."))
            #expect(rig.terminal.restoreCount == 1)
        }

        @Test("a terminal that stops reporting pixels keeps the cell size it had")
        func resizeKeepsKnownCellSize() async {
            let rig = ShowRig()
            async let outcome = rig.run()
            await rig.answerProbe()

            let noPixels = TerminalWindowSize(rows: 30, columns: 100, pixelWidth: 0, pixelHeight: 0)
            rig.terminal.resize(to: .size(noPixels))
            await rig.link.waitForSent { $0.contains(.resize(Self.largerPane)) }
            rig.terminal.type(ShowRig.quitKeys(.legacy))

            #expect(await outcome == ShowRig.quit)
        }
    }
}
