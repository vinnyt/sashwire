import AppKit
import SashwireAppCore
import SashwireCore

/// The setup window: draws a `SetupPage` as checklist cards (Sashwire's
/// icon and the step count, the notice of a permission just turned on,
/// one card per step, the current one holding its message and buttons)
/// and sends what the person does to setup.
///
/// It never takes keyboard focus by itself: `.front` orders it in front
/// without activating Sashwire, and only `.focused`, which comes from the
/// menu, activates Sashwire and makes the window key. Its buttons act on
/// the first click, also while another app is active. Esc closes it as
/// its close button does.
@MainActor
public final class SetupWindowController: NSObject, NSWindowDelegate, SetupWindowShowing {
    private static let style: NSWindow.StyleMask = [.titled, .closable, .fullSizeContentView]

    private let window: NSWindow

    // The window's translucent backdrop, its content view. Pages come and
    // go inside it; a confetti burst plays on it, above the page, so a
    // redraw during the burst doesn't cut it short.
    private let backdrop: NSView

    // The page on screen; nil before the first.
    private var pageView: NSView?

    // Where the person's actions go; set by `present`, cleared by `close`
    // so that closing from here sends no `.closed`.
    private var events: (@MainActor (SetupWindowEvent) -> Void)?

    // The window is centred the first time it shows; after that it stays
    // where it was.
    private var centred = false

    /// A setup window, not yet on screen. Its title is hidden, as the
    /// page's header shows it, but VoiceOver still reads it.
    override public init() {
        window = SetupWindow(
            contentRect: .zero, styleMask: Self.style, backing: .buffered, defer: true)
        backdrop = SetupViews.backdrop()
        super.init()
        window.title = SetupText.windowTitle
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.contentView = backdrop
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace]
        window.delegate = self
    }

    /// The window's frame while it is on screen, in AppKit space (points,
    /// bottom-left origin of the primary screen, y up); nil otherwise.
    public var frame: Rect? {
        window.isVisible ? Rect(window.frame) : nil
    }

    /// Shows `page` and orders the window front: `.front` without
    /// activating Sashwire, so nobody's typing is interrupted; `.focused`
    /// activates Sashwire and makes the window key. What the person does
    /// from now on goes to `events`.
    public func present(
        _ page: SetupPage,
        focus: SetupFocus,
        events: @escaping @MainActor (SetupWindowEvent) -> Void
    ) {
        self.events = events
        update(page)
        if !centred {
            window.center()
            centred = true
        }

        switch focus {
        case .front:
            window.orderFrontRegardless()
        case .focused:
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        }
    }

    /// Redraws the window from `page`, keeping its top-left corner where it
    /// is. Its order and focus don't change. A page that celebrates plays
    /// a short confetti burst over the window, unless Reduce Motion is on.
    public func update(_ page: SetupPage) {
        let content = SetupPageView.make(page, target: self, action: #selector(chose(_:)))
        window.fitContent(content, replacing: pageView)
        pageView = content
        if page.celebrates {
            ConfettiBurst.play(over: backdrop)
        }
    }

    /// Closes the window. Sends no `.closed`.
    public func close() {
        events = nil
        window.close()
    }

    /// Sends `.closed` when the person closed the window.
    public func windowWillClose(_ notification: Notification) {
        events?(.closed)
    }

    // The person pressed `sender`.
    @objc private func chose(_ sender: ChoiceButton) {
        events?(.chose(sender.choice))
    }
}

extension NSWindow {
    // Shows `content` in the content view in place of `old`, pinned to its
    // top-left corner and below anything else there (a running confetti
    // burst stays on top), and resizes the window to fit it, keeping the
    // window's top-left corner where it is, then lets AppKit keep the new
    // frame on the window's screen. The drag helper uses it too.
    func fitContent(_ content: NSView, replacing old: NSView?) {
        guard let container = contentView else {
            return
        }

        old?.removeFromSuperview()
        content.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(content, positioned: .below, relativeTo: nil)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: container.topAnchor),
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor),
        ])

        let current = frame
        var fitted = frameRect(forContentRect: NSRect(origin: .zero, size: content.fittingSize))
        fitted.origin = NSPoint(x: current.minX, y: current.maxY - fitted.height)
        setFrame(constrainFrameRect(fitted, to: screen), display: true)
    }
}

// The setup window: Esc (or ⌘.) presses its close button, so setup hears
// `.closed` once, as from a click on it.
private final class SetupWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) {
        performClose(sender)
    }
}
