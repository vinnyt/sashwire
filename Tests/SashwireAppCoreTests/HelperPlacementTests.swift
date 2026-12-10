import SashwireCore
import Testing

@testable import SashwireAppCore

// Anchors, screens and origins are in AppKit space (bottom-left origin,
// y up) unless a test says otherwise. The main screen's visible frame is
// (0, 0, 1440, 875); the helper is 240 × 160 and keeps a 12-point gap.
@Suite("Helper placement")
struct HelperPlacementTests {
    typealias Fixtures = AppCoreFixtures

    private static let helper = Size(width: 240, height: 160)

    // A 1920 × 1080 display left of the main one, its bottom 180 points
    // below the main one's.
    private static let secondary = Fixtures.rect(-1920, -180, 1920, 1080)

    private static func origin(
        beside anchor: Rect?,
        screens: ScreenLayout = Fixtures.layout,
        size: Size = helper
    ) -> Point {
        HelperPlacement.origin(size: size, anchor: anchor, layout: screens)
    }

    // MARK: - Spaces and anchors

    // Window-list bounds (top-left origin, y down) of 50 points below the
    // top of a 900-point primary screen leave 250 points below the window.
    @Test("window-list bounds turn into AppKit's bottom-left space")
    func appKitFrame() {
        let frame = HelperPlacement.appKitFrame(
            Fixtures.rect(100, 50, 715, 600), primaryHeight: 900)

        #expect(frame == Fixtures.rect(100, 250, 715, 600))
    }

    @Test("the anchor is System Settings' largest window")
    func anchorLargestSettings() {
        let settings = [Fixtures.rect(0, 0, 100, 100), Fixtures.rect(10, 10, 715, 600)]

        let anchor = HelperPlacement.anchor(
            settings: settings, setupWindow: Fixtures.rect(480, 300, 480, 300))

        #expect(anchor == Fixtures.rect(10, 10, 715, 600))
    }

    @Test("with no System Settings window the anchor is the setup window")
    func anchorSetupWindow() {
        let setup = Fixtures.rect(480, 300, 480, 300)

        #expect(HelperPlacement.anchor(settings: [], setupWindow: setup) == setup)
    }

    @Test("with neither window there is no anchor")
    func anchorNone() {
        #expect(HelperPlacement.anchor(settings: [], setupWindow: nil) == nil)
    }

    // MARK: - Beside the anchor

    @Test("the helper sits right of the anchor, top-aligned")
    func rightOfSettings() {
        #expect(Self.origin(beside: Fixtures.rect(200, 200, 715, 600)) == Point(x: 927, y: 640))
    }

    @Test("the helper goes left when the right side has no room")
    func leftWhenRightIsFull() {
        #expect(Self.origin(beside: Fixtures.rect(700, 200, 715, 600)) == Point(x: 448, y: 640))
    }

    @Test("with no room either side the helper sits flush with the screen's right edge")
    func screenEdgeWhenNeitherFits() {
        #expect(Self.origin(beside: Fixtures.rect(100, 100, 1300, 700)) == Point(x: 1200, y: 640))
    }

    @Test("the helper never rises above the screen's visible top")
    func clampsToScreenTop() {
        #expect(Self.origin(beside: Fixtures.rect(200, 300, 715, 600)) == Point(x: 927, y: 715))
    }

    // MARK: - Which screen

    @Test("the helper stays on the display holding the anchor")
    func staysOnSecondaryDisplay() {
        let screens = ScreenLayout(
            primaryHeight: 900, visibleFrames: [Fixtures.mainVisible, Self.secondary])

        let origin = Self.origin(beside: Fixtures.rect(-1500, 100, 715, 600), screens: screens)

        #expect(origin == Point(x: -773, y: 540))
    }

    // The anchor's centre (-2000, 400) is left of every screen, but 220
    // points of its width lie on the secondary one.
    @Test("with the anchor's centre off every screen, the most-overlapped screen holds it")
    func mostOverlappedScreen() {
        let screens = ScreenLayout(
            primaryHeight: 900, visibleFrames: [Fixtures.mainVisible, Self.secondary])

        let origin = Self.origin(beside: Fixtures.rect(-2300, 100, 600, 600), screens: screens)

        #expect(origin == Point(x: -1688, y: 540))
    }

    @Test("an anchor off every screen is clamped onto the first one")
    func offScreenAnchorClamped() {
        #expect(Self.origin(beside: Fixtures.rect(5000, 5000, 100, 100)) == Point(x: 1200, y: 715))
    }

    // On a screen shorter than the helper, its title bar and close button
    // stay on screen.
    @Test("a helper taller than the screen keeps its top on screen")
    func tallerThanScreenKeepsTop() {
        let screens = ScreenLayout(
            primaryHeight: 100, visibleFrames: [Fixtures.rect(0, 0, 1440, 100)])

        let origin = Self.origin(beside: Fixtures.rect(200, 20, 300, 60), screens: screens)

        #expect(origin == Point(x: 512, y: -60))
    }

    // MARK: - Without an anchor

    @Test("with no anchor the helper sits in the first screen's top-right corner")
    func noAnchorTopRight() {
        #expect(Self.origin(beside: nil) == Point(x: 1188, y: 703))
    }

    @Test("with no screens the helper sits at the origin")
    func noScreens() {
        let screens = ScreenLayout(primaryHeight: 0, visibleFrames: [])

        #expect(
            Self.origin(beside: Fixtures.rect(200, 200, 715, 600), screens: screens)
                == Point(x: 0, y: 0))
    }
}
