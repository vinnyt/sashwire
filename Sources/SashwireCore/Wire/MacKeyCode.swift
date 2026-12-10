/// Whether a character is typed on its key alone or with Shift.
public enum ShiftLevel: Equatable, Sendable {
    /// The key alone.
    case base

    /// The key with Shift.
    case shifted
}

/// A key on the Mac's keyboard and the level that types a character on it.
public struct MacKey: Equatable, Sendable {
    /// The key's virtual key code.
    public let code: UInt16

    /// Whether the character needs Shift.
    public let level: ShiftLevel
}

/// macOS virtual key codes on the US ANSI layout: the numbers of the
/// `kVK_*` constants in HIToolbox's `Events.h` (macOS SDK).
///
/// Codes name key positions, not characters: on another layout the same
/// code types something else. This is the one copy of the table.
public enum MacKeyCode {
    /// The Q key's code, `kVK_ANSI_Q`.
    public static let ansiQ: UInt16 = 0x0C

    /// The key code of each character typed without Shift. Letters are
    /// lowercase.
    private static let baseKeys: [Unicode.Scalar: UInt16] = [
        "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05, "z": 0x06,
        "x": 0x07, "c": 0x08, "v": 0x09, "b": 0x0B, "q": ansiQ, "w": 0x0D, "e": 0x0E,
        "r": 0x0F, "y": 0x10, "t": 0x11, "o": 0x1F, "u": 0x20, "i": 0x22, "p": 0x23,
        "l": 0x25, "j": 0x26, "k": 0x28, "n": 0x2D, "m": 0x2E,
        "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15, "5": 0x17, "6": 0x16, "7": 0x1A,
        "8": 0x1C, "9": 0x19, "0": 0x1D,
        "=": 0x18, "-": 0x1B, "]": 0x1E, "[": 0x21, "'": 0x27, ";": 0x29, "\\": 0x2A,
        ",": 0x2B, "/": 0x2C, ".": 0x2F, "`": 0x32, " ": 0x31,
    ]

    /// Each character of `shiftedCharacters` is typed with Shift on the key
    /// of the character at the same place in `unshiftedCharacters`.
    private static let shiftedCharacters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ~!@#$%^&*()_+{}|:\"<>?"
    private static let unshiftedCharacters = "abcdefghijklmnopqrstuvwxyz`1234567890-=[]\\;',./"

    private static let unshifted: [Unicode.Scalar: Unicode.Scalar] = Dictionary(
        uniqueKeysWithValues: zip(
            shiftedCharacters.unicodeScalars, unshiftedCharacters.unicodeScalars))

    /// F1 to F20, in order.
    private static let functionKeys: [UInt16] = [
        0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D,
        0x67, 0x6F, 0x69, 0x6B, 0x71, 0x6A, 0x40, 0x4F, 0x50, 0x5A,
    ]

    /// The key that types `character` on the US layout, and whether it
    /// needs Shift; `nil` when no key types it there, such as `é`.
    public static func key(for character: Unicode.Scalar) -> MacKey? {
        if let code = baseKeys[character] {
            return MacKey(code: code, level: .base)
        }
        guard let base = unshifted[character], let code = baseKeys[base] else {
            return nil
        }
        return MacKey(code: code, level: .shifted)
    }

    /// The key code of a named key. Insert is the Mac's Help key.
    public static func code(for key: NamedKey) -> UInt16 {
        key.macKeyCode
    }

    /// The key code of F`number`, for F1 to F20; `nil` for any other
    /// number, as the Mac has no key for it.
    public static func code(forFunction number: Int) -> UInt16? {
        guard (1...functionKeys.count).contains(number) else {
            return nil
        }
        return functionKeys[number - 1]
    }
}

extension NamedKey {
    /// The key's virtual key code. A switch, so a new key can't be left
    /// without one.
    fileprivate var macKeyCode: UInt16 {
        switch self {
        case .enter: 0x24
        case .tab: 0x30
        case .backspace: 0x33
        case .escape: 0x35
        case .delete: 0x75
        case .insert: 0x72
        case .home: 0x73
        case .end: 0x77
        case .pageUp: 0x74
        case .pageDown: 0x79
        case .left: 0x7B
        case .right: 0x7C
        case .down: 0x7D
        case .up: 0x7E
        }
    }
}
