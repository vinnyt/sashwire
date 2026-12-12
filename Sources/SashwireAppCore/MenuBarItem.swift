// The protocols Sashwire's menu bar item is made through. SashwireMac
// adapts AppKit's status bar; tests use the fakes in SashwireTestSupport.

/// What dragging a menu bar item out of the menu bar does, as
/// `NSStatusItem.Behavior` says.
public struct StatusItemBehavior: OptionSet, Sendable {
    /// Holding ⌘ and dragging the item out of the menu bar removes it.
    public static let removalAllowed = StatusItemBehavior(rawValue: 1 << 0)

    /// Removing it quits the app. Implies `removalAllowed`.
    public static let terminationOnRemoval = StatusItemBehavior(rawValue: 1 << 1)

    /// The options as bits.
    public let rawValue: Int

    /// The options whose bits are set in `rawValue`.
    public init(rawValue: Int) {
        self.rawValue = rawValue
    }
}

/// What AppKit lets an app set about its menu bar item's place and whether
/// it shows: `NSStatusItem`'s `autosaveName`, `behavior` and `isVisible`,
/// which mean the same here.
@MainActor
public protocol StatusItemSettings: AnyObject {
    /// The name AppKit saves and restores the item's settings under; nil
    /// for the name AppKit chooses itself.
    var autosaveName: String? { get set }

    /// What dragging the item out of the menu bar does.
    var behavior: StatusItemBehavior { get set }

    /// Whether the item is in the menu bar. True also while macOS hides it
    /// for lack of room.
    var isVisible: Bool { get set }
}

/// The menu bar's status items.
@MainActor
public protocol StatusItemMaking<Item> {
    /// The items it makes.
    associatedtype Item: StatusItemSettings

    /// A new item, as wide as what it shows, wherever macOS puts a new
    /// one.
    func makeItem() -> Item
}

/// How Sashwire makes its menu bar item, and what it sets about its place.
///
/// macOS documents no way for an app to choose where its item goes, or to
/// learn that the notch or a full menu bar hides it
/// (docs/research/2026-12-12-menu-bar-icon.md). So Sashwire sets only the
/// item's name, at once, to AppKit's own name for an app's first item:
/// a place someone chose by ⌘-dragging is kept under it, and a change in
/// AppKit's naming can't lose it. The behavior stays empty, so ⌘-dragging
/// can't remove the icon that shows sharing, and the visibility stays as
/// AppKit has it. Nothing reads or writes AppKit's saved place, removes
/// the item, or guesses whether it shows.
public enum MenuBarItem {
    /// The item's name: the one AppKit chooses itself for an app's first
    /// item, so a place saved before Sashwire set one stays.
    public static let autosaveName = "Item-0"

    /// A new item from `bar`, named `autosaveName` before anything else is
    /// done with it.
    @MainActor
    public static func make<Bar: StatusItemMaking>(on bar: Bar) -> Bar.Item {
        let item = bar.makeItem()
        item.autosaveName = autosaveName
        return item
    }
}
