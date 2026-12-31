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

    // The window's content view: the translucent backdrop fills it, and
    // pages come and go above that. A page isn't inside the backdrop, whose
    // vibrancy would change the text's brightness as a transition ends. A
    // confetti burst plays above the page, so a redraw during the burst
    // doesn't cut it short.
    private let content = NSView()
    private let backdrop = SetupViews.backdrop()

    // The page on screen; nil before the first.
    private var drawn: DrawnPage?

    // The way to it from the page before; nil while the page is still.
    private var transition: SetupTransition?

    // Moves the window, and what its page shows.
    private let glide: SetupGlide

    // Whether a burst is to play once the page is still, also if another
    // page came in between.
    private var celebrates = false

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
        glide = SetupGlide(window: window)
        super.init()
        backdrop.autoresizingMask = [.width, .height]
        content.addSubview(backdrop)
        window.title = SetupText.windowTitle
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.contentView = content
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace]
        window.delegate = self
    }

    /// The window's frame while it is on screen, in AppKit space (points,
    /// bottom-left origin of the primary screen, y up), or the one it is
    /// gliding to; nil otherwise.
    public var frame: Rect? {
        window.isVisible ? Rect(glide.destination) : nil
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
    /// is. Its order and focus don't change. While it is on screen it goes
    /// from the old page to the new in one movement: a finished step ticks
    /// off and closes as the next one opens. A page that celebrates then
    /// plays a short confetti burst over the window. With Reduce Motion on,
    /// the page changes at once, without a burst.
    public func update(_ page: SetupPage) {
        let places = transition?.places ?? [:]
        endTransition()
        celebrates = celebrates || page.celebrates
        let next = SetupPageView.make(page, target: self, action: #selector(chose(_:)))
        guard let old = drawn, window.isVisible, !Self.reducesMotion else {
            glide.finish()
            drawn?.view.removeFromSuperview()
            drawn = next
            window.pin(next.view, above: backdrop)
            window.setFrame(window.frame(fitting: next.view, from: window.frame), display: true)
            celebrate()
            return
        }

        drawn = next
        old.view.setAccessibilityHidden(true)
        window.pin(next.view, above: old.view)
        content.layoutSubtreeIfNeeded()
        let transition = SetupTransition(from: old, to: next, starting: places)
        window.pin(transition.stage, above: next.view)
        self.transition = transition
        glide.change(
            to: window.frame(fitting: next.view, from: glide.destination), showing: transition
        ) { [weak self] in
            self?.endTransition()
            transition.hop()
            self?.celebrate()
        }
    }

    // Leaves only the page on screen, as it stays.
    private func endTransition() {
        transition?.end()
        transition = nil
    }

    private func celebrate() {
        if celebrates {
            ConfettiBurst.play(over: content)
        }

        celebrates = false
    }

    /// Moves the window's bottom-left corner to `origin`, in AppKit space
    /// (bottom-left origin, y up): it glides there, unless Reduce Motion is
    /// on.
    public func move(to origin: Point) {
        let corner = NSPoint(x: origin.x, y: origin.y)
        guard !Self.reducesMotion else {
            window.setFrameOrigin(corner)
            return
        }

        glide.move(to: corner)
    }

    private static var reducesMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// Closes the window. Sends no `.closed`.
    public func close() {
        events = nil
        window.close()
    }

    /// Sends `.closed` when the person closed the window.
    public func windowWillClose(_ notification: Notification) {
        glide.finish()
        endTransition()
        events?(.closed)
    }

    // The person pressed `sender`. A button of the page that is leaving no
    // longer counts.
    @objc private func chose(_ sender: ChoiceButton) {
        guard let drawn, sender.isDescendant(of: drawn.view) else {
            return
        }

        events?(.chose(sender.choice))
    }
}

extension NSWindow {
    // Shows `content` in the content view in place of `old`, pinned to its
    // top-left corner and below anything else there (a running confetti
    // burst stays on top), and resizes the window to fit it, keeping the
    // window's top-left corner where it is, then lets AppKit keep the new
    // frame on the window's screen.
    func fitContent(_ content: NSView, replacing old: NSView?) {
        old?.removeFromSuperview()
        pin(content, above: nil)
        setFrame(frame(fitting: content, from: frame), display: true)
    }

    // Adds `content` to the content view, pinned to its top-left corner:
    // just above `other`, or below everything there.
    fileprivate func pin(_ content: NSView, above other: NSView?) {
        guard let container = contentView else {
            return
        }

        content.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(content, positioned: other == nil ? .below : .above, relativeTo: other)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: container.topAnchor),
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor),
        ])
    }

    // The frame that fits `content` with the top-left corner of `current`,
    // as AppKit keeps it on the window's screen.
    fileprivate func frame(fitting content: NSView, from current: NSRect) -> NSRect {
        var fitted = frameRect(forContentRect: NSRect(origin: .zero, size: content.fittingSize))
        fitted.origin = NSPoint(x: current.minX, y: current.maxY - fitted.height)
        return constrainFrameRect(fitted, to: screen)
    }
}

// The setup window: Esc (or ⌘.) presses its close button, so setup hears
// `.closed` once, as from a click on it.
private final class SetupWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) {
        performClose(sender)
    }
}
