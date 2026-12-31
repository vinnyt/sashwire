import SashwireAppCore
import SashwireCore

/// A `DragHelperShowing` that records where the panel is shown and moved,
/// and how often it is closed. A test closes it as the person would with
/// `pressClose()`.
@MainActor
public final class FakeDragHelper: DragHelperShowing {
    /// The panel's size, in points.
    public private(set) var size: Size

    /// The size `explain` gives the panel, in points; nil leaves it as it
    /// is.
    public var explainedSize: Size?

    /// Every text `explain` was given.
    public private(set) var texts: [HelperText] = []

    /// Every origin `show` was given, in AppKit space (bottom-left origin,
    /// y up).
    public private(set) var shown: [Point] = []

    /// Every origin `move` was given, in AppKit space (bottom-left origin,
    /// y up).
    public private(set) var moves: [Point] = []

    /// How many times `close()` was called.
    public private(set) var closeCount = 0

    private let screens: ScreenLayout

    // The `onClose` of the panel showing now; nil while none shows.
    private var onClose: (@MainActor () -> Void)?

    /// A panel of `size` on the screens `layout`.
    public init(size: Size = Size(width: 240, height: 160), layout: ScreenLayout) {
        self.size = size
        screens = layout
    }

    /// The screens given at init.
    public func layout() -> ScreenLayout {
        screens
    }

    /// Records `text` and takes `explainedSize`, if set.
    public func explain(_ text: HelperText) {
        texts.append(text)
        size = explainedSize ?? size
    }

    /// Records `origin` and keeps `onClose` for `pressClose()`.
    public func show(at origin: Point, onClose: @escaping @MainActor () -> Void) {
        shown.append(origin)
        self.onClose = onClose
    }

    /// Records `origin`.
    public func move(to origin: Point) {
        moves.append(origin)
    }

    /// Counts the call. Never runs `onClose`.
    public func close() {
        closeCount += 1
        onClose = nil
    }

    /// Closes the panel with its close button, as the person would: runs
    /// the `onClose` given to `show`, once. Does nothing while no panel
    /// shows.
    public func pressClose() {
        let action = onClose
        onClose = nil
        action?()
    }
}
