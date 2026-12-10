import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

// The picture a share sends: the window's frames as they come, or while
// its Open or Save panel is shown, each panel frame centred over a dimmed,
// blurred backdrop made once from the window's last frame.
@Suite("Share picture")
struct SharePictureTests {
    typealias Fixtures = AppCoreFixtures

    // An 8 × 4 window, and its 4 × 2 panel drawn at (2, 1).
    static let windowConfig = CaptureConfig(
        displayID: 1, sourceRect: Fixtures.rect(0, 0, 8, 4),
        outputSize: PixelSize(width: 8, height: 4))
    static let panelConfig = panel(canvas: PixelSize(width: 8, height: 4), left: 2, top: 1)

    static let backdropByte: UInt8 = 0x11
    static let panelByte: UInt8 = 0xEE

    @Test("a window frame passes through as it comes")
    func windowPassesThrough() async {
        let picture = SharePicture(backdrops: FakeBackdrops())
        let frame = Self.frame(1, width: 8, height: 4, byte: 0x40)

        #expect(await picture.picture(of: frame)?.frame == frame)
    }

    // Input maps onto the picture sent, so it must know which that is.
    @Test("each picture carries the configuration it shows, none before the first change")
    func pictureCarriesConfig() async {
        let picture = SharePicture(backdrops: FakeBackdrops())
        let first = await picture.picture(of: Self.frame(1, width: 8, height: 4, byte: 0x40))
        await picture.reconfigure(Self.panelConfig)

        let panel = await picture.picture(of: Self.frame(2, width: 4, height: 2, byte: 0xEE))

        #expect(first?.config == nil)
        #expect(panel?.config == Self.panelConfig)
    }

