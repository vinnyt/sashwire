import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Loop = ShowFlowLoopTests

// Driven a step at a time: each frame is posted, the loop runs until it
// waits, and the frame's write is waited for, so no frame replaces
// another in the inbox before it is drawn.
@Suite("Show flow tiles")
struct ShowFlowTileTests {
    // A window shown before its first frame, in `terminal`.
    private static func showing(in terminal: FakeTerminal) async -> (ShowFlow, ShowState) {
        let (flow, start) = PickerRig.steps(in: terminal)
        return (flow, await HelpTests.showing(start, frame: nil))
    }

    // A terminal of `ShowRig.fullSize`.
    private static func terminal() -> FakeTerminal {
        FakeTerminal(.size(ShowRig.fullSize))
    }

    // Hands `frames` to the show one at a time.
    private static func show(_ frames: [Frame], _ flow: ShowFlow, _ state: inout ShowState) async {
        for frame in frames {
            await state.inbox.post(.frame(frame))
            await HelpTests.loopUntilIdle(flow, &state)
            await flow.output.idle()
        }
    }

    // `Loop.frame(1)` with the pixel at `x`, `y` changed.
    private static func frame(changingPixelAt x: Int, _ y: Int) -> Frame {
        let frame = Loop.frame(1)
        var pixels = frame.pixels
        pixels[pixels.startIndex + y * Int(frame.bytesPerRow) + x * Frame.bytesPerPixel] = 0x99
        return Frame(
            windowID: frame.windowID, sequence: 2, width: frame.width, height: frame.height,
            bytesPerRow: frame.bytesPerRow, dirtyRects: [], pixels: pixels)
    }

    @Test("a frame the same as the last one drawn writes nothing")
    func sameFrame() async throws {
        let terminal = Self.terminal()
        let (flow, start) = await Self.showing(in: terminal)
        var state = start
        let again = Loop.frame(1)

        await Self.show([Loop.frame(1), again, Loop.frame(2)], flow, &state)

        #expect(
            terminal.written == [
                try Loop.drawing(Loop.frame(1)), try Loop.drawing(Loop.frame(2), since: again),
            ])
    }

    @Test("one changed pixel sends only its tile, at its cells")
    func onePixel() async throws {
        let terminal = Self.terminal()
        let (flow, start) = await Self.showing(in: terminal)
        var state = start
        let changed = Self.frame(changingPixelAt: 9, 5)
        let tile = try #require(
            TileGrid.tiles(frameWidth: 16, frameHeight: 10, placement: Loop.fullPlacement).first {
                (($0.x)..<($0.x + $0.width)).contains(9)
                    && (($0.y)..<($0.y + $0.height)).contains(5)
            })

        await Self.show([Loop.frame(1), changed], flow, &state)

        #expect(terminal.written.count == 2)
        #expect(terminal.written.last == FrameDrawing.tiles([tile], of: changed, band: .lowest))
        let text = String(bytes: terminal.written.last ?? Data(), encoding: .utf8) ?? ""
        #expect(text.components(separatedBy: "a=T").count == 2)
    }

    // The Mac's window changed shape, so the frame is letterboxed
    // elsewhere and the old tiles' cells may lie outside it.
    @Test("a frame placed elsewhere is drawn whole, deleting the old tiles")
    func placedElsewhere() async throws {
        let terminal = Self.terminal()
        let (flow, start) = await Self.showing(in: terminal)
        var state = start
        let wide = Frame(
            windowID: 42, sequence: 2, width: 32, height: 10, bytesPerRow: 128, dirtyRects: [],
            pixels: Data(repeating: 1, count: 1280))
        let placement = try #require(
            ShowGeometry.placement(
                frameWidth: 32, frameHeight: 10, in: .onePane(in: state.terminal)))

        await Self.show([Loop.frame(1), wide], flow, &state)

        #expect(placement != Loop.fullPlacement)
        #expect(terminal.written.last == (try Loop.drawing(wide, at: placement)))
    }

    @Test("a frame of another size in the same place is drawn whole")
    func otherSize() async throws {
        let terminal = Self.terminal()
        let (flow, start) = await Self.showing(in: terminal)
        var state = start
        let larger = Frame(
            windowID: 42, sequence: 2, width: 32, height: 20, bytesPerRow: 128, dirtyRects: [],
            pixels: Data(repeating: 1, count: 2560))

        await Self.show([Loop.frame(1), larger], flow, &state)

        #expect(terminal.written.last == (try Loop.drawing(larger)))
    }

    // Its images are gone, so nothing on screen is left to compare with.
    @Test("opening the help forgets the frame drawn")
    func helpForgets() async throws {
        let (flow, start) = await Self.showing(in: Self.terminal())
        var state = start
        await Self.show([Loop.frame(1)], flow, &state)
        let drawn = state.shown?.sent

        try await flow.read(Data(HelpTests.helpKeys.utf8), &state)

        #expect(drawn == SentFrame(frame: Loop.frame(1), placement: Loop.fullPlacement))
        #expect(state.shown?.sent == nil)
    }
}
