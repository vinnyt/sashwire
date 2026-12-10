import Foundation
import SashwireCore

/// Finds the tiles whose pixels differ between two frames, so only those
/// are sent. Typing changes a row or two of pixels, so rows that are the
/// same across the whole frame are found first and skipped:
///
///     row 0  ==  same everywhere: no tile looks at it
///     row 1  !=  tiles over row 1 compare their own part of it
///
/// Only pixels are compared, never the padding after a row's pixels, which
/// differs between frames and carries nothing.
enum TileDiff {
    /// The `tiles` of `frame` whose pixels differ from `last`'s, in order.
    /// Every tile when there is no `last` or it is another size. A row
    /// missing from either frame's bytes counts as changed. `tiles` are
    /// `TileGrid`'s for `frame`'s size, so they lie inside it.
    static func changed(_ tiles: [FrameTile], in frame: Frame, since last: Frame?) -> [FrameTile] {
        guard let last, last.width == frame.width, last.height == frame.height else {
            return tiles
        }

        let width = Int(frame.width)
        let changedRows = (0..<Int(frame.height)).map { y in
            !same(frame, last, row: y, from: 0, pixels: width)
        }
        return tiles.filter { tile in
            (tile.y..<(tile.y + tile.height)).contains { y in
                changedRows[y] && !same(frame, last, row: y, from: tile.x, pixels: tile.width)
            }
        }
    }

    // Whether `count` pixels of row `y`, from column `x`, are the same in
    // both frames, and present in both.
    private static func same(
        _ frame: Frame, _ last: Frame, row y: Int, from x: Int, pixels count: Int
    )
        -> Bool
    {
        guard let new = run(of: frame, row: y, from: x, pixels: count),
            let old = run(of: last, row: y, from: x, pixels: count)
        else {
            return false
        }
        return new == old
    }

    // The bytes of `count` pixels of row `y` of `frame`, from column `x`;
    // nil if its pixels don't hold them. A slice, not a copy.
    private static func run(of frame: Frame, row y: Int, from x: Int, pixels count: Int) -> Data? {
        let start = y * Int(frame.bytesPerRow) + x * Frame.bytesPerPixel
        let end = start + count * Frame.bytesPerPixel
        guard end <= frame.pixels.count else {
            return nil
        }
        let base = frame.pixels.startIndex
        return frame.pixels[(base + start)..<(base + end)]
    }
}