    // Each panel row is copied without its padding, from a slice whose
    // first index isn't 0, as a decoded frame's is.
    @Test("a panel frame is drawn centred over the backdrop")
    func panelDrawnCentred() async {
        let picture = SharePicture(backdrops: FakeBackdrops(.filled(Self.backdropByte)))
        _ = await picture.picture(of: Self.frame(1, width: 8, height: 4, byte: 0x40))
        await picture.reconfigure(Self.panelConfig)

        let shown = await picture.picture(
            of: Self.frame(2, width: 4, height: 2, byte: Self.panelByte, padding: 4))?.frame

        let backdrop = [UInt8](repeating: Self.backdropByte, count: 32)
        let panelRow =
            [UInt8](repeating: Self.backdropByte, count: 8)
            + [UInt8](repeating: Self.panelByte, count: 16)
            + [UInt8](repeating: Self.backdropByte, count: 8)
        #expect(
            shown
                == Frame(
                    windowID: 42, sequence: 2, width: 8, height: 4, bytesPerRow: 32,
                    dirtyRects: [], pixels: Data(backdrop + panelRow + panelRow + backdrop)))
    }

    @Test("the backdrop is made once, from the window's last frame, not per frame")
    func backdropMadeOnce() async {
        let backdrops = FakeBackdrops()
        let picture = SharePicture(backdrops: backdrops)
        _ = await picture.picture(of: Self.frame(1, width: 8, height: 4, byte: 0x40))
        _ = await picture.picture(of: Self.frame(2, width: 8, height: 4, byte: 0x40))

        await picture.reconfigure(Self.panelConfig)
        await picture.reconfigure(Self.panelConfig)
        for sequence in UInt64(3)...5 {
            _ = await picture.picture(of: Self.frame(sequence, width: 4, height: 2, byte: 0xEE))
        }

        #expect(
            backdrops.made == [
                FakeBackdrops.Request(sequence: 2, size: PixelSize(width: 8, height: 4))
            ])
    }

    @Test("a panel that moves on the same canvas keeps its backdrop")
    func movedPanelKeepsBackdrop() async {
        let backdrops = FakeBackdrops()
        let picture = SharePicture(backdrops: backdrops)
        _ = await picture.picture(of: Self.frame(1, width: 8, height: 4, byte: 0x40))
        await picture.reconfigure(Self.panelConfig)

        await picture.reconfigure(
            Self.panel(canvas: PixelSize(width: 8, height: 4), left: 0, top: 0))
        let shown = await picture.picture(of: Self.frame(2, width: 4, height: 2, byte: 0xEE))?.frame

        #expect(backdrops.made.count == 1)
        #expect(shown?.pixels.prefix(16) == Data(repeating: 0xEE, count: 16))
    }

    @Test("a canvas of a new size makes the backdrop again, from the same window frame")
    func newCanvasNewBackdrop() async {
        let backdrops = FakeBackdrops()
        let picture = SharePicture(backdrops: backdrops)
        _ = await picture.picture(of: Self.frame(1, width: 8, height: 4, byte: 0x40))
        await picture.reconfigure(Self.panelConfig)

        await picture.reconfigure(
            Self.panel(canvas: PixelSize(width: 10, height: 6), left: 3, top: 2))

        #expect(
            backdrops.made == [
                FakeBackdrops.Request(sequence: 1, size: PixelSize(width: 8, height: 4)),
                FakeBackdrops.Request(sequence: 1, size: PixelSize(width: 10, height: 6)),
            ])
    }

    // A frame still in flight from before the panel was captured alone.
    @Test("while the panel is shown, a frame not of its size is dropped")
    func otherSizeDropped() async {
        let picture = SharePicture(backdrops: FakeBackdrops())
        await picture.reconfigure(Self.panelConfig)

        let shown = await picture.picture(of: Self.frame(2, width: 8, height: 4, byte: 0x40))?.frame

        #expect(shown == nil)
    }

    @Test("the picture returns to the window when the panel closes; a new panel blurs its newest")
    func returnsToWindow() async {
        let backdrops = FakeBackdrops()
        let picture = SharePicture(backdrops: backdrops)
        _ = await picture.picture(of: Self.frame(1, width: 8, height: 4, byte: 0x40))
        await picture.reconfigure(Self.panelConfig)

        await picture.reconfigure(Self.windowConfig)
        let window = Self.frame(7, width: 8, height: 4, byte: 0x40)
        let shown = await picture.picture(of: window)?.frame
        await picture.reconfigure(Self.panelConfig)

        #expect(shown == window)
        #expect(backdrops.made.map(\.sequence) == [1, 7])
    }

    @Test(
        "with no backdrop, the panel is shown over opaque black",
        arguments: [FakeBackdrops.Answer.fails, .short])
    func blackWithoutBackdrop(answer: FakeBackdrops.Answer) async throws {
        let picture = SharePicture(backdrops: FakeBackdrops(answer))
        _ = await picture.picture(of: Self.frame(1, width: 8, height: 4, byte: 0x40))
        await picture.reconfigure(Self.panelConfig)

        let shown = try #require(
            await picture.picture(of: Self.frame(2, width: 4, height: 2, byte: 0xEE))?.frame)

        #expect(shown.pixels.prefix(8) == Data([0, 0, 0, 0xFF, 0, 0, 0, 0xFF]))
    }

    @Test("a panel shown before any window frame came is shown over opaque black")
    func blackBeforeWindowFrame() async throws {
        let backdrops = FakeBackdrops()
        let picture = SharePicture(backdrops: backdrops)
        await picture.reconfigure(Self.panelConfig)

        let shown = try #require(
            await picture.picture(of: Self.frame(2, width: 4, height: 2, byte: 0xEE))?.frame)

        #expect(backdrops.made.isEmpty)
        #expect(shown.pixels.prefix(4) == Data([0, 0, 0, 0xFF]))
    }

    @Test("a panel frame that wouldn't fit its place, or is short of pixels, is dropped")
    func misfitDropped() async {
        let picture = SharePicture(backdrops: FakeBackdrops())
        await picture.reconfigure(
            Self.panel(canvas: PixelSize(width: 8, height: 4), left: 5, top: 1))
        let misplaced = await picture.picture(of: Self.frame(2, width: 4, height: 2, byte: 0xEE))?
            .frame
        await picture.reconfigure(Self.panelConfig)
        let whole = Self.frame(3, width: 4, height: 2, byte: 0xEE)
        let short = Frame(
            windowID: 42, sequence: 3, width: 4, height: 2, bytesPerRow: 16, dirtyRects: [],
            pixels: whole.pixels.prefix(20))

        let cut = await picture.picture(of: short)?.frame

        #expect(misplaced == nil)
        #expect(cut == nil)
    }

    // The 4 × 2 panel drawn at `left`, `top` on `canvas`.
    static func panel(canvas: PixelSize, left: Int, top: Int) -> CaptureConfig {
        CaptureConfig(
            displayID: 1, sourceRect: Fixtures.rect(2, 1, 4, 2),
            outputSize: PixelSize(width: 4, height: 2), filter: .app(excluding: [42]),
            panel: PanelPicture(canvas: canvas, left: left, top: top))
    }

    // A `width` × `height` frame of window 42 numbered `sequence`, every
    // pixel byte `byte`, each row followed by `padding` bytes of 0x99, as
    // a slice of a larger buffer.
    static func frame(
        _ sequence: UInt64, width: Int, height: Int, byte: UInt8, padding: Int = 0
    ) -> Frame {
        let row =
            [UInt8](repeating: byte, count: width * Frame.bytesPerPixel)
            + [UInt8](repeating: 0x99, count: padding)
        let buffer = Data([0xAB, 0xAB] + Array([[UInt8]](repeating: row, count: height).joined()))
        return Frame(
            windowID: 42, sequence: sequence, width: UInt32(width), height: UInt32(height),
            bytesPerRow: UInt32(row.count), dirtyRects: [], pixels: buffer.dropFirst(2))
    }
}
