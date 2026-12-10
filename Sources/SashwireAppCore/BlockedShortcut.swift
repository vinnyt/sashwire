import SashwireCore

/// A shortcut never posted: `keyCode` with at least `modifiers` held.
struct BlockedShortcut: Equatable {
    /// The key's virtual key code.
    let keyCode: UInt16

    /// The modifiers that make it the shortcut; more may be held.
    let modifiers: Modifiers
}
