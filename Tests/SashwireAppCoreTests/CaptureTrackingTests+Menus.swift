import SashwireCore
import Testing

@testable import SashwireAppCore

// While the app has menus open that reach past the window (and its
// sheets, or past its Open panel), the picture widens to cover them, the
// app's other windows reaching past it left out, and it returns to the
// window's once they close. The menus are the app's windows at the pop-up
// menu level (101) in the tracker's read (`OpenMenus`).
@Suite("Capture tracking: open menus")
struct CaptureTrackingMenusTests {
    typealias Fixtures = AppCoreFixtures

    static let pane = PixelSize(width: 800, height: 460)

    // A context menu opened near the document's bottom-right corner,
    // (980, 548), reaching past it, and a submenu of it further right.
    static let menu = Fixtures.rect(900, 450, 250, 300)
    static let submenu = Fixtures.rect(1150, 500, 200, 350)

    static let document = Fixtures.appWindow(42, Fixtures.document)

    // The app's menu window at `frame`, numbered `id`.
    static func menuWindow(_ frame: Rect, _ id: UInt32 = 50) -> AppWindow {
        Fixtures.appWindow(id, frame, layer: 101)
    }

    @Test("a menu past the window's bottom-right widens the picture to cover it")
    func menuWidens() throws {
        let action = CaptureTracking.action(
            current: try Self.window(),
            snapshot: Self.snapshot(listing: [Self.menuWindow(Self.menu), Self.document]),
            pane: Self.pane)

        #expect(action == .reconfigure(try Self.widened(by: [Self.menu])))
    }

    @Test("closing the menu returns the window's picture")
    func menuCloses() throws {
        let action = CaptureTracking.action(
            current: try Self.widened(by: [Self.menu]), snapshot: Self.snapshot(),
            pane: Self.pane)

        #expect(action == .reconfigure(try Self.window()))
    }

    @Test("a submenu widens the picture further")
    func submenuWidens() throws {
        let action = CaptureTracking.action(
            current: try Self.widened(by: [Self.menu]),
            snapshot: Self.snapshot(listing: [
                Self.menuWindow(Self.submenu, 51), Self.menuWindow(Self.menu), Self.document,
            ]),
            pane: Self.pane)

        #expect(action == .reconfigure(try Self.widened(by: [Self.submenu, Self.menu])))
    }

    // Another document would show in the widened picture's corner.
    @Test("another window of the app reaching past the widened picture is left out")
    func otherWindowLeftOut() throws {
        let other = Fixtures.appWindow(43, Fixtures.rect(110, 560, 300, 60))
        let listed = Self.snapshot(listing: [Self.menuWindow(Self.menu), Self.document, other])

        let action = CaptureTracking.action(
            current: try Self.window(), snapshot: listed, pane: Self.pane)

        #expect(action == .reconfigure(try Self.widened(by: [Self.menu], excluding: [43])))
    }

    @Test("a menu inside the window changes nothing")
    func menuInsideUnchanged() throws {
        let other = Fixtures.appWindow(43, Fixtures.rect(110, 560, 300, 60))
        let inside = Fixtures.rect(200, 200, 200, 150)

        let action = CaptureTracking.action(
            current: try Self.window(),
            snapshot: Self.snapshot(listing: [Self.menuWindow(inside), Self.document, other]),
            pane: Self.pane)

        #expect(action == .unchanged)
    }

    @Test("a menu mostly on another display doesn't widen the picture")
    func menuOnOtherDisplay() throws {
        let elsewhere = Fixtures.rect(1400, 100, 250, 300)
        let snapshot = WindowSnapshot(
            frame: Fixtures.document, displays: [Fixtures.main, Fixtures.right],
            appWindows: [Self.menuWindow(elsewhere), Self.document])

        let action = CaptureTracking.action(
            current: try Self.window(), snapshot: snapshot, pane: Self.pane)

        #expect(action == .unchanged)
    }

    @Test("a menu of a sheet widens the picture to the window, the sheet and the menu")
    func sheetMenu() throws {
        let popUp = Fixtures.rect(600, 500, 200, 250)
        let snapshot = Self.snapshot(
            listing: [
                Self.menuWindow(popUp), Self.document, Fixtures.appWindow(78, Fixtures.exportSheet),
            ])

        let action = CaptureTracking.action(
            current: try Self.window(), snapshot: snapshot, pane: Self.pane,
            panel: Fixtures.sheetMatch)

        let expected = try #require(
            CaptureGeometry.configuration(
                window: Fixtures.document, displays: [Fixtures.main], pane: Self.pane,
                including: [Fixtures.exportSheet, popUp]))
        #expect(action == .reconfigure(expected))
    }

    // The document on the main display, `listed` the app's windows.
    static func snapshot(listing listed: [AppWindow] = [document]) -> WindowSnapshot {
        WindowSnapshot(frame: Fixtures.document, displays: [Fixtures.main], appWindows: listed)
    }

    // The document captured alone.
    static func window() throws -> CaptureConfig {
        try #require(
            CaptureGeometry.configuration(
                window: Fixtures.document, displays: [Fixtures.main], pane: pane))
    }

    // The document captured with `menus`, leaving out `excluded`.
    static func widened(by menus: [Rect], excluding excluded: [UInt32] = []) throws
        -> CaptureConfig
    {
        let config = try #require(
            CaptureGeometry.configuration(
                window: Fixtures.document, displays: [Fixtures.main], pane: pane,
                including: menus))
        return config.filtered(.app(excluding: excluded))
    }
}

// The Open panel's menus: one reaching past the panel grows the part of
// the picture captured, which stays centred.
extension CaptureTrackingMenusTests {
    static let panelPane = PixelSize(width: 2000, height: 2000)
    static let panelFrame = Fixtures.rect(300, 150, 400, 300)
    static let openMatch = PanelMatch(kind: .panel, frames: [panelFrame], windowIDs: [90])
    static let panelWindow = Fixtures.appWindow(90, panelFrame, layer: 8)

    @Test("a panel's menu reaching past the panel grows the captured part to cover it")
    func panelMenuGrows() throws {
        let popUp = Fixtures.rect(400, 200, 250, 400)

        let action = CaptureTracking.action(
            current: try Self.window(),
            snapshot: Self.snapshot(listing: [Self.menuWindow(popUp)] + Self.panelListing),
            pane: Self.panelPane, panel: Self.openMatch)

        let expected = try #require(
            CaptureGeometry.panelConfiguration(
                panel: [Self.panelFrame, popUp], over: Fixtures.document,
                displays: [Fixtures.main], pane: Self.panelPane))
        #expect(action == .reconfigure(expected.filtered(.app(excluding: [42]))))
    }

    @Test("a panel's menu inside the panel leaves the panel's picture as it is")
    func panelMenuInside() throws {
        let popUp = Fixtures.rect(400, 200, 150, 200)
        let current = try #require(
            CaptureGeometry.panelConfiguration(
                panel: [Self.panelFrame], over: Fixtures.document, displays: [Fixtures.main],
                pane: Self.panelPane)
        ).filtered(.app(excluding: [42]))

        let action = CaptureTracking.action(
            current: current,
            snapshot: Self.snapshot(listing: [Self.menuWindow(popUp)] + Self.panelListing),
            pane: Self.panelPane, panel: Self.openMatch)

        #expect(action == .unchanged)
    }

    static let panelListing = [document, panelWindow]
}
