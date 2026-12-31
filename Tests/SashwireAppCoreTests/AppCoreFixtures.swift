import Foundation
import SashwireAppCore
import SashwireCore

// Windows and displays the app-core tests list, place and capture.
enum AppCoreFixtures {
    // Sashwire.app's own bundle ID, which is never listed.
    static let ownBundleID = "org.vinnyt.sashwire"

    // Safari's window 42, "GitHub", 1440 × 900 points at (100, 100).
    static let w42 = window(id: 42)

    // The main display: 1440 × 900 points at the origin, Retina.
    static let main = DisplayInfo(id: 1, frame: rect(0, 0, 1440, 900), scale: 2)

    // A 1920 × 1080 display to the right of `main`.
    static let right = DisplayInfo(id: 2, frame: rect(1440, 0, 1920, 1080), scale: 1)

    // A 1920 × 1080 display to the left of `main`, 180 points higher.
    static let left = DisplayInfo(id: 2, frame: rect(-1920, -180, 1920, 1080), scale: 1)

    // `main`'s visible frame in AppKit space (bottom-left origin, y up):
    // all of it but the 25-point menu bar.
    static let mainVisible = rect(0, 0, 1440, 875)

    // The screens setup sees: `main` alone, as AppKit reports it.
    static let layout = ScreenLayout(primaryHeight: 900, visibleFrames: [mainVisible])

    // Notes, as the scanner finds it in /System/Applications.
    static let notesBundle = ScannedBundle(
        folder: .system,
        fileName: "Notes.app",
        url: URL(fileURLWithPath: "/System/Applications/Notes.app"),
        bundleID: "com.apple.Notes",
        displayName: "Notes",
        bundleName: nil
    )

    // The Mac setup runs on: user v on "Vs-Mac", Sashwire.app in
    // ~/Applications, running as process 4321.
    static let host = HostFacts(
        userName: "v",
        localHostName: "Vs-Mac",
        homeDirectory: "/Users/v",
        bundlePath: "/Users/v/Applications/Sashwire.app",
        processID: 4321,
        controlPermission: .accessibility
    )

    // A window on layer 0, on screen unless `place` says where it is;
    // every other field can be changed.
    static func window(
        id: UInt32,
        layer: Int = 0,
        pid: Int32 = 100,
        bundleID: String = "com.apple.Safari",
        appName: String = "Safari",
        title: String? = "GitHub",
        frame: Rect = rect(100, 100, 1440, 900),
        place: WindowPlace? = nil
    ) -> CatalogWindow {
        CatalogWindow(
            id: id,
            layer: layer,
            appPID: pid,
            bundleID: bundleID,
            appName: appName,
            title: title,
            frame: frame,
            place: place
        )
    }

    // The rectangle `width` × `height` with its top-left corner at `x`, `y`.
    static func rect(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> Rect {
        Rect(origin: Point(x: x, y: y), size: Size(width: width, height: height))
    }
}
