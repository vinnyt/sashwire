import SashwireCore
import Testing

@testable import SashwireAppCore

extension HelperPlacementTests {
    // Where the setup window goes when macOS's windows cover it. It is
    // 480 × 300 at (480, 300), in AppKit space, unless a test says
    // otherwise.
    @Suite("Setup window placement")
    struct Clear {
        private static let setup = Fixtures.rect(480, 300, 480, 300)

        private static func origin(
            of window: Rect = setup, avoiding others: [Rect],
            screens: ScreenLayout = Fixtures.layout
        ) -> Point? {
            HelperPlacement.clearOrigin(of: window, avoiding: others, layout: screens)
        }

        @Test("a window nothing covers stays")
        func clearStays() {
            #expect(Self.origin(avoiding: [Fixtures.rect(970, 300, 400, 300)]) == nil)
            #expect(Self.origin(avoiding: []) == nil)
        }

        // Left, right and above don't clear it: only below does.
        @Test("a covered window goes to the nearest clear place")
        func nearestClearPlace() {
            #expect(
                Self.origin(avoiding: [Fixtures.rect(490, 407, 461, 181)]) == Point(x: 480, y: 95))
        }

        // Right of System Settings, and below the helper that is there.
        @Test("it clears every window at once")
        func clearsAll() {
            let settings = Fixtures.rect(200, 225, 715, 600)
            let helper = Fixtures.rect(927, 500, 240, 160)

            #expect(Self.origin(avoiding: [settings, helper]) == Point(x: 927, y: 188))
        }

        @Test("with no clear place it goes where it is covered least")
        func leastCovered() {
            #expect(
                Self.origin(avoiding: [Fixtures.rect(200, 0, 1240, 875)]) == Point(x: 12, y: 300))
        }

        @Test("with nowhere better it stays")
        func nowhereBetter() {
            #expect(Self.origin(avoiding: [Fixtures.rect(0, 0, 1440, 875)]) == nil)
        }

        @Test("it stays on its own screen")
        func ownScreen() {
            let screens = ScreenLayout(
                primaryHeight: 900,
                visibleFrames: [Fixtures.mainVisible, Fixtures.rect(-1920, -180, 1920, 1080)])

            let origin = Self.origin(
                of: Fixtures.rect(-1000, 300, 480, 300),
                avoiding: [Fixtures.rect(-1100, 250, 700, 400)], screens: screens)

            #expect(origin == Point(x: -1000, y: -62))
        }

        @Test("with no screens it stays")
        func noScreens() {
            let screens = ScreenLayout(primaryHeight: 0, visibleFrames: [])

            #expect(Self.origin(avoiding: [Self.setup], screens: screens) == nil)
        }
    }
}
