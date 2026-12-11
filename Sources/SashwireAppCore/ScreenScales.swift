import SashwireCore
import Synchronization

/// A screen's display ID and pixels per point, as AppKit reports it.
public struct ScreenScale: Equatable, Sendable {
    /// The display the screen shows.
    public let displayID: UInt32

    /// Pixels per point, such as 2 on a Retina display.
    public let scale: Double

    /// The part of the screen windows go in, without the menu bar and the
    /// Dock, in global points; nil when it isn't known.
    public let visibleFrame: Rect?

    /// The screen showing display `displayID` at `scale` pixels per point.
    public init(displayID: UInt32, scale: Double) {
        self.displayID = displayID
        self.scale = scale
        visibleFrame = nil
    }

    /// The screen showing display `displayID` at `scale` pixels per point,
    /// whose visible frame AppKit gives as `appKitVisibleFrame`: measured
    /// from the bottom-left corner of the primary screen, `primaryHeight`
    /// points tall, y up.
    public init(
        displayID: UInt32, scale: Double, appKitVisibleFrame: Rect, primaryHeight: Double
    ) {
        self.displayID = displayID
        self.scale = scale

        // Global points measure from the primary screen's top-left corner,
        // y down: a frame's top is the primary screen's height less its
        // AppKit top.
        let appKitTop = appKitVisibleFrame.origin.y + appKitVisibleFrame.size.height
        visibleFrame = Rect(
            origin: Point(x: appKitVisibleFrame.origin.x, y: primaryHeight - appKitTop),
            size: appKitVisibleFrame.size)
    }
}

/// The screens' scales as one fill of `ScreenScaleCache` read them.
public struct ScreenScales: Equatable, Sendable {
    private let screens: [ScreenScale]

    // The scales of `screens`, in AppKit's order.
    init(_ screens: [ScreenScale]) {
        self.screens = screens
    }

    /// Display `id`, covering `frame`, at the scale and with the visible
    /// frame of the first screen showing it. Nil when no screen shows it:
    /// its scale is unknown, so it is left out of the displays a window
    /// can be captured on.
    public func displayInfo(id: UInt32, frame: Rect) -> DisplayInfo? {
        guard let screen = screens.first(where: { $0.displayID == id }) else {
            return nil
        }

        return DisplayInfo(
            id: id, frame: frame, scale: screen.scale, visibleFrame: screen.visibleFrame)
    }
}

/// The screens' scales, kept for sessions to read without the main actor.
/// AppKit reads its screens only on the main thread, which an
/// administrator password prompt holds for as long as it is up; a session
/// waiting on it would stop showing and following windows.
///
/// The app fills it on the main actor at launch, before its server
/// starts, and again whenever the screens change. Until the first fill no
/// scale is known, so every display is left out, as one no screen shows
/// is.
public final class ScreenScaleCache: Sendable {
    private let screens = Mutex<[ScreenScale]>([])

    /// A cache that knows no scale yet.
    public init() {}

    /// Replaces every scale with `screens`, as AppKit reports them now.
    public func update(_ screens: [ScreenScale]) {
        self.screens.withLock { $0 = screens }
    }

    /// The scales of the last fill.
    public func current() -> ScreenScales {
        ScreenScales(screens.withLock { $0 })
    }
}
