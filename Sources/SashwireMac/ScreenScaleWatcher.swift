import AppKit
import SashwireAppCore
import SashwireCore

/// Keeps a `ScreenScaleCache` filled from AppKit's screens, their scales
/// and visible frames: read once on `start()`, then again each time the
/// screens change (`NSApplication.didChangeScreenParametersNotification`).
/// AppKit is read on the main thread only; sessions read the cache.
@MainActor
public final class ScreenScaleWatcher {
    // An `NSScreen`'s `deviceDescription` key for its display ID.
    private static let screenNumberKey = NSDeviceDescriptionKey("NSScreenNumber")

    private let cache: ScreenScaleCache

    // The screen-change observer, kept for the app's life.
    private var observer: (any NSObjectProtocol)?

    /// A watcher that fills `cache`.
    public init(cache: ScreenScaleCache) {
        self.cache = cache
    }

    /// Fills the cache now, then refills it whenever the screens change.
    public func start() {
        Self.fill(cache)
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil,
            queue: .main
        ) { [cache] _ in
            // Delivered on the main queue, which the main actor runs on.
            MainActor.assumeIsolated { Self.fill(cache) }
        }
    }

    private static func fill(_ cache: ScreenScaleCache) {
        cache.update(screenScales())
    }

    // Each screen's display ID, pixels per point and visible frame, in
    // AppKit's order. The first screen is the primary one, which AppKit
    // measures from.
    private static func screenScales() -> [ScreenScale] {
        let primaryHeight = Double(NSScreen.screens.first?.frame.height ?? 0)
        return NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[screenNumberKey] as? NSNumber else {
                return nil
            }

            return ScreenScale(
                displayID: number.uint32Value, scale: screen.backingScaleFactor,
                appKitVisibleFrame: Rect(screen.visibleFrame), primaryHeight: primaryHeight)
        }
    }
}
