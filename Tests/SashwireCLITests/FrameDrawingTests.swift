import Foundation
import SashwireCore
import Testing

@testable import SashwireCLI

@Suite("frame drawing")
struct FrameDrawingTests {
    // As many cells as the frame has pixels, so tiles are 8 × 4 pixels:
    // two across and three down, the bottom row 2 pixels high.
    private static let placement = Placement(column: 3, row: 1, columns: 16, rows: 10)

    private static let tiles = TileGrid.tiles(
        frameWidth: 16, frameHeight: 10, placement: placement)

    // A `width` × `height` frame whose pixels all differ from their
    // neighbours, each row followed by `padding` bytes of 0xEE. Like a
    // decoded frame's, its pixels are a slice that doesn't start at index 0.
    private static func frame(width: Int = 16, height: Int = 10, padding: Int = 0) -> Frame {
        let bytesPerRow = width * Frame.bytesPerPixel + padding
        var bytes: [UInt8] = []
        for y in 0..<height {
            for x in 0..<width {
                let value = UInt8(truncatingIfNeeded: y * width + x)
                bytes += [value, UInt8(truncatingIfNeeded: y), value &+ 2, 0xFF]
            }
            bytes += [UInt8](repeating: 0xEE, count: padding)
        }
        let buffer = Data([0xFF, 0xFF, 0xFF]) + Data(bytes)
        return Frame(
            windowID: 42, sequence: 1, width: UInt32(width), height: UInt32(height),
            bytesPerRow: UInt32(bytesPerRow), dirtyRects: [], pixels: buffer.dropFirst(3))
    }

