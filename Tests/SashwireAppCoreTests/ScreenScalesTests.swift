import SashwireCore
import Testing

@testable import SashwireAppCore

// A built-in Retina screen, and a 1× one to its right.
private let builtIn = Rect(origin: Point(x: 0, y: 0), size: Size(width: 1512, height: 982))
private let external = Rect(origin: Point(x: 1512, y: 0), size: Size(width: 1920, height: 1080))

// Sessions read the screens' scales from the cache, never from AppKit:
// a password prompt can hold the main thread for as long as it is up.
@Suite("Screen scales")
struct ScreenScalesTests {
    // The app fills the cache before its server starts, so no session
    // reads it empty; were one to, it gets what a display no screen shows
    // gets.
    @Test("before the first fill no scale is known, so every display is left out")
    func emptyBeforeFill() {
        let cache = ScreenScaleCache()

        #expect(cache.current().displayInfo(id: 1, frame: builtIn) == nil)
    }

    @Test("a display gets the scale of the screen showing it")
    func scaleOfItsScreen() {
        let cache = ScreenScaleCache()
        cache.update([ScreenScale(displayID: 1, scale: 2), ScreenScale(displayID: 2, scale: 1)])

        let screens = cache.current()

        #expect(
            screens.displayInfo(id: 1, frame: builtIn)
                == DisplayInfo(id: 1, frame: builtIn, scale: 2))
        #expect(
            screens.displayInfo(id: 2, frame: external)
                == DisplayInfo(id: 2, frame: external, scale: 1))
    }

    // AppKit measures from the primary screen's bottom-left corner, y up:
    // the built-in screen's 37-point menu bar is at its top, and the
    // external one's 80-point Dock at its bottom.
    @Test("a display gets its screen's visible frame, turned to global points")
    func visibleFrameOfItsScreen() {
        let cache = ScreenScaleCache()
        cache.update([
            ScreenScale(
                displayID: 1, scale: 2,
                appKitVisibleFrame: Rect(
                    origin: Point(x: 0, y: 0), size: Size(width: 1512, height: 945)),
                primaryHeight: 982),
            ScreenScale(
                displayID: 2, scale: 1,
                appKitVisibleFrame: Rect(
                    origin: Point(x: 1512, y: -18), size: Size(width: 1920, height: 1000)),
                primaryHeight: 982),
        ])

        let screens = cache.current()

        #expect(
            screens.displayInfo(id: 1, frame: builtIn)?.visibleFrame
                == Rect(origin: Point(x: 0, y: 37), size: Size(width: 1512, height: 945)))
        #expect(
            screens.displayInfo(id: 2, frame: external)?.visibleFrame
                == Rect(origin: Point(x: 1512, y: 0), size: Size(width: 1920, height: 1000)))
    }

    @Test("a screen whose visible frame isn't known leaves the display's whole frame")
    func visibleFrameUnknown() {
        let cache = ScreenScaleCache()
        cache.update([ScreenScale(displayID: 1, scale: 2)])

        #expect(cache.current().displayInfo(id: 1, frame: builtIn)?.visibleFrame == builtIn)
    }

    @Test("a display no screen shows is left out: its scale is unknown")
    func unknownDisplayLeftOut() {
        let cache = ScreenScaleCache()
        cache.update([ScreenScale(displayID: 1, scale: 2)])

        #expect(cache.current().displayInfo(id: 2, frame: external) == nil)
    }

    @Test("the first screen showing a display gives its scale")
    func firstScreenWins() {
        let cache = ScreenScaleCache()
        cache.update([ScreenScale(displayID: 1, scale: 2), ScreenScale(displayID: 1, scale: 1)])

        #expect(cache.current().displayInfo(id: 1, frame: builtIn)?.scale == 2)
    }

    // As after a screen is unplugged and another's resolution changes.
    @Test("a refill replaces every scale read before")
    func refillReplaces() {
        let cache = ScreenScaleCache()
        cache.update([ScreenScale(displayID: 1, scale: 2), ScreenScale(displayID: 2, scale: 1)])

        cache.update([ScreenScale(displayID: 1, scale: 1)])

        let screens = cache.current()
        #expect(screens.displayInfo(id: 1, frame: builtIn)?.scale == 1)
        #expect(screens.displayInfo(id: 2, frame: external) == nil)
    }
}
