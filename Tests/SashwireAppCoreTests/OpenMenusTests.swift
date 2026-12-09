import SashwireCore
import Testing

@testable import SashwireAppCore

// Which of the shared app's on-screen windows, as the tracker reads them
// (`WindowSnapshot.appWindows`), are its open menus: those from the
// pop-up menu level up to below the help level. The list holds the app's
// windows only, so another app's menu never counts.
@Suite("Open menus")
struct OpenMenusTests {
    typealias Fixtures = AppCoreFixtures

    static let document = Fixtures.appWindow(42, Fixtures.document)

    @Test(
        "a window of the app from the pop-up menu level up to below the help level is a menu",
        arguments: [
            ("a context menu, pop-up button list or submenu", 101),
            ("an overlay-level list", 102),
            ("just below the help level", 199),
        ] as [(String, Int)])
    func menuLevels(_: String, layer: Int) {
        let menu = Self.window(50, layer: layer)

        #expect(OpenMenus.frames(in: [menu, Self.document]) == [menu.frame])
    }

    @Test(
        "a window of the app at another level is no menu",
        arguments: [
            ("a document", 0),
            ("a floating panel", 3),
            ("a modal panel", 8),
            ("the main menu's level", 24),
            ("a status item", 25),
            ("a tooltip", 200),
            ("a drag image", 500),
        ] as [(String, Int)])
    func otherLevels(_: String, layer: Int) {
        let other = Self.window(50, layer: layer)

        #expect(OpenMenus.frames(in: [other, Self.document]).isEmpty)
    }

    @Test("the menus are given in the list's order")
    func listedOrder() {
        let submenu = Self.window(51, layer: 101, frame: Fixtures.rect(1150, 500, 200, 350))
        let menu = Self.window(50, layer: 101)

        let frames = OpenMenus.frames(in: [submenu, menu, Self.document])

        #expect(frames == [submenu.frame, menu.frame])
    }

    // Window `id` of the app at level `layer`, by default reaching past
    // the document's bottom-right corner.
    static func window(
        _ id: UInt32, layer: Int, frame: Rect = Fixtures.rect(900, 450, 250, 300)
    ) -> AppWindow {
        Fixtures.appWindow(id, frame, layer: layer)
    }
}
