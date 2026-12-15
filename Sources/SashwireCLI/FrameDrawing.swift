import Foundation
import SashwireCore
import Synchronization

/// The bytes that draw the shown window's frames, and that remove them.
///
/// A frame is drawn as tiles (`TileGrid`), each its own image over its own
/// cells, with the id its pane's band gives its index (`ImageBand`): tile
/// n is the same image in every frame the pane draws. The first frame, or
/// one with nothing on screen to compare to, is drawn whole, after the
/// pane's images are cleared (`ImageClearing`): all of them when the pane
/// fills the terminal, as 1.1 does, or else its own by id. After it, only
/// the tiles that changed (`TileDiff`) are sent, each replacing its own
/// image in place. Either way the terminal shows the update at once
/// (synchronized output), so tiles never appear one by one:
///
///     whole:   begin, clear, tile 0 … tile n, end
///     changed: begin, tile 3, tile 7, end
public enum FrameDrawing {
    /// The id of each image's one placement. Kitty ids are never 0.
    public static let placementID: UInt32 = 1

    /// Deletes every image, as a resize or the help does before it draws
    /// over the whole terminal.
    public static let deleteImages = KittyGraphics.deleteAll

    /// Deletes every image and leaves the session, as a show does when it
    /// ends.
    public static let endSession = TerminalControl.leaveSession

    /// Deletes the images `clearing` names, then draws every tile of
    /// `frame` over `placement` with `band`'s ids: a frame with nothing on
    /// screen to compare to, or placed where the last one wasn't.
    ///
    /// `nil` when the frame has more tiles than `band` has ids, its rows
    /// are too short for its width or its pixels are cut short, or
    /// compression fails: skip the frame.
    static func whole(
        _ frame: Frame, at placement: Placement, band: ImageBand, clearing: ImageClearing
    ) -> Data? {
        let tiles = TileGrid.tiles(
            frameWidth: Int(frame.width), frameHeight: Int(frame.height), placement: placement)
        return update(tiles, of: frame, band: band, after: clearing.command)
    }

    /// Draws `tiles` of `frame` over the same tiles of the frame drawn
    /// before, replacing their images, `band`'s, in place. `nil` as for
    /// `whole`.
    static func tiles(_ tiles: [FrameTile], of frame: Frame, band: ImageBand) -> Data? {
        update(tiles, of: frame, band: band, after: "")
    }

    // `tiles` of `frame` in one synchronized update with `band`'s ids,
    // after `prefix`. A tile with no id in `band` fails the update before
    // any tile is encoded. Each tile's conversion checks only its own
    // width, so the frame's rows are checked against the frame's width
    // here.
    private static func update(
        _ tiles: [FrameTile], of frame: Frame, band: ImageBand, after prefix: String
    ) -> Data? {
        let ids = tiles.compactMap { band.imageID(tile: $0.index) }
        guard ids.count == tiles.count,
            Int(frame.bytesPerRow) >= Int(frame.width) * Frame.bytesPerPixel
        else {
            return nil
        }

        // Tiles are independent, so they are encoded at once, one per
        // worker, each into its own slot; the output keeps tile order. A
        // whole frame's encoding then scales with the cores.
        let drawn = Mutex([Data?](repeating: nil, count: tiles.count))
        DispatchQueue.concurrentPerform(iterations: tiles.count) { slot in
            let bytes = drawing(of: tiles[slot], as: ids[slot], in: frame)
            drawn.withLock { $0[slot] = bytes }
        }

        var output = Data((TerminalControl.beginUpdate + prefix).utf8)
        for bytes in drawn.withLock({ $0 }) {
            guard let bytes else {
                return nil
            }

            output += bytes
        }
        output += Data(TerminalControl.endUpdate.utf8)
        return output
    }

    // How `tile` of `frame` is drawn as image `imageID`: the cursor to its
    // top-left cell, then its image. `nil` when its pixels can't be
    // converted or compressed.
    private static func drawing(of tile: FrameTile, as imageID: UInt32, in frame: Frame) -> Data? {
        guard let image = image(of: tile, as: imageID, in: frame) else {
            return nil
        }

        let cursor = TerminalControl.moveCursor(row: tile.cells.row, column: tile.cells.column)
        return Data(cursor.utf8) + KittyGraphics.transmitAndPlace(image)
    }

    // `tile`'s pixels of `frame` as zlib-compressed RGB8, image `imageID`
    // to show over its cells. Its bytes start at its top-left pixel and run
    // to the frame's end; the conversion reads only its own pixels from
    // each row.
    private static func image(of tile: FrameTile, as imageID: UInt32, in frame: Frame)
        -> KittyImage?
    {
        let bytesPerRow = Int(frame.bytesPerRow)
        let start = tile.y * bytesPerRow + tile.x * Frame.bytesPerPixel
        guard
            let rgb = PixelConversion.rgb(
                fromBGRA: frame.pixels.dropFirst(start), width: tile.width, height: tile.height,
                bytesPerRow: bytesPerRow),
            let payload = try? Zlib.compress(rgb)
        else {
            return nil
        }

        return KittyImage(
            imageID: imageID, placementID: placementID,
            pixelWidth: tile.width, pixelHeight: tile.height, columns: tile.cells.columns,
            rows: tile.cells.rows, payload: payload)
    }
}
