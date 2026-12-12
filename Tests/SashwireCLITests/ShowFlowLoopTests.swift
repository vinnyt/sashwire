import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

@Suite("Show flow: frames", .timeLimit(.minutes(1)))
struct ShowFlowLoopTests {
    typealias Rig = ShowRig

    // Where a 16 × 10 frame is drawn in the 24 × 80 terminal.
    static let fullPlacement = Placement(column: 3, row: 1, columns: 74, rows: 23)

    // A 16 × 10 frame of `windowID` whose every byte is `fill`, so frames
    // with different fills draw differently.
    static func frame(_ fill: UInt8, windowID: UInt32 = 42) -> Frame {
        Frame(
            windowID: windowID, sequence: UInt64(fill), width: 16, height: 10, bytesPerRow: 64,
            dirtyRects: [], pixels: Data(repeating: fill, count: 640))
    }

    // The bytes that draw `frame` at `placement`: whole, or with `last`
    // drawn there before, the tiles that changed since.
    static func drawing(
        _ frame: Frame, at placement: Placement = fullPlacement, since last: Frame? = nil
    ) throws -> Data {
        guard let last else {
            return try #require(
                FrameDrawing.whole(frame, at: placement, band: .lowest, clearing: .all))
        }

        let tiles = TileGrid.tiles(
            frameWidth: Int(frame.width), frameHeight: Int(frame.height), placement: placement)
        return try #require(
            FrameDrawing.tiles(
                TileDiff.changed(tiles, in: frame, since: last), of: frame, band: .lowest))
    }

    // The session's opening writes, as `FakeTerminal.written` holds them.
    static var sessionWrites: [Data] {
        ShowFlowEntryTests.sessionWrites.map { Data($0.utf8) }
    }

    static let leave = Data(Rig.leave.utf8)

    @Test("a frame is drawn letterboxed in the content, under the title row")
    func drawsFrames() async throws {
        let rig = Rig()
        async let outcome = rig.run()
        await rig.answerProbe()

        rig.link.push(.frame(Self.frame(1)))
        await rig.terminal.waitForWrites(4)
        rig.terminal.type(Rig.quitKeys(.legacy))

        #expect(await outcome == Rig.quit)
        #expect(
            rig.terminal.written == Self.sessionWrites + [
                try Self.drawing(Self.frame(1)), Self.leave,
            ])
    }

    @Test("a frame that can't be drawn is skipped and the show goes on")
    func unplaceableFrameSkipped() async throws {
        let rig = Rig()
        async let outcome = rig.run()
        await rig.answerProbe()
        let broken = Frame(
            windowID: 42, sequence: 1, width: 16, height: 10, bytesPerRow: 3, dirtyRects: [],
            pixels: Data(count: 30))

        rig.link.push(.frame(broken))
        await rig.waitForReplies(1)
        rig.link.push(.frame(Self.frame(2)))
        await rig.terminal.waitForWrites(4)
        rig.terminal.type(Rig.quitKeys(.legacy))

        #expect(await outcome == Rig.quit)
        #expect(
            rig.terminal.written == Self.sessionWrites + [
                try Self.drawing(Self.frame(2)), Self.leave,
            ])
    }

    @Test("frames that arrive while one is drawn are dropped for the latest")
    func latestFrameWins() async throws {
        let rig = Rig(terminal: FakeTerminal(.size(Rig.fullSize), writing: .heldAfter(3)))
        async let outcome = rig.run()
        await rig.answerProbe()

        rig.link.push(.frame(Self.frame(1)))
        await rig.terminal.waitForWriteAttempts(4)
        rig.link.push(.frame(Self.frame(2)))
        rig.link.push(.frame(Self.frame(3)))
        await rig.waitForReplies(3)
        rig.terminal.releaseWrites()
        await rig.terminal.waitForWrites(5)
        rig.terminal.type(Rig.quitKeys(.legacy))

        #expect(await outcome == Rig.quit)
        let frames = [
            try Self.drawing(Self.frame(1)),
            try Self.drawing(Self.frame(3), since: Self.frame(1)),
        ]
        #expect(rig.terminal.written == Self.sessionWrites + frames + [Self.leave])
    }

    @Test("the first frame is drawn whole; later ones replace the tiles that changed")
    func replacesTiles() async throws {
        let rig = Rig()
        async let outcome = rig.run()
        await rig.answerProbe()

        for (index, fill) in [UInt8(1), 2, 3].enumerated() {
            rig.link.push(.frame(Self.frame(fill)))
            await rig.terminal.waitForWrites(4 + index)
        }
        rig.terminal.type(Rig.quitKeys(.legacy))

        #expect(await outcome == Rig.quit)
        let frames = [
            try Self.drawing(Self.frame(1)),
            try Self.drawing(Self.frame(2), since: Self.frame(1)),
            try Self.drawing(Self.frame(3), since: Self.frame(2)),
        ]
        #expect(rig.terminal.written == Self.sessionWrites + frames + [Self.leave])
        let drawn = rig.writtenText.dropFirst(3).prefix(3)
        #expect(drawn.map { $0.contains(KittyGraphics.deleteAll) } == [true, false, false])
    }

    @Test("a frame of another window is dropped before it can replace the window's own")
    func otherWindowFrameDropped() async throws {
        let rig = Rig(terminal: FakeTerminal(.size(Rig.fullSize), writing: .heldAfter(3)))
        async let outcome = rig.run()
        await rig.answerProbe()

        rig.link.push(.frame(Self.frame(1)))
        await rig.terminal.waitForWriteAttempts(4)
        rig.link.push(.frame(Self.frame(2)))
        rig.link.push(.frame(Self.frame(3, windowID: 7)))
        await rig.waitForReplies(3)
        rig.terminal.releaseWrites()
        await rig.terminal.waitForWrites(5)
        rig.terminal.type(Rig.quitKeys(.legacy))

        #expect(await outcome == Rig.quit)
        let frames = [
            try Self.drawing(Self.frame(1)),
            try Self.drawing(Self.frame(2), since: Self.frame(1)),
        ]
        #expect(rig.terminal.written == Self.sessionWrites + frames + [Self.leave])
    }

    @Test("the terminal's replies are read, never sent to the window")
    func repliesNotForwarded() async throws {
        let rig = Rig()
        async let outcome = rig.run()
        await rig.answerProbe()
        rig.link.push(.frame(Self.frame(1)))
        await rig.terminal.waitForWrites(4)

        rig.terminal.type("\u{1B}_Gi=1;OK\u{1B}\\\u{1B}[?62c")
        // Sent in order, so anything the replies sent would come first.
        rig.terminal.type("x")
        await rig.waitForInputs(2)
        rig.terminal.type(Rig.quitKeys(.legacy))

        #expect(await outcome == Rig.quit)
        #expect(rig.inputsSent == ShowFlowInputTests.stroke(0x07, "x"))
        #expect(
            rig.terminal.written == Self.sessionWrites + [
                try Self.drawing(Self.frame(1)), Data(TerminalControl.statusQuery.utf8), Self.leave,
            ])
    }

    @Test("a timeout that fires after the probe was answered is ignored")
    func lateTimeoutIgnored() async throws {
        let timeout = Gate(.held, onCancel: .keepsWaiting)
        let rig = Rig(sleeper: Rig.sleeper(.held(timeout)))
        async let outcome = rig.run()
        await rig.answerProbe()

        timeout.release()
        rig.link.push(.frame(Self.frame(1)))
        await rig.terminal.waitForWrites(4)
        rig.terminal.type(Rig.quitKeys(.legacy))

        #expect(await outcome == Rig.quit)
        #expect(
            rig.terminal.written == Self.sessionWrites + [
                try Self.drawing(Self.frame(1)), Self.leave,
            ])
    }

    @Test("messages from the app other than frames and errors are ignored")
    func otherServerMessagesIgnored() async throws {
        let rig = Rig()
        async let outcome = rig.run()
        await rig.answerProbe()
        let status = Status(
            remoteViewing: .allowed, screenRecording: .granted, accessibility: .granted)

        rig.link.push(.status(status))
        rig.link.push(.listReply(1, []))
        rig.link.push(.frame(Self.frame(1)))
        await rig.terminal.waitForWrites(4)
        rig.terminal.type(Rig.quitKeys(.legacy))

        #expect(await outcome == Rig.quit)
        #expect(
            rig.terminal.written == Self.sessionWrites + [
                try Self.drawing(Self.frame(1)), Self.leave,
            ])
    }

    @Test(
        "a terminate signal during a stuck write closes the link at once, and the write completes")
    func terminateDuringStuckWrite() async throws {
        let rig = Rig(terminal: FakeTerminal(.size(Rig.fullSize), writing: .heldAfter(3)))
        async let outcome = rig.run()
        await rig.answerProbe()
        rig.link.push(.frame(Self.frame(1)))
        await rig.terminal.waitForWriteAttempts(4)

        rig.terminal.raise(.terminate)
        await rig.link.waitForClose()
        let writtenWhileStuck = rig.terminal.written.count
        rig.terminal.releaseWrites()

        #expect(await outcome == Rig.failure(""))
        #expect(writtenWhileStuck == 3)
        #expect(
            rig.terminal.written == Self.sessionWrites + [
                try Self.drawing(Self.frame(1)), Self.leave,
            ])
        #expect(rig.link.closeCount == 1)
        #expect(!rig.link.attempted.contains(.hide(windowID: 42)))
    }

    @Test("a frame that can't be written means the terminal is lost; it is restored once")
    func writeFailureOnFrame() async {
        let rig = Rig(terminal: FakeTerminal(.size(Rig.fullSize), writing: .failsAfter(3)))
        async let outcome = rig.run()
        await rig.answerProbe()

        rig.link.push(.frame(Self.frame(1)))

        #expect(await outcome == Rig.failure("lost the terminal."))
        #expect(rig.terminal.restoreCount == 1)
        #expect(rig.link.sent.last == .hide(windowID: 42))
        #expect(rig.link.closeCount == 1)
        #expect(!rig.sleeper.recorded.contains(ShowFlow.drainTimeout))
    }
}
