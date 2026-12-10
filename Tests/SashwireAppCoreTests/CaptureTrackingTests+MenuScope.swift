import SashwireCore
import Testing

@testable import SashwireAppCore

// Only the menus that count (`OpenMenus`) grow the picture: another
// document's menu, or the app's main menu, opened at the Mac, neither
// grows it nor shows in it. A grown picture leaves out every other window
// of the app reaching past the window and its sheets, whatever its level,
// and keeps its size while a menu stays open.
extension CaptureTrackingMenusTests {
    // A second document beside the shared one, and its context menu.
    static let otherDocument = Fixtures.appWindow(43, Fixtures.rect(1100, 100, 300, 300))
    static let otherMenu = Fixtures.rect(1200, 200, 200, 250)

    @Test("another document's menu neither grows the picture nor shows in it")
    func otherDocumentMenu() throws {
        let alone = Self.snapshot(listing: [
            Self.menuWindow(Self.otherMenu, 51), Self.document, Self.otherDocument,
        ])
        let withOurs = Self.snapshot(listing: [
            Self.menuWindow(Self.otherMenu, 51), Self.menuWindow(Self.menu), Self.document,
            Self.otherDocument,
        ])

        let unchanged = CaptureTracking.action(
            current: try Self.window(), snapshot: alone, pane: Self.pane)
        let grown = CaptureTracking.action(
            current: try Self.window(), snapshot: withOurs, pane: Self.pane)

        #expect(unchanged == .unchanged)
        #expect(grown == .reconfigure(try Self.widened(by: [Self.menu], excluding: [43, 51])))
    }

    @Test("the app's main menu at the menu bar doesn't grow the picture")
    func mainMenuBar() throws {
        let windowMenu = Self.menuWindow(Fixtures.rect(1100, 25, 220, 300))

        let action = CaptureTracking.action(
            current: try Self.window(),
            snapshot: Self.snapshot(listing: [windowMenu, Self.document]),
            pane: Self.pane)

        #expect(action == .unchanged)
    }

    // It would show through the menu's transparent corners, and for a
    // moment once the menu closes.
    @Test("a window of the app wholly inside a menu past the window is left out")
    func windowInsideMenu() throws {
        let inside = Fixtures.appWindow(44, Fixtures.rect(1000, 600, 100, 100))
        let listed = Self.snapshot(listing: [Self.menuWindow(Self.menu), Self.document, inside])

        let action = CaptureTracking.action(
            current: try Self.window(), snapshot: listed, pane: Self.pane)

        #expect(action == .reconfigure(try Self.widened(by: [Self.menu], excluding: [44])))
    }

    @Test(
        "a window of the app at any level that isn't a menu, reaching past the window, is left out",
        arguments: [
            ("a main-menu-level window", 24),
            ("a status-level window", 25),
            ("a tooltip", 200),
            ("a drag image", 500),
        ] as [(String, Int)])
    func highWindowLeftOut(_: String, layer: Int) throws {
        let high = Fixtures.appWindow(44, Fixtures.rect(150, 600, 200, 40), layer: layer)
        let listed = Self.snapshot(listing: [Self.menuWindow(Self.menu), Self.document, high])

        let action = CaptureTracking.action(
            current: try Self.window(), snapshot: listed, pane: Self.pane)

        #expect(action == .reconfigure(try Self.widened(by: [Self.menu], excluding: [44])))
    }

    // Each re-scale moves the menu's items under a dragging pointer.
    @Test("while a menu stays open, a submenu closing leaves the picture as it is")
    func keepsSizeWhileOpen() throws {
        let action = CaptureTracking.action(
            current: try Self.widened(by: [Self.submenu, Self.menu]),
            snapshot: Self.snapshot(listing: [Self.menuWindow(Self.menu), Self.document]),
            pane: Self.pane)

        #expect(action == .unchanged)
    }

    @Test("another document's menu neither grows the panel's picture nor shows in it")
    func otherDocumentMenuOverPanel() throws {
        let elsewhere = Self.menuWindow(Fixtures.rect(800, 500, 200, 250), 51)
        let current = try Self.panelPicture(of: [Self.panelFrame], excluding: [42])

        let action = CaptureTracking.action(
            current: current, snapshot: Self.snapshot(listing: [elsewhere] + Self.panelListing),
            pane: Self.panelPane, panel: Self.openMatch)

        #expect(
            action
                == .reconfigure(try Self.panelPicture(of: [Self.panelFrame], excluding: [42, 51])))
    }

    @Test("while a panel's menu stays open, its submenu closing leaves the picture as it is")
    func panelKeepsSizeWhileOpen() throws {
        let popUp = Fixtures.rect(400, 200, 250, 400)
        let submenu = Fixtures.rect(650, 300, 200, 300)
        let current = try Self.panelPicture(of: [Self.panelFrame, popUp, submenu], excluding: [42])

        let action = CaptureTracking.action(
            current: current,
            snapshot: Self.snapshot(listing: [Self.menuWindow(popUp)] + Self.panelListing),
            pane: Self.panelPane, panel: Self.openMatch)

        #expect(action == .unchanged)
    }

    // The Open panel captured with `frames` (the panel's and its menus'),
    // leaving out `excluded`.
    static func panelPicture(of frames: [Rect], excluding excluded: [UInt32]) throws
        -> CaptureConfig
    {
        try #require(
            CaptureGeometry.panelConfiguration(
                panel: frames, over: Fixtures.document, displays: [Fixtures.main],
                pane: panelPane)
        ).filtered(.app(excluding: excluded))
    }
}
