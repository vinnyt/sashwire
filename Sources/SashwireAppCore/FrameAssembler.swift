import Foundation
import SashwireCore

/// What a capture sample holds, as ScreenCaptureKit reports it.
public enum SampleStatus: Sendable {
    /// A new image.
    case complete

    /// Nothing changed since the last image.
    case idle

    /// No image.
    case blank

    /// Capture is paused.
    case suspended

    /// The first sample after capture started.
    case started

    /// The last sample before capture stopped.
    case stopped
}

/// One sample from a capture stream, copied out of its pixel buffer.
public struct CapturedSample: Sendable {
    /// What the sample holds.
    public let status: SampleStatus

    /// Width, in pixels.
    public let width: Int

    /// Height, in pixels.
    public let height: Int

    /// Bytes from the start of one row to the next.
    public let bytesPerRow: Int

    /// The image, BGRA8 in rows of `bytesPerRow` bytes. It may run past
    /// the last row.
    public let pixels: Data

    /// The parts that changed since the previous sample, in the sample's
    /// pixels.
    public let dirtyRects: [Rect]

    /// A sample of `status`, `width` × `height` pixels in rows of
    /// `bytesPerRow` bytes, with `dirtyRects` changed.
    public init(
        status: SampleStatus,
        width: Int,
        height: Int,
        bytesPerRow: Int,
        pixels: Data,
        dirtyRects: [Rect]
    ) {
        self.status = status
        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow
        self.pixels = pixels
        self.dirtyRects = dirtyRects
    }
}

/// Turns one window's capture samples into frames to send.
public struct FrameAssembler: Sendable {
    private let windowID: UInt32

    // The next frame's sequence number. Only frames made use one.
    private var nextSequence: UInt64 = 1

    /// An assembler for window `windowID`'s samples.
    public init(windowID: UInt32) {
        self.windowID = windowID
    }

    /// `sample` as the window's next frame, numbered from 1.
    ///
    /// Nil, using no sequence number, unless the sample is `.complete`;
    /// each side is 1 to `WireLimits.maxFrameDimension`; rows are at least
    /// `width` × 4 bytes; the image, `bytesPerRow` × `height` bytes, is at
    /// most `CaptureGeometry.maxPixelBytes`; and `pixels` holds all of it.
    /// Bytes past the image are left out. Dirty rects go through
    /// `CaptureGeometry.dirtyRects`.
    public mutating func frame(from sample: CapturedSample) -> Frame? {
        guard sample.status == .complete, let imageBytes = Self.imageBytes(of: sample) else {
            return nil
        }

        let width = UInt32(sample.width)
        let height = UInt32(sample.height)
        let frame = Frame(
            windowID: windowID,
            sequence: nextSequence,
            width: width,
            height: height,
            bytesPerRow: UInt32(sample.bytesPerRow),
            dirtyRects: CaptureGeometry.dirtyRects(
                sample.dirtyRects, frameWidth: width, frameHeight: height),
            pixels: sample.pixels.prefix(imageBytes)
        )
        nextSequence += 1
        return frame
    }

    // `bytesPerRow` × `height`, the size of `sample`'s image, when the
    // sample can be a frame; otherwise nil.
    private static func imageBytes(of sample: CapturedSample) -> Int? {
        let sides = 1...WireLimits.maxFrameDimension
        guard sides.contains(sample.width), sides.contains(sample.height) else {
            return nil
        }

        // Divides rather than multiplies, so a huge `bytesPerRow` can't
        // overflow.
        guard sample.bytesPerRow >= sample.width * Frame.bytesPerPixel,
            sample.bytesPerRow <= CaptureGeometry.maxPixelBytes / sample.height
        else {
            return nil
        }

        let imageBytes = sample.bytesPerRow * sample.height
        guard sample.pixels.count >= imageBytes else {
            return nil
        }

        return imageBytes
    }
}
