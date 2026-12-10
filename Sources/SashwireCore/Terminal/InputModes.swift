// What the terminal can send while a window is shown, as the probe found
// it: which keyboard protocol and which mouse coordinates.

/// How the terminal reports keys.
public enum KeyboardProtocol: Equatable, Sendable {
    /// The Kitty keyboard protocol: every key as an escape code, with its
    /// release.
    case kitty

    /// Bytes and legacy escape sequences, with no releases.
    case legacy
}

/// The unit of the positions in SGR mouse reports.
public enum MouseEncoding: Equatable, Sendable {
    /// Pixels (SGR-pixel, mode 1016).
    case pixels

    /// 1-based cells.
    case cells
}

/// The input modes a show turns on.
public struct InputModes: Equatable, Sendable {
    /// How keys are reported.
    public let keyboard: KeyboardProtocol

    /// How mouse positions are reported.
    public let mouse: MouseEncoding

    /// Modes with `keyboard` keys and `mouse` positions.
    public init(keyboard: KeyboardProtocol, mouse: MouseEncoding) {
        self.keyboard = keyboard
        self.mouse = mouse
    }
}
