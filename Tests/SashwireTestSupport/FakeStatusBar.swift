import SashwireAppCore

/// A `StatusItemMaking` that keeps every item it makes. Nothing reaches
/// the menu bar.
@MainActor
public final class FakeStatusBar: StatusItemMaking {
    /// Every item made, in order.
    public private(set) var items: [FakeStatusItem] = []

    /// A status bar that has made nothing yet.
    public init() {}

    /// A new item, as AppKit makes one; kept in `items`.
    public func makeItem() -> FakeStatusItem {
        let item = FakeStatusItem()
        items.append(item)
        return item
    }
}

/// A `StatusItemSettings` that starts as AppKit makes an item, with no
/// name of the app's, an empty behavior and visible, and records every
/// setting changed, in order.
@MainActor
public final class FakeStatusItem: StatusItemSettings {
    /// One setting changed, to the value given.
    public enum Change: Equatable, Sendable {
        /// `autosaveName` was set.
        case autosaveName(String?)

        /// `behavior` was set.
        case behavior(StatusItemBehavior)

        /// `isVisible` was set.
        case isVisible(Bool)
    }

    /// Every change so far, in order.
    public private(set) var changes: [Change] = []

    /// The name it was given, if any.
    public var autosaveName: String? {
        didSet { changes.append(.autosaveName(autosaveName)) }
    }

    /// Its behavior: empty until set.
    public var behavior: StatusItemBehavior = [] {
        didSet { changes.append(.behavior(behavior)) }
    }

    /// Whether it is in the menu bar: true until set.
    public var isVisible = true {
        didSet { changes.append(.isVisible(isVisible)) }
    }
}
