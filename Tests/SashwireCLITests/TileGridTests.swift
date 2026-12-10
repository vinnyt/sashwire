import Foundation
import Testing

@testable import SashwireCLI

@Suite("Tile grid")
struct TileGridTests {
    // How many tiles hold each pixel of a `width` × `height` frame, row by
    // row: all ones when the tiles cover the frame with no gap or overlap.
    private static func coverage(of tiles: [FrameTile], width: Int, height: Int) -> [Int] {
        var counts = [Int](repeating: 0, count: width * height)
        for tile in tiles {
            for row in tile.y..<(tile.y + tile.height) {
                for column in tile.x..<(tile.x + tile.width) {
                    counts[row * width + column] += 1
                }
            }
        }
        return counts
    }

    @Test("tiles are whole cells, numbered row by row, the last ones cut short")
    func wholeCells() {
        let placement = Placement(column: 2, row: 1, columns: 16, rows: 10)

        let tiles = TileGrid.tiles(frameWidth: 160, frameHeight: 100, placement: placement)

        #expect(tiles.map(\.index) == Array(0..<6))
        #expect(
            tiles.first
                == FrameTile(
                    index: 0, cells: Placement(column: 2, row: 1, columns: 8, rows: 4), x: 0, y: 0,
                    width: 80, height: 40))
        #expect(
            tiles[1]
                == FrameTile(
                    index: 1, cells: Placement(column: 10, row: 1, columns: 8, rows: 4), x: 80,
                    y: 0, width: 80, height: 40))
        #expect(
            tiles.last
                == FrameTile(
                    index: 5, cells: Placement(column: 10, row: 9, columns: 8, rows: 2), x: 80,
                    y: 80, width: 80, height: 20))
    }

    // Frames are fitted to the pane, so their pixels rarely match the
    // cells exactly; smaller windows are scaled up by the terminal, down
    // to a few pixels per tile.
    @Test(
        "tiles cover every pixel exactly once at any scale",
        arguments: [(1600, 1000), (1597, 999), (300, 200), (100, 60)])
    func coverEveryPixel(width: Int, height: Int) {
        let placement = Placement(column: 0, row: 1, columns: 160, rows: 48)

        let tiles = TileGrid.tiles(frameWidth: width, frameHeight: height, placement: placement)

        #expect(tiles.count == 20 * 12)
        #expect(Self.coverage(of: tiles, width: width, height: height).allSatisfy { $0 == 1 })
    }

    @Test("an axis with fewer pixels than tiles gets one tile, so none is empty")
    func narrowFrame() {
        let placement = Placement(column: 0, row: 0, columns: 160, rows: 48)

        let tiles = TileGrid.tiles(frameWidth: 3, frameHeight: 120, placement: placement)

        #expect(tiles.count == 12)
        #expect(tiles.allSatisfy { $0.x == 0 && $0.width == 3 && $0.cells.columns == 160 })
        #expect(Self.coverage(of: tiles, width: 3, height: 120).allSatisfy { $0 == 1 })
    }
}