    // How `tile` of `frame` is drawn with `band`'s ids: the cursor to its
    // top-left cell, then its pixels, copied out row by row, as its own
    // image over its cells.
    private static func drawing(_ tile: FrameTile, of frame: Frame, band: ImageBand = .lowest)
        throws -> Data
    {
        var pixels = Data()
        for row in tile.y..<(tile.y + tile.height) {
            let start = frame.pixels.startIndex + row * Int(frame.bytesPerRow) + tile.x * 4
            pixels += frame.pixels[start..<(start + tile.width * 4)]
        }
        let rgb = try #require(
            PixelConversion.rgb(
                fromBGRA: pixels, width: tile.width, height: tile.height,
                bytesPerRow: tile.width * 4))
        // Above the probe's id, as 1.1's tiles, in the band's 65 536 ids.
        let firstID = KittyGraphics.probeImageID + 1 + band.index * 65_536
        let image = KittyImage(
            imageID: firstID + UInt32(tile.index), placementID: 1,
            pixelWidth: tile.width, pixelHeight: tile.height, columns: tile.cells.columns,
            rows: tile.cells.rows, payload: try Zlib.compress(rgb))
        let cursor = TerminalControl.moveCursor(row: tile.cells.row, column: tile.cells.column)
        return Data(cursor.utf8) + KittyGraphics.transmitAndPlace(image)
    }

    @Test("a whole frame deletes every image, then draws each tile at its cells, at once")
    func drawsWhole() throws {
        let frame = Self.frame()
        var expected = Data((TerminalControl.beginUpdate + KittyGraphics.deleteAll).utf8)
        for tile in Self.tiles {
            expected += try Self.drawing(tile, of: frame)
        }
        expected += Data(TerminalControl.endUpdate.utf8)

        #expect(
            FrameDrawing.whole(frame, at: Self.placement, band: .lowest, clearing: .all) == expected
        )
    }

    @Test("changed tiles are drawn alone, at once, deleting nothing")
    func drawsTiles() throws {
        let frame = Self.frame()
        let changed = [Self.tiles[3], Self.tiles[5]]
        let expected =
            Data(TerminalControl.beginUpdate.utf8) + (try Self.drawing(Self.tiles[3], of: frame))
            + (try Self.drawing(Self.tiles[5], of: frame)) + Data(TerminalControl.endUpdate.utf8)

        let drawn = try #require(FrameDrawing.tiles(changed, of: frame, band: .lowest))

        #expect(drawn == expected)
        // The last tile sits 8 cells right and down of the placement.
        #expect(String(bytes: drawn, encoding: .utf8)?.contains("\u{1B}[10;12H\u{1B}_G") == true)
    }

    // 80 tiles, more than this Mac has cores, so many are encoded at once;
    // they must still come out in tile order.
    @Test("many tiles come out in tile order, whole or changed")
    func manyTilesInOrder() throws {
        let placement = Placement(column: 1, row: 1, columns: 64, rows: 40)
        let tiles = TileGrid.tiles(frameWidth: 64, frameHeight: 40, placement: placement)
        let frame = Self.frame(width: 64, height: 40)
        let changed = tiles.filter { $0.index % 3 == 1 }
        var whole = Data((TerminalControl.beginUpdate + KittyGraphics.deleteAll).utf8)
        for tile in tiles {
            whole += try Self.drawing(tile, of: frame)
        }
        whole += Data(TerminalControl.endUpdate.utf8)
        var some = Data(TerminalControl.beginUpdate.utf8)
        for tile in changed {
            some += try Self.drawing(tile, of: frame)
        }
        some += Data(TerminalControl.endUpdate.utf8)

        #expect(tiles.count == 80)
        #expect(FrameDrawing.whole(frame, at: placement, band: .lowest, clearing: .all) == whole)
        #expect(FrameDrawing.tiles(changed, of: frame, band: .lowest) == some)
    }

    @Test("padding after each row isn't drawn")
    func paddingDropped() {
        #expect(
            FrameDrawing.whole(
                Self.frame(padding: 8), at: Self.placement, band: .lowest, clearing: .all)
                == FrameDrawing.whole(
                    Self.frame(), at: Self.placement, band: .lowest, clearing: .all))
    }

    @Test("a frame whose pixels are cut short isn't drawn")
    func cutShort() {
        let full = Self.frame()
        let short = Frame(
            windowID: 42, sequence: 1, width: 16, height: 10, bytesPerRow: 64, dirtyRects: [],
            pixels: full.pixels.dropLast())
        #expect(FrameDrawing.whole(short, at: Self.placement, band: .lowest, clearing: .all) == nil)
        #expect(FrameDrawing.tiles([Self.tiles[5]], of: short, band: .lowest) == nil)
        #expect(FrameDrawing.tiles([Self.tiles[4]], of: short, band: .lowest) != nil)
    }

    // Rows of 40 bytes hold a tile's 8 pixels but not the frame's 16:
    // tiles would be read from overlapping rows.
    @Test(
        "a frame whose rows are too short for its pixels isn't drawn",
        arguments: [UInt32(3), 40])
    func badFrame(bytesPerRow: UInt32) {
        let frame = Frame(
            windowID: 42, sequence: 1, width: 16, height: 10, bytesPerRow: bytesPerRow,
            dirtyRects: [], pixels: Data(count: 640))
        #expect(FrameDrawing.whole(frame, at: Self.placement, band: .lowest, clearing: .all) == nil)
        #expect(FrameDrawing.tiles([Self.tiles[0]], of: frame, band: .lowest) == nil)
    }

    // The ids themselves are the pane's band's (`ImageBandTests`).
    @Test("tiles have fixed image ids above the probe's, with one placement id")
    func fixedIDs() {
        #expect(FrameDrawing.placementID == 1)
    }

    @Test(
        "a whole frame in another band deletes only the ids it is given, then draws with its band's ids"
    )
    func wholeInBand() throws {
        let band = try #require(ImageBand(index: 1))
        let frame = Self.frame()
        let clearing = ImageClearing.ids(band.ids(tiles: 6))
        // Each tile is image 65 568 + its index.
        var expected = Data((TerminalControl.beginUpdate + clearing.command).utf8)
        for tile in Self.tiles {
            expected += try Self.drawing(tile, of: frame, band: band)
        }
        expected += Data(TerminalControl.endUpdate.utf8)

        #expect(
            FrameDrawing.whole(frame, at: Self.placement, band: band, clearing: clearing)
                == expected
        )
    }

    @Test("changed tiles in another band replace that band's images")
    func tilesInBand() throws {
        let band = try #require(ImageBand(index: 1))
        let frame = Self.frame()
        // Tile 3 is image 65 571.
        let expected =
            Data(TerminalControl.beginUpdate.utf8)
            + (try Self.drawing(Self.tiles[3], of: frame, band: band))
            + Data(TerminalControl.endUpdate.utf8)

        #expect(FrameDrawing.tiles([Self.tiles[3]], of: frame, band: band) == expected)
    }

    // 257 × 256 pixels over 2 056 × 1 024 cells is 65 792 one-pixel tiles:
    // tile 65 535 is the band's last, and 65 536 has no id.
    @Test("a frame with more tiles than its band isn't drawn")
    func pastBand() throws {
        let placement = Placement(column: 0, row: 0, columns: 2_056, rows: 1_024)
        let big = Self.frame(width: 257, height: 256)
        let tiles = TileGrid.tiles(frameWidth: 257, frameHeight: 256, placement: placement)
        try #require(tiles.count == 65_792)

        #expect(FrameDrawing.whole(big, at: placement, band: .lowest, clearing: .all) == nil)
        #expect(FrameDrawing.tiles([tiles[65_535]], of: big, band: .lowest) != nil)
        #expect(FrameDrawing.tiles([tiles[65_536]], of: big, band: .lowest) == nil)
    }

    // The frame's 20 tiles there replace the 20 the pane drew before.
    @Test("a whole frame beside another pane draws and deletes only inside it")
    func wholeBeside() throws {
        let band = try #require(ImageBand(index: 1))
        let placement = Placement(column: 40, row: 6, columns: 40, rows: 13)
        let clearing = ImageClearing.ids(band.ids(tiles: 20))
        let bytes = try #require(
            FrameDrawing.whole(Self.frame(), at: placement, band: band, clearing: clearing))

        let drawn = DrawnCells(bytes, in: PaneFixtures.terminal)

        #expect(drawn.lie(in: PaneFixtures.right.content))
        #expect(drawn.cells.count == 40 * 13)
        #expect(!drawn.deletesEveryImage)
        #expect(drawn.deletedIDs == Array(band.ids(tiles: 20)))
    }

    @Test("a resize deletes every image")
    func deleteImages() {
        #expect(FrameDrawing.deleteImages == KittyGraphics.deleteAll)
    }

    @Test("ending the session deletes every image as it leaves")
    func endSession() {
        #expect(FrameDrawing.endSession == TerminalControl.leaveSession)
    }
}
