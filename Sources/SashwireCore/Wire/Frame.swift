import Foundation

/// A rectangle of a frame, in pixels from its top-left corner.
public struct PixelRect: Equatable, Sendable {
    /// Left edge.
    public let x: UInt32

    /// Top edge.
    public let y: UInt32

    /// Width, in pixels.
    public let width: UInt32

    /// Height, in pixels.
    public let height: UInt32

    /// The rectangle `width` × `height` with its top-left corner at `x`, `y`.
    public init(x: UInt32, y: UInt32, width: UInt32, height: UInt32) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// One captured image of a shown window.
///
/// `pixels` is BGRA8: 4 bytes per pixel in the order blue, green, red,
/// alpha. Rows run top to bottom, each `bytesPerRow` bytes long: the first
/// `width` × 4 bytes are the row's pixels, and any after them are padding.
/// So `pixels` holds exactly `height` × `bytesPerRow` bytes.
///
/// A decoded frame's `pixels` is a slice of the larger buffer it arrived
/// in, so its `startIndex` is not 0. Index from `pixels.startIndex`, or
/// read the bytes with `withUnsafeBytes`. The pixel at `x`, `y` starts at
/// `pixels.startIndex + y * bytesPerRow + x * 4`.
public struct Frame: Equatable, Sendable {
    /// Bytes in one pixel: frames are BGRA8, a byte per channel.
    public static let bytesPerPixel = 4

    /// The window this is an image of.
    public let windowID: UInt32

    /// The frame's place in the window's stream; later frames have higher
    /// numbers.
    public let sequence: UInt64

    /// Width, in pixels: 1 to `WireLimits.maxFrameDimension`.
    public let width: UInt32

    /// Height, in pixels: 1 to `WireLimits.maxFrameDimension`.
    public let height: UInt32

    /// Bytes from the start of one row to the next: at least `width` × 4.
    public let bytesPerRow: UInt32

    /// The parts that changed since the window's previous frame, each
    /// inside the frame; at most `WireLimits.maxDirtyRects`. Empty means
    /// unknown: treat the whole frame as changed.
    public let dirtyRects: [PixelRect]

    /// The image, `height` × `bytesPerRow` bytes of BGRA8. When decoded, a
    /// slice of the received buffer whose `startIndex` is not 0: index
    /// from `pixels.startIndex`, never from 0.
    public let pixels: Data

    /// A frame of window `windowID`. `pixels` is BGRA8 in rows of
    /// `bytesPerRow` bytes.
    public init(
        windowID: UInt32,
        sequence: UInt64,
        width: UInt32,
        height: UInt32,
        bytesPerRow: UInt32,
        dirtyRects: [PixelRect],
        pixels: Data
    ) {
        self.windowID = windowID
        self.sequence = sequence
        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow
        self.dirtyRects = dirtyRects
        self.pixels = pixels
    }
}

// MARK: - Wire layout

// Body: windowID UInt32, sequence UInt64, width UInt32, height UInt32,
// bytesPerRow UInt32, rectCount UInt16, rects (x, y, width, height UInt32
// each), then the pixels.
extension Frame {
    // Validates this frame, then returns its body up to the pixels:
    // metadata, then the dirty rects.
    func encodedMetadata() throws(WireError) -> Data {
        try validate()

        var writer = ByteWriter()
        writer.uint32(windowID)
        writer.uint64(sequence)
        writer.uint32(width)
        writer.uint32(height)
        writer.uint32(bytesPerRow)
        writer.uint16(UInt16(dirtyRects.count))
        for rect in dirtyRects {
            rect.write(to: &writer)
        }
        return writer.data
    }

    // The frame in a `frame` body. Its pixels are a slice of `body`, not a
    // copy. Throws `.malformed(.frame)` when the body is cut short or the
    // frame breaks a rule `validate` checks.
    static func decoded(from body: Data) throws(WireError) -> Frame {
        var reader = ByteReader(body)
        guard let frame = try? read(from: &reader) else {
            throw .malformed(.frame)
        }

        try frame.validate()
        return frame
    }

    private static func read(from reader: inout ByteReader) throws(WireError) -> Frame {
        let windowID = try reader.uint32()
        let sequence = try reader.uint64()
        let width = try reader.uint32()
        let height = try reader.uint32()
        let bytesPerRow = try reader.uint32()
        let rectCount = Int(try reader.uint16())
        // Checked before the rects are read, so a hostile count costs nothing.
        guard rectCount <= WireLimits.maxDirtyRects else {
            throw .malformed(.frame)
        }

        var rects: [PixelRect] = []
        rects.reserveCapacity(rectCount)
        for _ in 0..<rectCount {
            rects.append(try PixelRect(reading: &reader))
        }

        return Frame(
            windowID: windowID,
            sequence: sequence,
            width: width,
            height: height,
            bytesPerRow: bytesPerRow,
            dirtyRects: rects,
            pixels: try reader.bytes(reader.remaining)
        )
    }
}

// MARK: - Validation

extension Frame {
    // Throws `.malformed(.frame)` unless each dimension is 1 to
    // `maxFrameDimension`, rows are long enough for their pixels, `pixels`
    // is exactly `height` × `bytesPerRow` bytes, and there are at most
    // `maxDirtyRects` dirty rects, each inside the frame.
    private func validate() throws(WireError) {
        // Bounded before any multiplication, so the sizes below can't
        // overflow a 64-bit Int.
        let dimensions = 1...WireLimits.maxFrameDimension
        guard dimensions.contains(Int(width)), dimensions.contains(Int(height)) else {
            throw .malformed(.frame)
        }

        guard Int(bytesPerRow) >= Int(width) * Self.bytesPerPixel,
            pixels.count == Int(height) * Int(bytesPerRow)
        else {
            throw .malformed(.frame)
        }

        guard dirtyRects.count <= WireLimits.maxDirtyRects,
            dirtyRects.allSatisfy({ $0.isInside(width: width, height: height) })
        else {
            throw .malformed(.frame)
        }
    }
}

extension PixelRect {
    // Whether the rect lies within a `frameWidth` × `frameHeight` frame.
    // Subtracts rather than adds, so `x + width` can't overflow; `&&`
    // checks `x <= frameWidth` before the subtraction can underflow.
    fileprivate func isInside(width frameWidth: UInt32, height frameHeight: UInt32) -> Bool {
        let fitsAcross = x <= frameWidth && width <= frameWidth - x
        let fitsDown = y <= frameHeight && height <= frameHeight - y
        return fitsAcross && fitsDown
    }

    fileprivate init(reading reader: inout ByteReader) throws(WireError) {
        x = try reader.uint32()
        y = try reader.uint32()
        width = try reader.uint32()
        height = try reader.uint32()
    }

    fileprivate func write(to writer: inout ByteWriter) {
        writer.uint32(x)
        writer.uint32(y)
        writer.uint32(width)
        writer.uint32(height)
    }
}
