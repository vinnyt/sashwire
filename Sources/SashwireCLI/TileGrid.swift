import Foundation

/// A part of a frame drawn as an image of its own: whole cells of the
/// frame's placement, and the frame's pixels under them.
struct FrameTile: Equatable, Sendable {
    /// Its place among the frame's tiles, row by row from 0. Its image id
    /// follows from it.
    let index: Int

    /// The terminal cells it covers.
    let cells: Placement

    /// Its leftmost pixel column in the frame.
    let x: Int

    /// Its top pixel row in the frame.
    let y: Int

    /// Its width, in the frame's pixels.
    let width: Int

    /// Its height, in the frame's pixels.
    let height: Int
}

/// Cuts a frame's placement into tiles of whole cells, so that a change
/// resends only the tiles it touched. Each tile's cell edges are mapped to
/// the frame's pixels with integer arithmetic, so the tiles cover the
/// frame exactly, whatever the terminal scales it by:
///
///     cell column c starts at pixel c × frameWidth / columns
///
///     cells:  |0 . . . . . . 7|8 . . . . . . 15|16 . . 19|
///     pixels: |0          99  |100        199  |200   249|  (250 px, 20 cells)
enum TileGrid {
    /// A tile's width, in cells, but at the right edge.
    static let tileColumns = 8

    /// A tile's height, in cells, but at the bottom edge. Cells are about
    /// twice as tall as wide, so a tile is about square.
    static let tileRows = 4

    // One axis's tile: the cells it covers and the pixels under them.
    private struct Span {
        let firstCell: Int
        let cells: Int
        let firstPixel: Int
        let pixels: Int
    }

    /// The tiles of a `frameWidth` × `frameHeight` pixel frame drawn over
    /// `placement`, row by row. An axis with fewer pixels than tiles on it
    /// gets one tile, so no tile is empty.
    static func tiles(frameWidth: Int, frameHeight: Int, placement: Placement) -> [FrameTile] {
        let columns = spans(cells: placement.columns, perTile: tileColumns, pixels: frameWidth)
        let rows = spans(cells: placement.rows, perTile: tileRows, pixels: frameHeight)

        var tiles: [FrameTile] = []
        tiles.reserveCapacity(columns.count * rows.count)
        for row in rows {
            for column in columns {
                let cells = Placement(
                    column: placement.column + column.firstCell,
                    row: placement.row + row.firstCell, columns: column.cells, rows: row.cells)
                tiles.append(
                    FrameTile(
                        index: tiles.count, cells: cells, x: column.firstPixel, y: row.firstPixel,
                        width: column.pixels, height: row.pixels))
            }
        }
        return tiles
    }

    // The tiles along one axis of `cells` cells over `pixels` pixels. With
    // at least as many pixels as tiles, every tile spans at least one
    // pixel: each covers at least `cells / count` cells' worth of pixels,
    // which is at least one.
    private static func spans(cells: Int, perTile: Int, pixels: Int) -> [Span] {
        let count = (cells + perTile - 1) / perTile
        guard count <= pixels else {
            return [Span(firstCell: 0, cells: cells, firstPixel: 0, pixels: pixels)]
        }

        return (0..<count).map { tile in
            let first = tile * perTile
            let end = min(first + perTile, cells)
            let start = first * pixels / cells
            return Span(
                firstCell: first, cells: end - first, firstPixel: start,
                pixels: end * pixels / cells - start)
        }
    }
}
