import AppKit
import SashwireAppCore
import SashwireCore

/// The drag helper: a small floating card showing Sashwire's icon beside
/// its `HelperText`: what to do and, more quietly, a hint. Where System
/// Settings takes a drag, the icon is in a dashed ring, and dragging it
/// drags Sashwire.app's bundle as a file, into System Settings' list.
///
/// It never takes focus: a non-activating panel that becomes key only
/// for a view that needs typing, and none does. It floats above other
/// apps' windows, System Settings' included, shows on every Space and
/// beside full-screen windows, and stays while Sashwire isn't active. Its
/// only control is its close button. The icon acts on the first click.
@MainActor
public final class DragHelperPanel: NSObject, NSWindowDelegate, DragHelperShowing {
    private static let style: NSWindow.StyleMask = [
        .titled, .closable, .utilityWindow, .nonactivatingPanel, .fullSizeContentView,
    ]

    // Points. The text wraps at `textWidth`; the top inset clears the
    // close button.
    private static let textWidth: CGFloat = 188
    private static let topInset: CGFloat = 30
    private static let inset: CGFloat = 12
    private static let bottomInset: CGFloat = 14
    private static let spacing: CGFloat = 12
    private static let lineGap: CGFloat = 6
    private static let actionSize: CGFloat = 13
    private static let hintSize: CGFloat = 12

    private let panel: NSPanel
    private let bundleURL: URL

    // The icon and text showing now; nil until the first `explain`.
    private var content: NSView?

    // Runs when the person closes the panel; set by `show`, cleared by
    // `close` so that closing from here runs nothing.
    private var onClose: (@MainActor () -> Void)?

    /// A helper for the bundle at `bundleURL`, not yet on screen and empty
    /// until `explain`. Its title is hidden but names it in the window list
    /// and to VoiceOver.
    public init(bundleURL: URL) {
        self.bundleURL = bundleURL
        panel = NSPanel(contentRect: .zero, styleMask: Self.style, backing: .buffered, defer: true)
        super.init()
        panel.title = SetupText.helperTitle
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.contentView = SetupViews.backdrop()
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.delegate = self
    }

    /// Shows `text` beside the icon, and fits the panel to it.
    public func explain(_ text: HelperText) {
        let updated = Self.content(text, bundleURL: bundleURL)
        panel.fitContent(updated, replacing: content)
        content = updated
    }

    /// The panel's frame size, title bar included, in points.
    public var size: Size {
        Size(width: Double(panel.frame.width), height: Double(panel.frame.height))
    }

    /// The screens now, in AppKit space (bottom-left origin of the primary
    /// screen, y up), the primary one first.
    public func layout() -> ScreenLayout {
        ScreenLayout(
            primaryHeight: Double(NSScreen.screens.first?.frame.height ?? 0),
            visibleFrames: NSScreen.screens.map { Rect($0.visibleFrame) })
    }

    /// Puts the panel's bottom-left corner at `origin`, in AppKit space
    /// (bottom-left origin, y up), and orders it front without activating
    /// Sashwire. `onClose` runs only when the person closes the panel.
    public func show(at origin: Point, onClose: @escaping @MainActor () -> Void) {
        self.onClose = onClose
        move(to: origin)
        panel.orderFrontRegardless()
    }

    /// Moves the panel's bottom-left corner to `origin`, in AppKit space
    /// (bottom-left origin, y up).
    public func move(to origin: Point) {
        panel.setFrameOrigin(NSPoint(x: origin.x, y: origin.y))
    }

    /// Closes the panel. Never runs the `onClose` given to `show`.
    public func close() {
        onClose = nil
        panel.close()
    }

    /// Runs the `onClose` given to `show`, once, when the person closed the
    /// panel.
    public func windowWillClose(_ notification: Notification) {
        let closed = onClose
        onClose = nil
        closed?()
    }

