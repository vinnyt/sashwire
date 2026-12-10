import SashwireCore
import Testing

@testable import SashwireAppCore

@Suite("Capture config")
struct CaptureConfigTests {
    typealias Fixtures = AppCoreFixtures

    // The document's crop, and the crop widened to its sheet.
    static let window = CaptureConfig(
        displayID: 1, sourceRect: Fixtures.document, outputSize: PixelSize(width: 800, height: 407))
    static let widened = CaptureConfig(
        displayID: 1, sourceRect: Fixtures.rect(100, 100, 880, 528),
        outputSize: PixelSize(width: 697, height: 418))

    // The viewer sees its own pointer over the terminal. A pointer drawn
    // into the picture adds nothing, and each move of the Mac's pointer
    // (forwarded presses, drags and scrolls) would change the picture and
    // send a new frame.
    @Test("captures leave the pointer out of the picture")
    func pointerIsLeftOut() {
        #expect(CaptureConfig.pointerShown == false)
    }

    @Test("a capture captures the app's every window unless told otherwise")
    func defaultFilterShowsAll() {
        #expect(Self.window.filter == .app(excluding: []))
    }

    @Test("an unchanged configuration needs no update")
    func unchangedNeedsNothing() {
        #expect(Self.window.updates(from: Self.window).isEmpty)
    }

    @Test("a new crop alone updates the crop")
    func cropOnly() {
        #expect(Self.widened.updates(from: Self.window) == [.crop])
    }

    @Test("a new filter alone updates the filter")
    func filterOnly() {
        let next = Self.window.filtered(.app(excluding: [43]))

        #expect(next.updates(from: Self.window) == [.filter])
    }

    // Leaving windows out before the crop widens means they never show.
    @Test("a filter leaving windows out goes on before the crop widens")
    func hidingFilterFirst() {
        let next = Self.widened.filtered(.app(excluding: [43]))

        #expect(next.updates(from: Self.window) == [.filter, .crop])
    }

    // Letting them back in after the crop narrows means they never show.
    @Test("a filter letting every window back in goes on after the crop narrows")
    func showingFilterLast() {
        let current = Self.widened.filtered(.app(excluding: [43]))

        #expect(Self.window.updates(from: current) == [.crop, .filter])
    }

    @Test("capturing the panel hides the window first; showing the window again crops first")
    func panelFilterOrder() {
        let panel = CaptureConfig(
            displayID: 1, sourceRect: Fixtures.rect(300, 150, 400, 300),
            outputSize: PixelSize(width: 800, height: 600), filter: .app(excluding: [42]),
            panel: PanelPicture(canvas: PixelSize(width: 1760, height: 896), left: 480, top: 148))

        #expect(panel.updates(from: Self.window) == [.filter, .crop])
        #expect(Self.window.updates(from: panel) == [.crop, .filter])
    }

    // The panel is drawn into the picture after capture.
    @Test("a new panel picture alone changes nothing in the capture")
    func pictureOnly() {
        let shown = Self.window.filtered(.app(excluding: [42]))
        let moved = CaptureConfig(
            displayID: 1, sourceRect: shown.sourceRect, outputSize: shown.outputSize,
            filter: shown.filter,
            panel: PanelPicture(canvas: PixelSize(width: 900, height: 500), left: 50, top: 46))

        #expect(moved.updates(from: shown).isEmpty)
    }
}
