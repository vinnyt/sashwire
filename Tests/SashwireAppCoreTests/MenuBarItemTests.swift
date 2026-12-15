import SashwireTestSupport
import Testing

@testable import SashwireAppCore

// How Sashwire's menu bar item is made: named at once, and nothing else
// about its place set (docs/research/2026-12-12-menu-bar-icon.md).
@MainActor
@Suite("Menu bar item")
struct MenuBarItemTests {
    @Test("Sashwire makes its menu bar item through the status bar")
    func madeByBar() {
        let bar = FakeStatusBar()

        let item = MenuBarItem.make(on: bar)

        #expect(bar.items.count == 1)
        #expect(bar.items.first === item)
    }

    // A place someone chose by ⌘-dragging is kept under the item's name.
    // Item-0 is the name AppKit chooses itself for an app's first item, so
    // a place saved before this keeps working.
    @Test("the item is named Item-0 as it is made")
    func named() {
        let item = MenuBarItem.make(on: FakeStatusBar())

        #expect(item.autosaveName == "Item-0")
    }

    // The icon shows what is shared, so ⌘-dragging must not remove it.
    @Test("the item's behavior stays empty, so dragging it out can't remove it")
    func behaviorEmpty() {
        let item = MenuBarItem.make(on: FakeStatusBar())

        #expect(item.behavior.isEmpty)
    }

    // macOS documents no way to choose the place or to learn it's hidden,
    // so the name is all Sashwire sets: no behavior, no visibility.
    @Test("nothing about the item's place is set but its name")
    func onlyNameSet() {
        let item = MenuBarItem.make(on: FakeStatusBar())

        #expect(item.changes == [.autosaveName("Item-0")])
    }
}
