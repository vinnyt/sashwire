import SashwireCore
import Testing

@testable import SashwireAppCore

// Where a shared window goes to fill its pane. The display is `main`
// with a 25-point menu bar and a 60-point Dock: windows go in
// (0, 25, 1440, 815).
@Suite("Pane fit")
struct PaneFitTests {
    typealias Fixtures = AppCoreFixtures

    static let display = DisplayInfo(
        id: 1, frame: Fixtures.rect(0, 0, 1440, 900), scale: 2,
        visibleFrame: Fixtures.rect(0, 25, 1440, 815))

    // Window 42, 1440 × 900 points at (100, 100): wider and taller than
    // the visible frame.
    static let window = Fixtures.w42.frame

    @Test("the window gets as many points as the pane has pixels, and stays where it is")
    func sizeFromPane() {
        let frame = PaneFit.frame(
            for: PixelSize(width: 800, height: 460), window: Self.window, on: Self.display)

        #expect(frame == Fixtures.rect(100, 100, 400, 230))
    }

    @Test("on a 1× display a point is a pixel")
    func sizeAtOneX() {
        let display = DisplayInfo(id: 2, frame: Fixtures.rect(1440, 0, 1920, 1080), scale: 1)
        let window = Fixtures.rect(1500, 100, 300, 200)

        let frame = PaneFit.frame(
            for: PixelSize(width: 800, height: 460), window: window, on: display)

        #expect(frame == Fixtures.rect(1500, 100, 800, 460))
    }

    @Test("an odd number of pixels at 2× is a half point, so the pixels still match")
    func halfPoints() {
        let frame = PaneFit.frame(
            for: PixelSize(width: 801, height: 461), window: Self.window, on: Self.display)

        #expect(frame == Fixtures.rect(100, 100, 400.5, 230.5))
    }

    @Test(
        "a window that would reach past the visible frame moves only as far as it must",
        arguments: [
            // Past the right and bottom edges.
            (Fixtures.rect(1200, 700, 100, 100), Fixtures.rect(1040, 610, 400, 230)),
            // Left of the display, and under the menu bar.
            (Fixtures.rect(-50, 0, 100, 100), Fixtures.rect(0, 25, 400, 230)),
            // Past the right edge only.
            (Fixtures.rect(1300, 300, 100, 100), Fixtures.rect(1040, 300, 400, 230)),
        ]
    )
    func movedToFit(window: Rect, expected: Rect) {
        let frame = PaneFit.frame(
            for: PixelSize(width: 800, height: 460), window: window, on: Self.display)

        #expect(frame == expected)
    }

    @Test("a pane larger than the visible frame gives a window as large as it, at its corner")
    func largerThanDisplay() {
        let frame = PaneFit.frame(
            for: PixelSize(width: 4000, height: 3000), window: Self.window, on: Self.display)

        #expect(frame == Fixtures.rect(0, 25, 1440, 815))
    }

    @Test("a pane wider than the visible frame is held to its width alone")
    func widerThanDisplay() {
        let frame = PaneFit.frame(
            for: PixelSize(width: 3000, height: 400), window: Self.window, on: Self.display)

        #expect(frame == Fixtures.rect(0, 100, 1440, 200))
    }

    @Test("with no visible frame known, the display's whole frame counts")
    func wholeDisplayByDefault() {
        let frame = PaneFit.frame(
            for: PixelSize(width: 4000, height: 3000), window: Self.window, on: Fixtures.main)

        #expect(frame == Fixtures.rect(0, 0, 1440, 900))
    }

    @Test(
        "nothing fits a display whose scale or visible frame is unusable, or a window off the map",
        arguments: [
            (
                DisplayInfo(id: 1, frame: Fixtures.rect(0, 0, 1440, 900), scale: 0),
                PaneFitTests.window
            ),
            (
                DisplayInfo(id: 1, frame: Fixtures.rect(0, 0, 1440, 900), scale: .nan),
                PaneFitTests.window
            ),
            (
                DisplayInfo(
                    id: 1, frame: Fixtures.rect(0, 0, 1440, 900), scale: 2,
                    visibleFrame: Fixtures.rect(0, 0, 1440, 0)),
                PaneFitTests.window
            ),
            (
                DisplayInfo(
                    id: 1, frame: Fixtures.rect(0, 0, 1440, 900), scale: 2,
                    visibleFrame: Fixtures.rect(.infinity, 0, 1440, 900)),
                PaneFitTests.window
            ),
            (PaneFitTests.display, Fixtures.rect(.nan, 100, 400, 230)),
        ]
    )
    func unusable(display: DisplayInfo, window: Rect) {
        let frame = PaneFit.frame(
            for: PixelSize(width: 800, height: 460), window: window, on: display)

        #expect(frame == nil)
    }

    @Test("nothing fits a pane with no pixels on a side")
    func emptyPane() {
        let frame = PaneFit.frame(
            for: PixelSize(width: 800, height: 0), window: Self.window, on: Self.display)

        #expect(frame == nil)
    }

    // MARK: - Placing a frame the app chose

    @Test("a frame inside the visible frame stays where it is")
    func placedInside() {
        let frame = Fixtures.rect(100, 100, 400, 230)

        #expect(PaneFit.placed(frame, on: Self.display) == frame)
    }

    @Test("a frame reaching past the visible frame keeps its size and moves in")
    func placedMovedIn() {
        let frame = Fixtures.rect(1200, 700, 600, 400)

        #expect(PaneFit.placed(frame, on: Self.display) == Fixtures.rect(840, 440, 600, 400))
    }

    @Test("a frame larger than the visible frame goes to its top-left corner")
    func placedLarger() {
        let frame = Fixtures.rect(100, 100, 1600, 1000)

        #expect(PaneFit.placed(frame, on: Self.display) == Fixtures.rect(0, 25, 1600, 1000))
    }

    @Test("a frame off the map, or a display without a visible frame, places nothing")
    func placedUnusable() {
        let flat = DisplayInfo(
            id: 1, frame: Fixtures.rect(0, 0, 1440, 900), scale: 2,
            visibleFrame: Fixtures.rect(0, 0, 0, 900))

        #expect(PaneFit.placed(Fixtures.rect(0, .infinity, 400, 230), on: Self.display) == nil)
        #expect(PaneFit.placed(Fixtures.rect(100, 100, 400, 230), on: flat) == nil)
    }
}
