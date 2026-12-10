import SashwireCore

// The limits on the keys and text an `InputState` posts.
extension InputState {
    /// The most UTF-16 units of text a key event carries (CGEvent's limit).
    static let maxTextUnits = 20

    /// The key code text-only keys are posted on.
    static let textKeyCode: UInt16 = 0

    /// Lock Screen (Ctrl-Cmd-Q), Log Out (Shift-Cmd-Q, and Opt-Shift-Cmd-Q
    /// which skips the dialog) and Force Quit (Opt-Cmd-Esc): a remote Mac
    /// can't be unlocked or logged back in from the terminal. Matched by
    /// US key position, which assumes the Mac uses a US layout.
    static let blocked: [BlockedShortcut] = [
        BlockedShortcut(keyCode: MacKeyCode.ansiQ, modifiers: [.control, .command]),
        BlockedShortcut(keyCode: MacKeyCode.ansiQ, modifiers: [.shift, .command]),
        BlockedShortcut(keyCode: MacKeyCode.code(for: .escape), modifiers: [.option, .command]),
    ]

    /// The modifier keys' own codes, `kVK_RightCommand` to `kVK_Function`.
    /// Never posted, so a posted key can't change the system's modifier
    /// state beyond the flags the blocked check sees.
    static let modifierKeyCodes: ClosedRange<UInt16> = 0x36...0x3F
}
