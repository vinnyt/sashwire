import AppKit

// Takes a picture of a card as it looks at rest, also of what is outside
// its window.
//
// AppKit's own capture draws a label's text twice, once from the text field
// and once from a view inside it, so text that lets some of the card
// through comes out too dark. The capture therefore leaves the labels out,
// and each label's cell draws its text once.
@MainActor
struct CardPicture {
    private let card: NSView

    init(of card: NSView) {
        self.card = card
    }

    // A layer as large as the card, showing the picture.
    func layer() -> CALayer {
        let layer = CALayer()
        layer.frame = CGRect(origin: .zero, size: card.bounds.size)
        layer.contents = bitmap()?.cgImage
        return layer
    }

    // The picture, at the scale of the card's window; nil if AppKit has no
    // memory for it.
    func bitmap() -> NSBitmapImageRep? {
        guard let bitmap = card.bitmapImageRepForCachingDisplay(in: card.bounds),
            let context = NSGraphicsContext(bitmapImageRep: bitmap)
        else {
            return nil
        }

        let labels = Self.labels(in: card)
        let shown = labels.map(\.alphaValue)
        for label in labels {
            label.alphaValue = 0
        }
        card.cacheDisplay(in: card.bounds, to: bitmap)
        for (label, alpha) in zip(labels, shown) {
            label.alphaValue = alpha
            draw(label, in: context.cgContext)
        }
        return bitmap
    }

    // Draws `label` where it is on the card. Its y goes down, the card's
    // goes up.
    private func draw(_ label: NSTextField, in context: CGContext) {
        let frame = label.convert(label.bounds, to: card)
        context.saveGState()
        context.translateBy(x: frame.minX, y: frame.maxY)
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        label.effectiveAppearance.performAsCurrentDrawingAppearance {
            label.cell?.draw(withFrame: label.bounds, in: label)
        }
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()
    }

    // Every label on `view`.
    private static func labels(in view: NSView) -> [NSTextField] {
        view.subviews.flatMap { child in
            (child as? NSTextField).map { [$0] } ?? labels(in: child)
        }
    }
}
