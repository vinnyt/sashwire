import Foundation
import SashwireCore
import Testing

@testable import SashwireCLI

@Suite("Tile diff")
struct TileDiffTests {
    // A 16 × 10 frame over as many cells: tiles of 8 × 4 pixels, two
    // across and three down, the bottom row 2 pixels high.
    private static let tiles = TileGrid.tiles(
        frameWidth: 16, frameHeight: 10,
        placement: Placement(column: 0, row: 1, columns: 16, rows: 10))

    // A 16 × 10 frame whose pixels are a pattern, with `changed` pixels
    // set apart. Its rows are padded with `padding` bytes of `fill`, and
    // its pixels are a slice that doesn't start at 0, as decoded frames'
    // are.
    private static func frame(
        changed: Set<[Int]> = [], padding: Int = 0, fill: UInt8 = 0xEE
    ) -> Frame {
        let bytesPerRow = 16 * Frame.bytesPerPixel + padding
        var bytes: [UInt8] = []
        for y in 0..<10 {
            for x in 0..<16 {
                let value = UInt8(y * 16 + x)
                let blue: UInt8 = changed.contains([x, y]) ? ~value : value
                bytes += [blue, value, value, 0xFF]
            }
            bytes += [UInt8](repeating: fill, count: padding)
        }
        let buffer = Data([0xAA, 0xAA]) + Data(bytes)
        return Frame(
            windowID: 42, sequence: 1, width: 16, height: 10, bytesPerRow: UInt32(bytesPerRow),
            dirtyRects: [], pixels: buffer.dropFirst(2))
    }

    @Test("an unchanged frame has no changed tiles")
    func unchanged() {
        let changed = TileDiff.changed(Self.tiles, in: Self.frame(), since: Self.frame())
        #expect(changed.isEmpty)
    }

    @Test("with no frame before, every tile has changed")
    func firstFrame() {
        let changed = TileDiff.changed(Self.tiles, in: Self.frame(), since: nil)
        #expect(changed == Self.tiles)
    }

    @Test(
        "one changed pixel changes only its tile, at the edges too",
        arguments: [([9, 5], 3), ([0, 0], 0), ([15, 9], 5), ([7, 4], 2), ([8, 3], 1)])
    func onePixel(pixel: [Int], tile: Int) {
        let changed = TileDiff.changed(
            Self.tiles, in: Self.frame(changed: [pixel]), since: Self.frame())
        #expect(changed.map(\.index) == [tile])
    }

    @Test("pixels changed in two tiles change both, in order")
    func twoTiles() {
        let changed = TileDiff.changed(
            Self.tiles, in: Self.frame(changed: [[15, 9], [1, 1]]), since: Self.frame())
        #expect(changed.map(\.index) == [0, 5])
    }

    // ScreenCaptureKit pads rows; padding differs between frames and
    // carries no pixels.
    @Test("padding after each row isn't compared")
    func paddingIgnored() {
        let changed = TileDiff.changed(
            Self.tiles, in: Self.frame(padding: 8, fill: 0x11),
            since: Self.frame(padding: 4, fill: 0x22))
        #expect(changed.isEmpty)
    }

    @Test("a frame of another size has every tile changed")
    func otherSize() {
        let small = Frame(
            windowID: 42, sequence: 1, width: 8, height: 10, bytesPerRow: 32, dirtyRects: [],
            pixels: Data(count: 320))
        let changed = TileDiff.changed(Self.tiles, in: Self.frame(), since: small)
        #expect(changed == Self.tiles)
    }

    // Frames from the wire always hold their pixels; any other frame is
    // compared safely, its missing rows counting as changed.
    @Test("a frame missing its last bytes has the tiles over them changed")
    func shortFrame() {
        let full = Self.frame()
        let short = Frame(
            windowID: 42, sequence: 1, width: 16, height: 10, bytesPerRow: 64, dirtyRects: [],
            pixels: full.pixels.dropLast(4))
        #expect(TileDiff.changed(Self.tiles, in: short, since: full).map(\.index) == [5])
        #expect(TileDiff.changed(Self.tiles, in: full, since: short).map(\.index) == [5])
    }
}
