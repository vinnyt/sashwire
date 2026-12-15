import SashwireAppCore
import SashwireCore

/// A `WindowResizing` for several windows, each a `FakeResizer`: every
/// call goes to the resizer of the window it names. A window with no
/// resizer is never found, and a write to it finds it gone.
public final class FakeWindowResizers: WindowResizing {
    private let resizers: [UInt32: FakeResizer]

    /// Answers for each window ID in `resizers` through its resizer.
    public init(_ resizers: [UInt32: FakeResizer]) {
        self.resizers = resizers
    }

    /// What `target`'s resizer reads; nil when it has none.
    public func frame(of target: FocusTarget) async -> AXWindowFrame? {
        await resizers[target.windowID]?.frame(of: target)
    }

    /// What `target`'s resizer writes; `.gone` when it has none.
    public func setFrame(_ frame: Rect, of target: FocusTarget) async -> WindowWrite {
        await resizers[target.windowID]?.setFrame(frame, of: target) ?? .gone
    }

    /// What `target`'s resizer writes; `.gone` when it has none.
    public func setOrigin(_ origin: Point, of target: FocusTarget) async -> WindowWrite {
        await resizers[target.windowID]?.setOrigin(origin, of: target) ?? .gone
    }
}
