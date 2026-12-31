import AppKit
import SashwireAppCore

// The setup window's buttons. Each acts on the first click, so one click
// both brings Sashwire forward and presses it, also while another app is
// active.

// A button that takes the first click.
class FirstClickButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

// A button that carries its setup action. As it is, an ordinary push
// button, for `.standard`; its subclasses draw `.prominent` and `.link`.
class ChoiceButton: FirstClickButton {
    let choice: SetupAction

    init(_ button: SetupButton, target: AnyObject, action: Selector) {
        choice = button.action
        super.init(frame: .zero)
        title = button.title
        bezelStyle = .push
        controlSize = .large
        setButtonType(.momentaryPushIn)
        self.target = target
        self.action = action
    }

    required init?(coder: NSCoder) {
        return nil
    }

    // The button for `button`, drawn as its emphasis says.
    static func make(_ button: SetupButton, target: AnyObject, action: Selector) -> ChoiceButton {
        switch button.emphasis {
        case .prominent:
            ProminentButton(button, target: target, action: action)
        case .standard:
            ChoiceButton(button, target: target, action: action)
        case .link:
            LinkButton(button, target: target, action: action)
        }
    }
}

// The step's way forward: a capsule filled with Sashwire's teal, its
// title in white. It draws itself so the fill shows while the window
// isn't key, as `.front` leaves it; AppKit greys a default button
// there. Return presses it while the window is key.
final class ProminentButton: ChoiceButton {
    // Points.
    private static let height: CGFloat = 28
    private static let padding: CGFloat = 14
    private static let fontSize: CGFloat = 13

    private static let returnKey = "\r"

    // How opaque the whole button draws while disabled.
    private static let disabledAlpha: CGFloat = 0.4

    override init(_ button: SetupButton, target: AnyObject, action: Selector) {
        super.init(button, target: target, action: action)
        isBordered = false
        font = .systemFont(ofSize: Self.fontSize, weight: .medium)
        keyEquivalent = Self.returnKey
    }

    required init?(coder: NSCoder) {
        return nil
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: ceil(styledTitle.size().width) + 2 * Self.padding, height: Self.height)
    }

    override var focusRingMaskBounds: NSRect {
        bounds
    }

    // Off, or the translucent window behind lightens the teal in dark
    // mode, until its white title can't be read.
    override var allowsVibrancy: Bool {
        false
    }

    // Darker while pressed, faded while disabled. The title is centred
    // both ways.
    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        defer {
            NSGraphicsContext.restoreGraphicsState()
        }

        if !isEnabled {
            NSGraphicsContext.current?.cgContext.setAlpha(Self.disabledAlpha)
        }

        let fill = SetupPalette.accent
        (isHighlighted ? fill.withSystemEffect(.pressed) : fill).setFill()
        capsule.fill()

        let text = styledTitle
        let size = text.size()
        text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
    }

    override func drawFocusRingMask() {
        capsule.fill()
    }

    private var capsule: NSBezierPath {
        let radius = bounds.height / 2
        return NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
    }

    private var styledTitle: NSAttributedString {
        let titleFont = font ?? .systemFont(ofSize: Self.fontSize, weight: .medium)
        return NSAttributedString(
            string: title, attributes: [.font: titleFont, .foregroundColor: NSColor.white])
    }
}

// A link-style button in Sashwire's link colour, for putting a step off.
final class LinkButton: ChoiceButton {
    private static let fontSize: CGFloat = 13

    override init(_ button: SetupButton, target: AnyObject, action: Selector) {
        super.init(button, target: target, action: action)
        isBordered = false
        font = .systemFont(ofSize: Self.fontSize)
        contentTintColor = SetupPalette.link
    }

    required init?(coder: NSCoder) {
        return nil
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

// Copies its command to the pasteboard, whole, then reads "Copied" for a
// moment. It is as wide as its longer title, so the command beside it
// never rewraps. VoiceOver hears what it copies, and "Copied" once it
// has.
final class CopyButton: FirstClickButton {
    private static let copiedFor: Duration = .milliseconds(1500)
    private static let symbol = "doc.on.doc"

    private let command: String

    // Puts "Copy" back once `copiedFor` has passed since the last copy.
    private var restoring: Task<Void, Never>?

    init(command: String) {
        self.command = command
        super.init(frame: .zero)
        bezelStyle = .push
        controlSize = .small
        font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
        image = NSImage(systemSymbolName: Self.symbol, accessibilityDescription: nil)
        imagePosition = .imageLeading
        setAccessibilityLabel(SetupText.spokenCopy(of: command))
        target = self
        action = #selector(copyCommand)
        holdWidth()
    }

    required init?(coder: NSCoder) {
        return nil
    }

    private func holdWidth() {
        title = SetupText.copiedTitle
        let copiedWidth = fittingSize.width
        title = SetupText.copyTitle
        widthAnchor.constraint(equalToConstant: max(copiedWidth, fittingSize.width)).isActive = true
    }

    @objc private func copyCommand() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(command, forType: .string)

        title = SetupText.copiedTitle
        NSAccessibility.post(
            element: self, notification: .announcementRequested,
            userInfo: [
                .announcement: SetupText.copiedTitle,
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])

        restoring?.cancel()
        restoring = Task { [weak self] in
            do {
                try await Task.sleep(for: Self.copiedFor)
            } catch {
                // A later copy replaced this wait; it puts "Copy" back.
                return
            }

            // A copy may have cancelled this wait after the sleep ended but
            // before this resumed; that copy's own wait puts "Copy" back.
            guard !Task.isCancelled else {
                return
            }

            self?.title = SetupText.copyTitle
        }
    }
}
