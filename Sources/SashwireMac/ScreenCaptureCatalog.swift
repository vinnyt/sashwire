import CoreGraphics
import SashwireAppCore
import SashwireCore
@preconcurrency import ScreenCaptureKit

/// The windows ScreenCaptureKit can capture, as catalog entries.
public struct ScreenCaptureCatalog: WindowCatalog {
    /// A catalog that asks ScreenCaptureKit each time it is read.
    public init() {}

    /// The on-screen windows ScreenCaptureKit reports, in its order, but
    /// those no app owns, which a catalog entry can't describe.
    /// `CatalogFilter` decides which of them are listed.
    public func windows() async throws(CatalogError) -> [CatalogWindow] {
        let content = try await ShareableContent.onScreen()
        return content.windows.compactMap(Self.catalogWindow)
    }

    // `window` as a catalog entry. Nil when no app owns it: an entry
    // always names its app, and a capture includes the windows of the
    // shared window's app.
    private static func catalogWindow(_ window: SCWindow) -> CatalogWindow? {
        guard let app = window.owningApplication else {
            return nil
        }

        return CatalogWindow(
            id: window.windowID,
            layer: window.windowLayer,
            appPID: app.processID,
            bundleID: app.bundleIdentifier,
            appName: app.applicationName,
            title: window.title,
            frame: Rect(window.frame),
            isOnScreen: window.isOnScreen
        )
    }
}

// ScreenCaptureKit's shareable content, read the same way by the catalog,
// the reader and the capture service.
enum ShareableContent {
    // The windows on screen now, without the desktop's own windows.
    static func onScreen() async throws(CatalogError) -> SCShareableContent {
        do {
            return try await SCShareableContent.excludingDesktopWindows(
                true, onScreenWindowsOnly: true)
        } catch {
            throw CatalogError(screenCaptureError: error)
        }
    }
}

extension CatalogError {
    // `error` from ScreenCaptureKit, read by its stream error code. An
    // error from elsewhere is `.failed`.
    init(screenCaptureError error: any Error) {
        guard let streamError = error as? SCStreamError else {
            self = .failed
            return
        }

        self.init(streamErrorCode: streamError.code.rawValue)
    }
}

extension CaptureError {
    // `error` from ScreenCaptureKit, read as `CatalogError` reads it, case
    // for case.
    init(screenCaptureError error: any Error) {
        self.init(CatalogError(screenCaptureError: error))
    }
}

extension Rect {
    // `rect`, in the same unit and space.
    init(_ rect: CGRect) {
        self.init(
            origin: Point(x: Double(rect.origin.x), y: Double(rect.origin.y)),
            size: Size(width: Double(rect.size.width), height: Double(rect.size.height))
        )
    }
}

extension CGRect {
    // `rect`, in the same unit and space.
    init(_ rect: Rect) {
        self.init(
            x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
    }
}
