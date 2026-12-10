import Accelerate
import Foundation

/// Converts captured pixels to the layout Kitty graphics expect for
/// `f=24`: tightly packed RGB8, with no alpha.
public enum PixelConversion {
    /// Bytes in one RGB8 pixel.
    public static let rgbBytesPerPixel = 3

    /// Tightly packed RGB8 from BGRA8 `pixels` laid out in rows of
    /// `bytesPerRow` bytes. Alpha is dropped: captured windows are opaque,
    /// so it would cost a quarter of the bytes and carry nothing. Padding
    /// after each row's `width` pixels is dropped, and so is anything after
    /// the last row's pixels.
    ///
    /// `pixels` may be a slice: it is read from its `startIndex`. The last
    /// row needs only its own pixels, so a tile cut from a frame's bottom
    /// edge, which ends where the frame does, is enough.
    ///
    /// Returns `nil` if `width` or `height` is not positive, `bytesPerRow`
    /// is less than `width` × 4, or `pixels` holds fewer than `height - 1`
    /// rows of `bytesPerRow` bytes and then `width` × 4.
    public static func rgb(fromBGRA pixels: Data, width: Int, height: Int, bytesPerRow: Int)
        -> Data?
    {
        guard width > 0, height > 0 else {
            return nil
        }

        let (rowBytes, rowOverflow) = width.multipliedReportingOverflow(by: Frame.bytesPerPixel)
        let (fullRows, rowsOverflow) = (height - 1).multipliedReportingOverflow(by: bytesPerRow)
        let (usedBytes, usedOverflow) = fullRows.addingReportingOverflow(rowBytes)
        guard !rowOverflow, !rowsOverflow, !usedOverflow, bytesPerRow >= rowBytes,
            pixels.count >= usedBytes
        else {
            return nil
        }

        // At most `usedBytes`, as each row has at least `width` × 4 bytes;
        // that didn't overflow, so neither does this.
        let rgbRowBytes = width * rgbBytesPerPixel
        var rgb = Data(count: rgbRowBytes * height)

        // Accelerate's vector code converts the rows in one call.
        let error = pixels.withUnsafeBytes { source in
            rgb.withUnsafeMutableBytes { target in
                guard let sourceStart = source.baseAddress, let targetStart = target.baseAddress
                else {
                    return kvImageNullPointerArgument
                }

                // vImage never writes to its source; one buffer type serves
                // both roles, so the pointer is typed mutable.
                var sourceImage = image(
                    at: UnsafeMutableRawPointer(mutating: sourceStart), width: width,
                    height: height, rowBytes: bytesPerRow)
                var targetImage = image(
                    at: targetStart, width: width, height: height, rowBytes: rgbRowBytes)
                return vImageConvert_BGRA8888toRGB888(
                    &sourceImage, &targetImage, vImage_Flags(kvImageNoFlags))
            }
        }
        return error == kvImageNoError ? rgb : nil
    }

    // `height` rows of `width` pixels at `start`, each row `rowBytes` long,
    // as vImage describes an image.
    private static func image(
        at start: UnsafeMutableRawPointer, width: Int, height: Int, rowBytes: Int
    ) -> vImage_Buffer {
        vImage_Buffer(
            data: start, height: vImagePixelCount(height), width: vImagePixelCount(width),
            rowBytes: rowBytes)
    }
}
