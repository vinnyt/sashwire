import SashwireCore
import Testing

@testable import SashwireAppCore

// Which of the shared app's on-screen windows, as the tracker reads them
// (`WindowSnapshot.appWindows`), are its open menus that count: those
// from the pop-up menu level up to below the help level that overlap or
// touch the shared window (with its sheets, or its Open panel), or a menu
// that counts. The list holds the app's windows only, so another app's
// menu never counts.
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

        #expect(Self.counted([menu, Self.document]) == [menu])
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

        #expect(Self.counted([other, Self.document]).isEmpty)
    }

    @Test("the menus are given in the list's order")
    func listedOrder() {
        let submenu = Self.window(51, layer: 101, frame: Fixtures.rect(1150, 500, 200, 350))
        let menu = Self.window(50, layer: 101)

        #expect(Self.counted([submenu, menu, Self.document]) == [submenu, menu])
    }

    // Another document's context menu, opened at the Mac, would show what
    // it offers for that document's selection.
    @Test("a menu touching neither the window nor a menu that counts doesn't count")
    func farMenu() {
        let elsewhere = Self.window(50, layer: 101, frame: Fixtures.rect(1100, 100, 250, 300))

        #expect(Self.counted([elsewhere, Self.document]).isEmpty)
    }

    // A submenu opens beside its menu, which may lie past the window, and
    // a submenu of it beside that.
    @Test("a submenu of a menu that counts counts, however far from the window")
    func submenuChain() {
        let menu = Self.window(50, layer: 101)
        let submenu = Self.window(51, layer: 101, frame: Fixtures.rect(1150, 500, 200, 350))
        let deeper = Self.window(52, layer: 101, frame: Fixtures.rect(1352, 700, 80, 190))

        let counted = Self.counted([deeper, submenu, menu, Self.document])

        #expect(counted == [deeper, submenu, menu])
    }

    @Test(
        "a menu within the touching distance of the window counts; one further off doesn't",
        arguments: [(984.0, true), (985.0, false)])
    func touchingDistance(left: Double, counts: Bool) {
        let beside = Self.window(50, layer: 101, frame: Fixtures.rect(left, 300, 200, 200))

        #expect(Self.counted([beside, Self.document]) == (counts ? [beside] : []))
    }

    @Test("a menu touching a sheet or the panel counts")
    func touchingAnchor() {
        let popUp = Self.window(50, layer: 101, frame: Fixtures.rect(600, 600, 200, 250))

        let counted = OpenMenus.counted(
            in: [popUp, Self.document], touching: [Fixtures.document, Fixtures.exportSheet])

        #expect(counted == [popUp])
    }

    // The app's Window menu, opened at the Mac from the menu bar, away
    // from the document.
    @Test("the app's main menu at the menu bar doesn't count")
    func mainMenuBar() {
        let windowMenu = Self.window(50, layer: 101, frame: Fixtures.rect(1100, 25, 220, 300))

        #expect(Self.counted([windowMenu, Self.document]).isEmpty)
    }

    // The menus among `windows` that count with the document alone.
    static func counted(_ windows: [AppWindow]) -> [AppWindow] {
        OpenMenus.counted(in: windows, touching: [Fixtures.document])
    }

    // Window `id` of the app at level `layer`, by default reaching past
    // the document's bottom-right corner.
    static func window(
        _ id: UInt32, layer: Int, frame: Rect = Fixtures.rect(900, 450, 250, 300)
    ) -> AppWindow {
        Fixtures.appWindow(id, frame, layer: layer)
    }
}
