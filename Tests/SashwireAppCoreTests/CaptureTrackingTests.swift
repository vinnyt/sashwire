import SashwireAppCore
import SashwireCore
import Testing

@Suite("Capture tracking")
struct CaptureTrackingTests {
    typealias Fixtures = AppCoreFixtures

    private static let pane = PixelSize(width: 800, height: 460)

    // Window 42 where it was when capture started, on the main display.
    private static let start = WindowSnapshot(frame: Fixtures.w42.frame, displays: [Fixtures.main])

    @Test("a window that hasn't moved, in a pane that hasn't changed, needs nothing")
    func sameSnapshotUnchanged() throws {
        let action = CaptureTracking.action(
            current: try Self.current(), snapshot: Self.start, pane: Self.pane)

        #expect(action == .unchanged)
    }

    @Test("a window that is gone was closed")
    func goneWindowClosed() throws {
        let action = CaptureTracking.action(
            current: try Self.current(), snapshot: nil, pane: Self.pane)

        #expect(action == .closed)
    }

    @Test("a window that moved on its display is captured where it is now")
    func movedWindowReconfigured() throws {
        let moved = Fixtures.rect(200, 100, 1440, 900)

        let action = CaptureTracking.action(
            current: try Self.current(),
            snapshot: WindowSnapshot(frame: moved, displays: [Fixtures.main]),
            pane: Self.pane
        )

        let expected = try #require(
            CaptureGeometry.configuration(
                window: moved, displays: [Fixtures.main], pane: Self.pane))
        #expect(expected.sourceRect.size == Size(width: 1240, height: 800))
        #expect(action == .reconfigure(expected))
    }

    @Test("a window now mostly on another display has left the captured one")
    func otherDisplayLeft() throws {
        let snapshot = WindowSnapshot(
            frame: Fixtures.rect(1500, 100, 1440, 900), displays: [Fixtures.main, Fixtures.right])

        let action = CaptureTracking.action(
            current: try Self.current(), snapshot: snapshot, pane: Self.pane)

        #expect(action == .leftDisplay)
    }

    @Test("a window on no display has left the captured one")
    func noDisplayLeft() throws {
        let snapshot = WindowSnapshot(
            frame: Fixtures.rect(5000, 5000, 800, 600), displays: [Fixtures.main])

        let action = CaptureTracking.action(
            current: try Self.current(), snapshot: snapshot, pane: Self.pane)

        #expect(action == .leftDisplay)
    }

    @Test("a resized pane is filled at its new size")
    func resizedPaneReconfigured() throws {
        let pane = PixelSize(width: 1000, height: 580)

        let action = CaptureTracking.action(
            current: try Self.current(), snapshot: Self.start, pane: pane)

        let expected = try #require(
            CaptureGeometry.configuration(
                window: Fixtures.w42.frame, displays: [Fixtures.main], pane: pane))
        #expect(expected.outputSize == PixelSize(width: 971, height: 580))
        #expect(action == .reconfigure(expected))
    }

    @Test("a sheet that opens widens the capture to cover the window and the sheet")
    func openedSheetWidens() throws {
        let action = CaptureTracking.action(
            current: try Self.document(), snapshot: Fixtures.documentWithSheet, pane: Self.pane,
            panel: Fixtures.sheetMatch)

        #expect(action == .reconfigure(try Self.document(with: [Fixtures.exportSheet])))
    }

    @Test("a sheet that closed returns the capture to the window alone")
    func closedSheetNarrows() throws {
        let action = CaptureTracking.action(
            current: try Self.document(with: [Fixtures.exportSheet]),
            snapshot: Fixtures.documentWithSheet, pane: Self.pane, panel: nil)

        #expect(action == .reconfigure(try Self.document()))
    }

    @Test("a sheet still open, in a window that hasn't moved, needs nothing")
    func openSheetUnchanged() throws {
        let action = CaptureTracking.action(
            current: try Self.document(with: [Fixtures.exportSheet]),
            snapshot: Fixtures.documentWithSheet, pane: Self.pane, panel: Fixtures.sheetMatch)

        #expect(action == .unchanged)
    }

    // How the TextEdit document is captured on the main display into an
    // 800 × 460 pane, with `sheets` if given.
    private static func document(with sheets: [Rect] = []) throws -> CaptureConfig {
        try #require(
            CaptureGeometry.configuration(
                window: Fixtures.document, displays: [Fixtures.main], pane: pane,
                including: sheets))
    }

    // How window 42 is captured on the main display into an 800 × 460 pane.
    private static func current() throws -> CaptureConfig {
        try #require(
            CaptureGeometry.configuration(
                window: Fixtures.w42.frame, displays: [Fixtures.main], pane: pane))
    }
}
