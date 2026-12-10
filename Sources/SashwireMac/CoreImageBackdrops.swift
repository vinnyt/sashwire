import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import SashwireAppCore
import SashwireCore

/// Makes the backdrop an Open or Save panel is shown over with Core
/// Image: the window's frame scaled to fill, blurred, then dimmed.
public struct CoreImageBackdrops: BackdropMaking {
    // How far the picture is blurred: the Gaussian's standard deviation,
    // in canvas pixels.
    private static let blurSigma = 8.0

    // The share of each colour kept, in Core Image's linear working
    // space; the rest is dimmed to black. White comes out about 58% bright
    // in sRGB.
    private static let kept = 0.3

    // The context every backdrop renders in, made once rather than per
    // backdrop, and only when the first is made: a static is set up on
    // first use, so not on the main thread at launch. Core Image contexts
    // are safe to share across threads.
    private static let context = CIContext()

    /// A maker; its Core Image context is made with the first backdrop.
    public init() {}

    /// `frame` scaled to fill `size`, centred, then blurred and dimmed, as
    /// opaque BGRA8 rows with no padding. Nil when either size has no
    /// pixels or Core Image can't read the frame.
    public func backdrop(of frame: Frame, size: PixelSize) -> Data? {
        let width = Double(frame.width)
        let height = Double(frame.height)
        guard width > 0, height > 0, size.width > 0, size.height > 0,
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        else {
            return nil
        }

        let image = CIImage(
            bitmapData: frame.pixels, bytesPerRow: Int(frame.bytesPerRow),
            size: CGSize(width: width, height: height), format: .BGRA8, colorSpace: colorSpace)

        // Scaled to cover the canvas, the overflow centred and cut off.
        let canvas = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        let scale = max(canvas.width / width, canvas.height / height)
        let filled = image.transformed(
            by: CGAffineTransform(scaleX: scale, y: scale).concatenating(
                CGAffineTransform(
                    translationX: (canvas.width - width * scale) / 2,
                    y: (canvas.height - height * scale) / 2)))
        let blurred = filled.clampedToExtent().applyingGaussianBlur(sigma: Self.blurSigma)

        let dim = CIFilter.colorMatrix()
        dim.inputImage = blurred
        dim.rVector = CIVector(x: Self.kept, y: 0, z: 0, w: 0)
        dim.gVector = CIVector(x: 0, y: Self.kept, z: 0, w: 0)
        dim.bVector = CIVector(x: 0, y: 0, z: Self.kept, w: 0)
        dim.aVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        dim.biasVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        guard let dimmed = dim.outputImage?.cropped(to: canvas) else {
            return nil
        }

        let rowBytes = size.width * Frame.bytesPerPixel
        var pixels = Data(count: rowBytes * size.height)
        pixels.withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress else {
                return
            }

            Self.context.render(
                dimmed, toBitmap: base, rowBytes: rowBytes, bounds: canvas, format: .BGRA8,
                colorSpace: colorSpace)
        }
        return pixels
    }
}
