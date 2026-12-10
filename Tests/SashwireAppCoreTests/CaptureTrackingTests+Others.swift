import SashwireCore
import Testing

@testable import SashwireAppCore

// While a sheet widens the picture past the shared window, the app's
// other windows that would show in the widened crop are left out of the
// capture: only the window, its sheets, the menus that count and what
// lies wholly over them show. Since CAS-110 that holds at any level: a
// tooltip or status window reaching past them is left out too.
@Suite("Capture tracking: other windows")
struct CaptureTrackingOtherWindowsTests {
    typealias Fixtures = AppCoreFixtures

    static let pane = PixelSize(width: 800, height: 460)

    // The crop widened to the sheet: (100, 100) to (980, 628).
    static let document = Fixtures.appWindow(42, Fixtures.document)
    static let sheet = Fixtures.appWindow(78, Fixtures.exportSheet)

    @Test(
        "another window of the app reaching into the widened crop is left out",
        arguments: [
            ("a second document inside the crop", Fixtures.appWindow(43, rect(110, 560, 300, 60))),
            ("an inspector", Fixtures.appWindow(44, rect(900, 400, 200, 300), layer: 3)),
            ("a modal panel", Fixtures.appWindow(45, rect(120, 560, 100, 50), layer: 8)),
            ("the desktop's icons", Fixtures.appWindow(46, rect(0, 0, 1440, 900), layer: -20)),
            (
                "a main-menu-level window",
                Fixtures.appWindow(50, rect(105, 560, 200, 300), layer: 24)
            ),
            ("a status-level window", Fixtures.appWindow(51, rect(105, 560, 80, 20), layer: 25)),
            ("a tooltip", Fixtures.appWindow(54, rect(105, 560, 80, 20), layer: 200)),
        ] as [(String, AppWindow)])
    func otherWindowLeftOut(_: String, other: AppWindow) throws {
        let action = Self.action(listing: [Self.document, Self.sheet, other])

        #expect(action == .reconfigure(try Self.widened(excluding: [other.windowID])))
    }

    @Test(
        "a window that can only show over the window or the sheet stays in",
        arguments: [
            // An open menu (level 101) widens the picture instead
            // (CaptureTrackingTests+Menus.swift).
            (
                "a tooltip inside the sheet",
                Fixtures.appWindow(51, rect(300, 300, 80, 20), layer: 200)
            ),
            ("a pop-up inside the sheet", Fixtures.appWindow(52, rect(300, 300, 100, 100))),
            ("a window inside the document", Fixtures.appWindow(53, rect(150, 150, 200, 200))),
        ] as [(String, AppWindow)])
    func shownWindowStays(_: String, other: AppWindow) throws {
        let action = Self.action(listing: [Self.document, Self.sheet, other])

        #expect(action == .reconfigure(try Self.widened(excluding: [])))
    }

    @Test("windows left out are listed by number, lowest first")
    func excludedSorted() throws {
        let first = Fixtures.appWindow(61, Self.rect(110, 560, 50, 50))
        let second = Fixtures.appWindow(60, Self.rect(910, 560, 50, 50))

        let action = Self.action(listing: [second, Self.document, first, Self.sheet])

        #expect(action == .reconfigure(try Self.widened(excluding: [60, 61])))
    }

    @Test("with no sheet, no window is left out")
    func noSheetNoneLeftOut() throws {
        let other = Fixtures.appWindow(43, Self.rect(110, 560, 300, 60))
        let current = try Self.widened(excluding: [43])

        let action = CaptureTracking.action(
            current: current,
            snapshot: WindowSnapshot(
                frame: Fixtures.document, displays: [Fixtures.main],
                appWindows: [Self.document, other]),
            pane: Self.pane)

        let window = try #require(
            CaptureGeometry.configuration(
                window: Fixtures.document, displays: [Fixtures.main], pane: Self.pane))
        #expect(window.filter == .app(excluding: []))
        #expect(action == .reconfigure(window))
    }

    // The action for the document captured alone, its sheet focused, with
    // `listing` the app's on-screen windows.
    static func action(listing: [AppWindow]) -> TrackingAction {
        let current = CaptureGeometry.configuration(
            window: Fixtures.document, displays: [Fixtures.main], pane: pane)
        return CaptureTracking.action(
            current: current ?? CaptureConfig.unplaced,
            snapshot: WindowSnapshot(
                frame: Fixtures.document, displays: [Fixtures.main], appWindows: listing),
            pane: pane, panel: Fixtures.sheetMatch)
    }

    // The document captured with its sheet, leaving out `excluded`.
    static func widened(excluding excluded: [UInt32]) throws -> CaptureConfig {
        let config = try #require(
            CaptureGeometry.configuration(
                window: Fixtures.document, displays: [Fixtures.main], pane: pane,
                including: [Fixtures.exportSheet]))
        return config.filtered(.app(excluding: excluded))
    }

    static func rect(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> Rect {
        Fixtures.rect(x, y, width, height)
    }
}

extension CaptureConfig {
    // A configuration no test expects: stands in for one that couldn't be
    // made, so the expectation fails rather than the test crashing.
    fileprivate static let unplaced = CaptureConfig(
        displayID: 0, sourceRect: AppCoreFixtures.rect(0, 0, 1, 1),
        outputSize: PixelSize(width: 1, height: 1))
}
