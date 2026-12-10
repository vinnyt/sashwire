import SashwireAppCore
import SashwireCore

// A shared TextEdit document, its Open panel and its Export as PDF sheet,
// which the picture and input take in while one has the app's focus.
extension AppCoreFixtures {
    // TextEdit's document window, number 42, on the main display.
    static let document = rect(100, 100, 880, 448)

    // Its Open panel, taller than the document and reaching below it.
    static let openPanel = rect(300, 150, 586, 488)

    // Its Export as PDF sheet, hanging from its title bar and reaching
    // below it.
    static let exportSheet = rect(190, 128, 700, 500)

    // The sheet as the panel matching finds it.
    static let sheetMatch = PanelMatch(kind: .sheet, frames: [exportSheet])

    // The document on the main display, its sheet listed among the app's
    // on-screen windows.
    static let documentWithSheet = WindowSnapshot(
        frame: document, displays: [main],
        appWindows: [appWindow(42, document), appWindow(78, exportSheet)])

    // Window `id` of the shared app at `frame`, at window level `layer`.
    static func appWindow(_ id: UInt32, _ frame: Rect, layer: Int = 0) -> AppWindow {
        AppWindow(windowID: id, frame: frame, layer: layer)
    }
}
