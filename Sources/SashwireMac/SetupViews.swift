import AppKit

// How a card is drawn: its fill, its edge line inside the card, and how
// round its corners are.
struct CardStyle {
    // Points.
    private static let radius: CGFloat = 12
    private static let fieldRadius: CGFloat = 8
    private static let hairline: CGFloat = 0.5
    private static let line: CGFloat = 1

    // A step that is done or to do.
    static var step: CardStyle {
        CardStyle(
            fill: SetupPalette.cardFill, edge: SetupPalette.cardEdge, edgeWidth: hairline,
            radius: radius)
    }

    // The current step: tinted, with a firmer edge.
    static var current: CardStyle {
        CardStyle(
            fill: SetupPalette.currentFill, edge: SetupPalette.currentEdge, edgeWidth: line,
            radius: radius)
    }

    // The grant notice.
    static var notice: CardStyle {
        CardStyle(
            fill: SetupPalette.noticeFill, edge: SetupPalette.noticeEdge, edgeWidth: hairline,
            radius: radius)
    }

    // What to know before a step, inside its card.
    static var caution: CardStyle {
        CardStyle(
            fill: SetupPalette.cautionFill, edge: SetupPalette.cautionEdge, edgeWidth: hairline,
            radius: fieldRadius)
    }

    // A command's box on Ready.
    static var command: CardStyle {
        CardStyle(
            fill: SetupPalette.fieldFill, edge: SetupPalette.fieldEdge, edgeWidth: hairline,
            radius: fieldRadius)
    }

    let fill: NSColor
    let edge: NSColor
    let edgeWidth: CGFloat
    let radius: CGFloat
}

// A rounded card holding one view inside its insets. It draws itself, so
// its dynamic colours follow the appearance whenever AppKit redraws it.
final class CardView: NSView {
    // The step's mark, which hops once the step is ticked off; nil on a card
    // that never is.
    let mark: NSImageView?

    // How round its corners are, in points.
    var radius: CGFloat {
        style.radius
    }

    private let style: CardStyle

    init(_ content: NSView, insets: NSEdgeInsets, style: CardStyle, mark: NSImageView? = nil) {
        self.style = style
        self.mark = mark
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor, constant: insets.top),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -insets.bottom),
        ])
    }

    required init?(coder: NSCoder) {
        return nil
    }

    // The edge is stroked inside the bounds, as the mockup's inset line.
    override func draw(_ dirtyRect: NSRect) {
        let half = style.edgeWidth / 2
        let path = NSBezierPath(
            roundedRect: bounds.insetBy(dx: half, dy: half),
            xRadius: style.radius - half, yRadius: style.radius - half)
        style.fill.setFill()
        path.fill()
        style.edge.setStroke()
        path.lineWidth = style.edgeWidth
        path.stroke()
    }
}

// Small builders the setup window and drag helper share.
@MainActor
enum SetupViews {
    // The translucent backdrop a window's content sits on. It stays
    // translucent while the window isn't key, which is how setup usually
    // shows.
    static func backdrop() -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    // How hard a line of text holds its width: below a card's fixed width,
    // so a line too long for its card gives way; `givesWayFirst` gives way
    // before it.
    private static let holdsWidth = NSLayoutConstraint.Priority.defaultLow
    static let givesWayFirst = NSLayoutConstraint.Priority(holdsWidth.rawValue - 1)

    // One line of text, not selectable. Where there isn't room it ends in
    // "…" instead of being cut off; VoiceOver still reads all of it.
    static func label(
        _ text: String, size: CGFloat, weight: NSFont.Weight = .regular,
        color: NSColor = .labelColor
    ) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = color
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(holdsWidth, for: .horizontal)
        return label
    }

    // Text that wraps at `width`, not selectable.
    static func wrapping(
        _ text: String, width: CGFloat, size: CGFloat, weight: NSFont.Weight = .regular,
        color: NSColor = .labelColor
    ) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.isSelectable = false
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = color
        label.preferredMaxLayoutWidth = width
        return label
    }

    // The SF Symbol `name`, `side` points square, its layers in `colors`.
    // VoiceOver reads `spoken`; without it, the symbol is decoration and
    // VoiceOver skips it.
    static func symbol(
        _ name: String, side: CGFloat, colors: [NSColor], spoken: String?
    ) -> NSImageView {
        let configuration = NSImage.SymbolConfiguration(pointSize: side, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: colors))
        let view = NSImageView()
        view.image = NSImage(systemSymbolName: name, accessibilityDescription: spoken)?
            .withSymbolConfiguration(configuration)
        view.imageScaling = .scaleProportionallyUpOrDown
        fix(view, width: side, height: side)
        if let spoken {
            view.setAccessibilityLabel(spoken)
        } else {
            view.setAccessibilityElement(false)
        }
        return view
    }

    // Views side by side, or one above another, `spacing` apart.
    static func stack(
        _ views: [NSView], _ orientation: NSUserInterfaceLayoutOrientation, spacing: CGFloat,
        alignment: NSLayoutConstraint.Attribute
    ) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = orientation
        stack.spacing = spacing
        stack.alignment = alignment
        return stack
    }

    // Fixes `view`'s size; a nil side stays free.
    static func fix(_ view: NSView, width: CGFloat?, height: CGFloat? = nil) {
        view.translatesAutoresizingMaskIntoConstraints = false
        if let width {
            view.widthAnchor.constraint(equalToConstant: width).isActive = true
        }

        if let height {
            view.heightAnchor.constraint(equalToConstant: height).isActive = true
        }
    }
}