    // The icon beside what to do, over the quieter hint.
    private static func content(_ text: HelperText, bundleURL: URL) -> NSView {
        let action = SetupViews.wrapping(
            text.action, width: textWidth, size: actionSize, weight: .medium)
        let hint = SetupViews.wrapping(
            text.hint, width: textWidth, size: hintSize, color: .secondaryLabelColor)
        let lines = SetupViews.stack(
            [action, hint], .vertical, spacing: lineGap, alignment: .leading)
        let icon: NSView =
            switch text.icon {
            case .draggable(let spokenName):
                BundleIconView(bundleURL: bundleURL, name: spokenName)
            case .plain:
                plainIcon(bundleURL: bundleURL)
            }

        let stack = SetupViews.stack(
            [icon, lines], .horizontal, spacing: spacing, alignment: .top)
        stack.edgeInsets = NSEdgeInsets(
            top: topInset, left: inset, bottom: bottomInset, right: inset)

        // The stack keeps its bottom inset only under the icon, so text
        // taller than the icon needs its own.
        stack.bottomAnchor.constraint(
            greaterThanOrEqualTo: lines.bottomAnchor, constant: bottomInset
        ).isActive = true
        return stack
    }

    // The icon alone, for a page that takes no drag. VoiceOver skips it:
    // the text names Sashwire.
    private static func plainIcon(bundleURL: URL) -> NSImageView {
        let icon = NSImageView()
        icon.image = NSWorkspace.shared.icon(forFile: bundleURL.path(percentEncoded: false))
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.setAccessibilityElement(false)
        SetupViews.fix(icon, width: BundleIconView.side, height: BundleIconView.side)
        return icon
    }
}

// Sashwire.app's icon in a dashed teal ring, which drags the bundle as a
// file (copy). Under the pointer the icon lifts a little, with a shadow,
// to say it can be picked up. It takes the first click and never moves
// the panel, so the drag starts at once while System Settings stays
// active.
private final class BundleIconView: NSView, NSDraggingSource {
    // Points.
    fileprivate static let side: CGFloat = 52
    private static let ringRadius: CGFloat = 12
    private static let ringWidth: CGFloat = 1.5
    private static let dash: [CGFloat] = [4, 3]
    private static let lift: CGFloat = 2
    private static let shadowBlur: CGFloat = 4
    private static let shadowAlpha: CGFloat = 0.3

    private let bundleURL: URL
    private let icon: NSImage

    // Whether the pointer is over the icon. It tracks while Sashwire isn't
    // active, as it usually isn't here.
    private var lifted = false {
        didSet {
            needsDisplay = true
        }
    }

    // `name` is how VoiceOver names the icon.
    init(bundleURL: URL, name: String) {
        self.bundleURL = bundleURL
        icon = NSWorkspace.shared.icon(forFile: bundleURL.path(percentEncoded: false))
        super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(name)
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) {
        return nil
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: Self.side, height: Self.side)
    }

    override var mouseDownCanMoveWindow: Bool {
        false
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    // The ring, inside the bounds, then the icon: raised `lift` points with
    // a shadow while the pointer is over it.
    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else {
            return
        }

        let inset = Self.ringWidth / 2
        let ring = CGPath(
            roundedRect: bounds.insetBy(dx: inset, dy: inset), cornerWidth: Self.ringRadius,
            cornerHeight: Self.ringRadius, transform: nil)
        SetupPalette.ringFill.setFill()
        context.addPath(ring)
        context.fillPath()
        SetupPalette.ring.setStroke()
        context.setLineWidth(Self.ringWidth)
        context.setLineDash(phase: 0, lengths: Self.dash)
        context.addPath(ring)
        context.strokePath()

        guard lifted else {
            icon.draw(in: bounds)
            return
        }

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -Self.lift)
        shadow.shadowBlurRadius = Self.shadowBlur
        shadow.shadowColor = NSColor.black.withAlphaComponent(Self.shadowAlpha)
        shadow.set()
        icon.draw(in: bounds.offsetBy(dx: 0, dy: Self.lift))
        NSGraphicsContext.restoreGraphicsState()
    }

    override func mouseEntered(with event: NSEvent) {
        lifted = true
    }

    override func mouseExited(with event: NSEvent) {
        lifted = false
    }

    // Takes the click, so the drag that follows comes here; the drag
    // itself starts once the mouse moves.
    override func mouseDown(with event: NSEvent) {}

    // The icon leaves with the drag, so it settles back in its ring.
    override func mouseDragged(with event: NSEvent) {
        lifted = false
        let item = NSDraggingItem(pasteboardWriter: bundleURL as NSURL)
        item.setDraggingFrame(bounds, contents: icon)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        .copy
    }
}
