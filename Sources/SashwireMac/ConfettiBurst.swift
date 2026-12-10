import AppKit
import QuartzCore

// A short burst of confetti over a view, in Sashwire's colours: pieces
// start at its top edge for `emitting`, fall, spin and fade, and the
// burst removes itself after `duration`. Nothing plays while Reduce
// Motion is on. It makes no sound, takes no clicks and never changes
// focus or activates Sashwire.
//
//     top edge   ▪ ▫ ▪  ▫ ▪ ▫ ▪    pieces start here, fewer and fewer
//                 ▫  ▪ ▫   ▪       then fall, spinning
//     bottom       ▪    ▫          faded out and removed by `duration`
@MainActor
enum ConfettiBurst {
    // Seconds.
    private static let duration: CFTimeInterval = 1.5
    private static let emitting: CFTimeInterval = 0.5

    // Where in `duration` the fade starts: 0 is the start, 1 the end.
    private static let fadeStart = 0.7

    // Pieces a second for each colour at the start; the rate falls to
    // none over `emitting`.
    private static let birthRate: Float = 40

    // The layer's y axis points up, so falling is negative. Points a
    // second, and a second squared.
    private static let speed: CGFloat = 120
    private static let speedRange: CGFloat = 60
    private static let gravity: CGFloat = -260

    // Radians: straight down, within a cone of `spread` either side;
    // spin, a second, up to `spin` either way.
    private static let downward = -CGFloat.pi / 2
    private static let spread = CGFloat.pi / 6
    private static let spin = CGFloat.pi * 1.5

    // How much a piece's size varies either way, as a fraction of it.
    private static let sizeRange: CGFloat = 0.3

    // A piece: pixels, drawn at `pieceScale` pixels a point (8 × 5
    // points).
    private static let pieceWidth = 16
    private static let pieceHeight = 10
    private static let pieceScale: CGFloat = 2

    // The piece's bitmap: 8-bit channels; a row length of 0 lets Core
    // Graphics choose it.
    private static let bitsPerComponent = 8
    private static let bytesPerRow = 0

    // The animations' keys; one of each per burst.
    private static let taperKey = "taper"
    private static let fadeKey = "fade"

    // Plays the burst over all of `view`, unless Reduce Motion is on.
    static func play(over view: NSView) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            let piece = pieceImage()
        else {
            return
        }

        let overlay = ConfettiView(frame: view.bounds)
        overlay.autoresizingMask = [.width, .height]
        let emitter = emitter(in: overlay.bounds, piece: piece)
        overlay.layer = emitter
        overlay.wantsLayer = true
        view.addSubview(overlay)
        animate(emitter, removing: overlay)
    }

    // Tapers the emission off over `emitting` and fades every piece out
    // by `duration`; once both end, `overlay` goes. Core Animation runs
    // the completion on the main thread.
    private static func animate(_ emitter: CAEmitterLayer, removing overlay: NSView) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock {
            overlay.removeFromSuperview()
        }

        let taper = CABasicAnimation(keyPath: #keyPath(CAEmitterLayer.birthRate))
        taper.fromValue = 1.0
        taper.toValue = 0.0
        taper.duration = emitting
        emitter.birthRate = 0
        emitter.add(taper, forKey: taperKey)

        let fade = CAKeyframeAnimation(keyPath: #keyPath(CALayer.opacity))
        fade.values = [1.0, 1.0, 0.0]
        fade.keyTimes = [0, NSNumber(value: fadeStart), 1]
        fade.duration = duration
        emitter.opacity = 0
        emitter.add(fade, forKey: fadeKey)
        CATransaction.commit()
    }

    // Emits along the top edge of `bounds`, one cell per colour. Pieces
    // outside `bounds` are clipped.
    private static func emitter(in bounds: CGRect, piece: CGImage) -> CAEmitterLayer {
        let emitter = CAEmitterLayer()
        emitter.frame = bounds
        emitter.masksToBounds = true
        emitter.emitterShape = .line
        emitter.emitterPosition = CGPoint(x: bounds.midX, y: bounds.maxY)
        emitter.emitterSize = CGSize(width: bounds.width, height: 0)
        emitter.emitterCells = ConfettiColor.allCases.map { cell(piece, color: $0.cgColor) }
        return emitter
    }

    private static func cell(_ piece: CGImage, color: CGColor) -> CAEmitterCell {
        let cell = CAEmitterCell()
        cell.contents = piece
        cell.contentsScale = pieceScale
        cell.color = color
        cell.birthRate = birthRate
        cell.lifetime = Float(duration)
        cell.velocity = speed
        cell.velocityRange = speedRange
        cell.yAcceleration = gravity
        cell.emissionLongitude = downward
        cell.emissionRange = spread
        cell.spinRange = spin
        cell.scaleRange = sizeRange
        return cell
    }

    // A white piece; each cell tints it with its colour. Core Graphics
    // allocates the pixels.
    private static func pieceImage() -> CGImage? {
        let context = CGContext(
            data: nil,
            width: pieceWidth,
            height: pieceHeight,
            bitsPerComponent: bitsPerComponent,
            bytesPerRow: bytesPerRow,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        guard let context else {
            return nil
        }

        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: pieceWidth, height: pieceHeight))
        return context.makeImage()
    }
}

// Sashwire's colours, from docs/assets/logo.svg, as 0xRRGGBB.
private enum ConfettiColor: UInt32, CaseIterable {
    // The terminal pane's prompt.
    case promptGreen = 0x7EE787

    // The window pane's tiles.
    case teal = 0x3FB8AF
    case tileBlue = 0x79BCFF
    case paleBlue = 0xA9DAFF
    case amber = 0xFFB547
    case gold = 0xFFD58A

    // The window pane's close button.
    case coral = 0xFF5F57

    var cgColor: CGColor {
        HexColor(hex: rawValue).cgColor()
    }
}

// Hosts the burst's layer over the page. It takes no clicks: they reach
// the page under it.
private final class ConfettiView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}
