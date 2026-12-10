import SashwireCore
import Testing

@testable import SashwireAppCore

// While the shared window's Open or Save panel has the focus, every other
// window of the app below the menu level is left out of the capture, by
// number, so no other document or floating window can appear in the
// picture, whatever lies behind the panel, while the panel's menus,
// pop-up lists and completion lists show.
@Suite("Capture tracking: Open and Save panels")
struct CaptureTrackingPanelPictureTests {
    typealias Fixtures = AppCoreFixtures

    static let pane = PixelSize(width: 2000, height: 2000)
    static let panelFrame = Fixtures.rect(300, 150, 400, 300)
    static let alertFrame = Fixtures.rect(340, 150, 320, 160)
    static let openMatch = PanelMatch(kind: .panel, frames: [panelFrame], windowIDs: [90])

    static let document = Fixtures.appWindow(42, Fixtures.document)
    static let panel = Fixtures.appWindow(90, panelFrame, layer: 8)
    static let alert = Fixtures.appWindow(91, alertFrame, layer: 8)

    // A second document of the app, behind the panel and inside the
    // canvas, and a floating panel, such as the Fonts panel, over it.
    static let otherDocument = Fixtures.appWindow(43, Fixtures.rect(250, 120, 600, 400))
    static let fonts = Fixtures.appWindow(60, Fixtures.rect(500, 300, 300, 300), layer: 3)

    // The panel's location pop-up menu, reaching past its bottom edge.
    static let popUp = Fixtures.appWindow(95, Fixtures.rect(400, 200, 250, 400), layer: 101)

    @Test("a focused Open panel is captured without the app's other windows below menu level")
    func panelAlone() throws {
        let listing = [Self.document, Self.otherDocument, Self.fonts, Self.panel]

        let action = CaptureTracking.action(
            current: try Self.window(), snapshot: Self.snapshot(listing: listing),
            pane: Self.pane, panel: Self.openMatch)

        let expected = try Self.panelConfig(frames: [Self.panelFrame], excluding: [42, 43, 60])
        #expect(action == .reconfigure(expected))
    }

    // The part captured grows to the menu reaching past the panel
    // (CAS-110).
    @Test("the panel's menus are captured with it")
    func menusShown() throws {
        let listing = [Self.popUp, Self.document, Self.panel]

        let action = CaptureTracking.action(
            current: try Self.window(), snapshot: Self.snapshot(listing: listing),
            pane: Self.pane, panel: Self.openMatch)

        let expected = try Self.panelConfig(
            frames: [Self.panelFrame, Self.popUp.frame], excluding: [42])
        #expect(action == .reconfigure(expected))
    }

    @Test("a sheet on the panel is captured with it")
    func sheetOnPanel() throws {
        let match = PanelMatch(
            kind: .panel, frames: [Self.alertFrame, Self.panelFrame], windowIDs: [91, 90])

        let action = CaptureTracking.action(
            current: try Self.window(),
            snapshot: Self.snapshot(listing: [Self.alert, Self.document, Self.panel]),
            pane: Self.pane, panel: match)

        let expected = try Self.panelConfig(
            frames: [Self.alertFrame, Self.panelFrame], excluding: [42])
        #expect(action == .reconfigure(expected))
    }

    // Accessibility's frame and the capture's can differ while the panel
    // moves; the number can't.
    @Test("the panel is found in the capture's list by number, wherever it is listed")
    func panelByNumber() throws {
        let moved = Fixtures.appWindow(90, Fixtures.rect(310, 160, 400, 300), layer: 8)
        let lookalike = Fixtures.appWindow(44, Self.panelFrame, layer: 8)

        let action = CaptureTracking.action(
            current: try Self.window(),
            snapshot: Self.snapshot(listing: [lookalike, Self.document, moved]),
            pane: Self.pane, panel: Self.openMatch)

        let expected = try Self.panelConfig(frames: [Self.panelFrame], excluding: [42, 44])
        #expect(action == .reconfigure(expected))
    }

    @Test("a panel whose number Accessibility didn't give is found by its frame")
    func panelByFrame() throws {
        let match = PanelMatch(kind: .panel, frames: [Self.panelFrame])

        let action = CaptureTracking.action(
            current: try Self.window(),
            snapshot: Self.snapshot(listing: [Self.document, Self.otherDocument, Self.panel]),
            pane: Self.pane, panel: match)

        let expected = try Self.panelConfig(frames: [Self.panelFrame], excluding: [42, 43])
        #expect(action == .reconfigure(expected))
    }

    // Accessibility saw the panel before the capture's list did: it joins
    // at a later read.
    @Test("a panel the capture doesn't list yet leaves the window captured alone")
    func unlistedPanel() throws {
        let action = CaptureTracking.action(
            current: try Self.window(), snapshot: Self.snapshot(listing: [Self.document]),
            pane: Self.pane, panel: Self.openMatch)

        #expect(action == .unchanged)
    }

    @Test("the picture returns to the window alone when the panel closes")
    func panelCloses() throws {
        let current = try Self.panelConfig(frames: [Self.panelFrame], excluding: [42])

        let action = CaptureTracking.action(
            current: current, snapshot: Self.snapshot(listing: [Self.document]),
            pane: Self.pane, panel: nil)

        let window = try Self.window()
        #expect(action == .reconfigure(window))
        #expect(window.panel == nil)
        #expect(window.filter == .app(excluding: []))
    }

    @Test("an Open panel that hasn't changed needs no new configuration")
    func panelUnchanged() throws {
        let current = try Self.panelConfig(frames: [Self.panelFrame], excluding: [42])

        let action = CaptureTracking.action(
            current: current, snapshot: Self.snapshot(listing: [Self.document, Self.panel]),
            pane: Self.pane, panel: Self.openMatch)

        #expect(action == .unchanged)
    }

    @Test("a window that moves to another display ends the capture, panel or not")
    func leftDisplay() throws {
        let current = try Self.panelConfig(frames: [Self.panelFrame], excluding: [42])
        let moved = WindowSnapshot(
            frame: Fixtures.rect(1600, 100, 880, 448), displays: [Fixtures.main, Fixtures.right],
            appWindows: [Self.panel])

        let action = CaptureTracking.action(
            current: current, snapshot: moved, pane: Self.pane, panel: Self.openMatch)

        #expect(action == .leftDisplay)
    }

    // The document on the main display, `listed` the app's on-screen
    // windows.
    static func snapshot(listing listed: [AppWindow]) -> WindowSnapshot {
        WindowSnapshot(frame: Fixtures.document, displays: [Fixtures.main], appWindows: listed)
    }

    // The document captured alone.
    static func window() throws -> CaptureConfig {
        try #require(
            CaptureGeometry.configuration(
                window: Fixtures.document, displays: [Fixtures.main], pane: pane))
    }

    // The panel at `frames` captured without windows `excluded`.
    static func panelConfig(frames: [Rect], excluding excluded: [UInt32]) throws -> CaptureConfig {
        let config = try #require(
            CaptureGeometry.panelConfiguration(
                panel: frames, over: Fixtures.document, displays: [Fixtures.main], pane: pane))
        return config.filtered(.app(excluding: excluded))
    }
}
