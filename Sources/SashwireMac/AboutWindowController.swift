import AppKit
import SashwireAppCore
import SwiftUI

/// The About window: one window, which shows an `AboutPage` on the setup
/// window's translucent backdrop and sends the links chosen in it.
///
/// It is sized to its content and can't be resized. Each `present`
/// draws the page afresh, centres the window, activates Sashwire and
/// makes it key; a page that celebrates plays the setup window's
/// confetti over it, unless Reduce Motion is on. Esc closes it as its
/// close button does.
@MainActor
public final class AboutWindowController: NSObject, NSWindowDelegate, AboutWindowShowing {
    private static let style: NSWindow.StyleMask = [.titled, .closable, .fullSizeContentView]

    private let window: NSWindow

    // The window's content view. The page sits inside it; the confetti
    // plays on it, above the page.
    private let backdrop: NSView

    // The page on screen; nil before the first.
    private var pageView: NSView?

    // Where the person's actions go; set by `present`.
    private var events: (@MainActor (AboutWindowEvent) -> Void)?

    /// An About window, not yet on screen. Its title is hidden, as the
    /// page shows the app's name, but VoiceOver still reads it.
    override public init() {
        window = AboutWindow(
            contentRect: .zero, styleMask: Self.style, backing: .buffered, defer: true)
        backdrop = SetupViews.backdrop()
        super.init()
        window.title = AboutContent.windowTitle
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.contentView = backdrop
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace]
        window.delegate = self
    }

    /// Shows `page`, centred, focused and in front. Chosen links and the
    /// window's closing go to `events`.
    public func present(
        _ page: AboutPage, events: @escaping @MainActor (AboutWindowEvent) -> Void
    ) {
        self.events = events
        let view = AboutView(page: page, icon: NSApp.applicationIconImage) { [weak self] address in
            self?.events?(.choseLink(address))
        }
        // The page reaches under the transparent title bar, as the setup
        // window's does: its own top inset clears the window's buttons,
        // and the glow fills the bar.
        let content = NSHostingView(rootView: view)
        content.safeAreaRegions = []
        window.fitContent(content, replacing: pageView)
        pageView = content
        window.center()
        bringForward()
        if page.celebrates {
            ConfettiBurst.play(over: backdrop)
        }
    }

    /// Activates Sashwire and brings the window to the front, key.
    public func bringForward() {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    /// Drops the page, then sends `.closed`: the person closed the
    /// window. A page left in the hidden window would keep its glow
    /// drifting; `present` draws a new one on every open.
    public func windowWillClose(_ notification: Notification) {
        pageView?.removeFromSuperview()
        pageView = nil
        events?(.closed)
    }
}

// The About window: Esc (or ⌘.) presses its close button.
private final class AboutWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) {
        performClose(sender)
    }
}
