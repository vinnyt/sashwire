import AppKit
import SashwireAppCore

/// The system menu bar's status items, `NSStatusBar.system`. Each item it
/// makes is as wide as what it shows, and macOS puts it where it puts a
/// new item.
public struct SystemStatusBar: StatusItemMaking {
    /// The system menu bar's status items.
    public init() {}

    /// A new item of variable length.
    public func makeItem() -> SystemStatusItem {
        SystemStatusItem(NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength))
    }
}

/// An `NSStatusItem`, with its place's settings passed straight through.
/// `StatusMenu` draws its button and its menu.
@MainActor
public final class SystemStatusItem: StatusItemSettings {
    // Each of AppKit's behaviors beside Sashwire's name for it.
    private static let behaviors: [(StatusItemBehavior, NSStatusItem.Behavior)] = [
        (.removalAllowed, .removalAllowed), (.terminationOnRemoval, .terminationOnRemoval),
    ]

    /// The item itself, for its button and its menu.
    let item: NSStatusItem

    init(_ item: NSStatusItem) {
        self.item = item
    }

    /// The item's `autosaveName`.
    public var autosaveName: String? {
        get { item.autosaveName }
        set { item.autosaveName = newValue }
    }

    /// The item's `behavior`, option by option.
    public var behavior: StatusItemBehavior {
        get {
            Self.behaviors.reduce(into: []) { behavior, pair in
                if item.behavior.contains(pair.1) {
                    behavior.insert(pair.0)
                }
            }
        }
        set {
            item.behavior = Self.behaviors.reduce(into: []) { behavior, pair in
                if newValue.contains(pair.0) {
                    behavior.insert(pair.1)
                }
            }
        }
    }

    /// The item's `isVisible`.
    public var isVisible: Bool {
        get { item.isVisible }
        set { item.isVisible = newValue }
    }
}
