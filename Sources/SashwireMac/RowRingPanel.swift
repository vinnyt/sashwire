import AppKit
import QuartzCore
import SashwireAppCore
import SashwireCore

/// The ring around Sashwire's row in System Settings: a rounded outline in
/// Sashwire's teal whose glow breathes, or stays still with Reduce Motion.
///
/// It is a clear window just above System Settings' own, under any window
/// in front of that. Clicks go through it to the switch, it never takes
/// focus, and VoiceOver skips it.
@MainActor
public final class RowRingPanel: RowRingShowing {
    // Points. The window is `margin` larger than the row on every side,
    // for the glow; the line is drawn just outside the row.
    private static let margin: CGFloat = 16
    private static let outset: CGFloat = 1
    private static let radius: CGFloat = 10
    private static let line: CGFloat = 2.5
    private static let glow: CGFloat = 7

    // The glow's strength, 0 to 1, as it breathes; seconds each way.
    private static let glowRange: (low: Float, high: Float) = (0.25, 0.95)
    private static let breath: CFTimeInterval = 0.9
    private static let breathKey = "breath"

    private let panel: NSPanel
    private let ring = CAShapeLayer()

    /// A ring that isn't on screen yet.
    public init() {
        panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
            defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        panel.setAccessibilityElement(false)

        ring.lineWidth = Self.line
        ring.shadowOffset = .zero
        ring.shadowRadius = Self.glow
        ring.shadowOpacity = Self.glowRange.high
        let view = NSView()
        view.wantsLayer = true
        view.layer?.addSublayer(ring)
        panel.contentView = view
    }

    /// Puts the ring around `frame`, in AppKit space (bottom-left origin,
    /// y up), just above the window numbered `windowID`. Ordered on every
    /// call, so it stays above that window when a click raises it.
    public func show(around frame: Rect, above windowID: UInt32) {
        let row = NSRect(
            x: frame.origin.x, y: frame.origin.y, width: frame.size.width,
            height: frame.size.height)
        let around = row.insetBy(dx: -Self.margin, dy: -Self.margin)
        if panel.frame != around {
            panel.setFrame(around, display: true)
            draw(in: NSRect(origin: .zero, size: around.size))
        }

        if !panel.isVisible {
            colour()
            breathe()
        }

        panel.order(.above, relativeTo: Int(windowID))
    }

    /// Takes the ring off the screen.
    public func hide() {
        guard panel.isVisible else {
            return
        }

        panel.orderOut(nil)
        ring.removeAnimation(forKey: Self.breathKey)
    }

    private func draw(in bounds: NSRect) {
        let inset = Self.margin - Self.outset
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.path = CGPath(
            roundedRect: bounds.insetBy(dx: inset, dy: inset), cornerWidth: Self.radius,
            cornerHeight: Self.radius, transform: nil)
        CATransaction.commit()
    }

    // A layer's colours don't follow the appearance, so they are resolved
    // each time the ring appears.
    private func colour() {
        panel.effectiveAppearance.performAsCurrentDrawingAppearance {
            ring.fillColor = SetupPalette.ringFill.cgColor
            ring.strokeColor = SetupPalette.rowRing.cgColor
            ring.shadowColor = SetupPalette.rowRing.cgColor
        }
    }

    private func breathe() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            return
        }

        let breath = CABasicAnimation(keyPath: #keyPath(CALayer.shadowOpacity))
        breath.fromValue = Self.glowRange.high
        breath.toValue = Self.glowRange.low
        breath.duration = Self.breath
        breath.autoreverses = true
        breath.repeatCount = .infinity
        breath.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        ring.add(breath, forKey: Self.breathKey)
    }
}
