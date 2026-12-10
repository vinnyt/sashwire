import Foundation

/// An image to transmit and show in one step, at the cursor, over
/// `columns` × `rows` cells.
public struct KittyImage: Equatable, Sendable {
    /// The terminal's id for the image: 1 to `UInt32.max`, never 0.
    public let imageID: UInt32

    /// The id of the image's placement: 1 to `UInt32.max`.
    public let placementID: UInt32

    /// Width of the image, in pixels.
    public let pixelWidth: Int

    /// Height of the image, in pixels.
    public let pixelHeight: Int

    /// How many cells wide to show the image.
    public let columns: Int

    /// How many cells high to show the image.
    public let rows: Int

    /// The pixels: tightly packed RGB8 (`PixelConversion`), compressed
    /// as a zlib stream (`Zlib.compress`).
    public let payload: Data

    /// An image `pixelWidth` × `pixelHeight` pixels, shown over `columns` ×
    /// `rows` cells. `payload` is zlib-compressed RGB8.
    public init(
        imageID: UInt32,
        placementID: UInt32,
        pixelWidth: Int,
        pixelHeight: Int,
        columns: Int,
        rows: Int,
        payload: Data
    ) {
        self.imageID = imageID
        self.placementID = placementID
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.columns = columns
        self.rows = rows
        self.payload = payload
    }
}

/// Builds Kitty graphics protocol commands:
/// <https://sw.kovidgoyal.net/kitty/graphics-protocol/>.
///
/// A command is `ESC _ G <control data> ; <payload> ESC \`. Commands that
/// draw or delete carry `q=2`, so the terminal sends no reply to them.
public enum KittyGraphics {
    /// Most base64 bytes in one command's payload.
    public static let chunkSize = 4096

    /// The image id the detection query uses.
    public static let probeImageID: UInt32 = 31

    /// The message of a graphics reply that accepts the detection query,
    /// `ESC _ G i=31;OK ESC \`. Any other message is an error.
    public static let probeAccepted = "OK"

    /// Asks whether the terminal supports Kitty graphics, by checking one
    /// RGB pixel without storing it. A terminal that does replies
    /// `ESC _ G i=31;OK ESC \`. Follow it with a primary device attributes
    /// request (`ESC [ c`): a terminal that answers that but not this
    /// doesn't support Kitty graphics.
    public static let query =
        commandStart
        + ["i=\(probeImageID)", "s=1", "v=1", Control.query, Control.directData, Control.rgb]
        .joined(separator: ",") + ";" + probePixel + commandEnd

    /// Opens a graphics command: APC (`ESC _`), then `G`.
    private static let commandStart = "\u{1B}_G"

    /// Ends a command: ST (`ESC \`).
    private static let commandEnd = "\u{1B}\\"

    /// The query's image: one black pixel in 24-bit RGB (3 zero bytes),
    /// base64-encoded.
    private static let probePixel = "AAAA"

    /// Control data keys and values, as `key=value`.
    private enum Control {
        /// Transmit the data and display the image.
        static let transmitAndDisplay = "a=T"

        /// Check the image without storing it.
        static let query = "a=q"

        /// Delete images by id, freeing their data too.
        static let deleteByID = "a=d,d=I"

        /// Delete every image and its placements, freeing their data.
        static let deleteAll = "a=d,d=A"

        /// The payload is the data itself.
        static let directData = "t=d"

        /// Pixels are 24-bit RGB.
        static let rgb = "f=24"

        /// The data is an RFC 1950 zlib stream.
        static let zlib = "o=z"

        /// Leave the cursor where it is after placing the image.
        static let cursorStays = "C=1"

        /// Suppress both OK and failure replies.
        static let quiet = "q=2"

        /// More chunks follow this one.
        static let moreChunks = "m=1"

        /// This is the last chunk.
        static let lastChunk = "m=0"
    }

    /// Commands that transmit `image` and show it at the cursor, which
    /// doesn't move.
    ///
    /// The payload is base64-encoded once and sent in chunks of up to
    /// `chunkSize` bytes, one command each. The first command carries every
    /// key; later ones carry only `m` and `q`. `m=1` marks all chunks but
    /// the last.
    public static func transmitAndPlace(_ image: KittyImage) -> Data {
        let encoded = image.payload.base64EncodedData()
        let firstKeys = [
            Control.transmitAndDisplay, Control.rgb, Control.zlib,
            "s=\(image.pixelWidth)", "v=\(image.pixelHeight)",
            "i=\(image.imageID)", "p=\(image.placementID)",
            "c=\(image.columns)", "r=\(image.rows)",
            Control.cursorStays, Control.quiet,
        ]

        var output = Data()
        // `max` keeps one command when the payload is empty.
        for chunkStart in stride(from: 0, to: max(encoded.count, 1), by: chunkSize) {
            let chunkEnd = min(chunkStart + chunkSize, encoded.count)
            let more = chunkEnd < encoded.count ? Control.moreChunks : Control.lastChunk
            let keys = chunkStart == 0 ? firstKeys + [more] : [more, Control.quiet]
            output.append(contentsOf: (commandStart + keys.joined(separator: ",") + ";").utf8)
            output.append(encoded[chunkStart..<chunkEnd])
            output.append(contentsOf: commandEnd.utf8)
        }
        return output
    }

    /// A command that deletes every image and placement on the screen, and
    /// frees their data.
    public static let deleteAll =
        commandStart + [Control.deleteAll, Control.quiet].joined(separator: ",") + commandEnd

    /// A command that deletes image `imageID` and all its placements, and
    /// frees its data.
    public static func delete(imageID: UInt32) -> String {
        let keys = [Control.deleteByID, "i=\(imageID)", Control.quiet]
        return commandStart + keys.joined(separator: ",") + commandEnd
    }
}
