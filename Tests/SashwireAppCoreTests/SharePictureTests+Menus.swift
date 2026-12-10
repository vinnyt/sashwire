import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension SharePictureTests {
    // The window's picture changes as menus open and close, and the share
    // follows it before the capture changes: frames still in flight of the
    // configuration before keep its mapping, told apart by their size.
    @Suite("Share picture: menus")
    struct Menus {
        // The 8 × 4 window, and it widened over a menu to 12 × 4.
        static let window = SharePictureTests.windowConfig
        static let widened = CaptureConfig(
            displayID: 1, sourceRect: Fixtures.rect(0, 0, 12, 4),
            outputSize: PixelSize(width: 12, height: 4))

        @Test("a frame in flight of the share's first configuration keeps it until a new one comes")
        func firstConfigInFlight() async {
            let picture = SharePicture(backdrops: FakeBackdrops(), start: Self.window)
            await picture.reconfigure(Self.widened)

            let old = await picture.picture(of: Self.frame(1, width: 8))
            let new = await picture.picture(of: Self.frame(2, width: 12))
            let late = await picture.picture(of: Self.frame(3, width: 8))

            #expect(old?.config == Self.window)
            #expect(new?.config == Self.widened)
            #expect(late?.config == Self.widened)
        }

        @Test("as a menu closes, a frame in flight of the widened picture keeps its mapping")
        func widenedInFlight() async {
            let picture = SharePicture(backdrops: FakeBackdrops(), start: Self.window)
            await picture.reconfigure(Self.widened)
            await picture.reconfigure(Self.window)

            let old = await picture.picture(of: Self.frame(1, width: 12))
            let new = await picture.picture(of: Self.frame(2, width: 8))

            #expect(old?.config == Self.widened)
            #expect(new?.config == Self.window)
        }

        // CAS-110 review 1, Minor 5: a submenu opening as its menu opened,
        // before a frame of either came; only the last change was kept.
        @Test("after two quick changes, frames in flight of each keep their mapping, in order")
        func twoChangesInFlight() async {
            let submenu = CaptureConfig(
                displayID: 1, sourceRect: Fixtures.rect(0, 0, 16, 4),
                outputSize: PixelSize(width: 16, height: 4))
            let picture = SharePicture(backdrops: FakeBackdrops(), start: Self.window)
            await picture.reconfigure(Self.widened)
            await picture.reconfigure(submenu)

            var configs: [CaptureConfig?] = []
            for (sequence, width) in [(1, 8), (2, 12), (3, 8), (4, 16), (5, 12)] {
                configs.append(
                    await picture.picture(of: Self.frame(UInt64(sequence), width: width))?.config)
            }

            #expect(configs == [Self.window, Self.widened, submenu, submenu, submenu])
        }

        // CAS-110 review 2, Minor 1 (H2): a menu opened and closed before a
        // frame of the widened picture came; an old frame of the window
        // emptied the list, and the widened one then mapped as the window.
        @Test("a frame of the current size keeps later changes in flight")
        func changedBackInFlight() async {
            let picture = SharePicture(backdrops: FakeBackdrops(), start: Self.window)
            await picture.reconfigure(Self.widened)
            await picture.reconfigure(Self.window)

            var configs: [CaptureConfig?] = []
            for (sequence, width) in [(1, 8), (2, 12), (3, 8), (4, 12)] {
                configs.append(
                    await picture.picture(of: Self.frame(UInt64(sequence), width: width))?.config)
            }

            #expect(configs == [Self.window, Self.widened, Self.window, Self.window])
        }

        // A panel's frames are told from the window's by `reconfigure`'s
        // order instead (`ShareController`).
        @Test("whether the picture shows a panel")
        func showsPanel() async {
            let picture = SharePicture(backdrops: FakeBackdrops(), start: Self.window)
            let before = await picture.showsPanel
            await picture.reconfigure(SharePictureTests.panelConfig)
            let during = await picture.showsPanel
            await picture.reconfigure(Self.window)

            #expect(!before)
            #expect(during)
            #expect(await !picture.showsPanel)
        }

        // A 4-row frame of window 42, `width` wide.
        static func frame(_ sequence: UInt64, width: Int) -> Frame {
            SharePictureTests.frame(sequence, width: width, height: 4, byte: 0x40)
        }
    }
}
