/// The type byte that follows the length field of every wire message.
///
/// Raw values are part of the protocol: never renumber a case.
public enum MessageType: UInt8, Sendable {
    /// Version handshake; must be the first message. Its layout never changes.
    case hello = 0x01

    /// Asks for the running apps and their windows.
    case listRequest = 0x02

    /// Answers `listRequest`.
    case listReply = 0x03

    /// Asks the app to start an installed app.
    case launch = 0x04

    /// Starts streaming a window.
    case show = 0x05

    /// Stops streaming a window.
    case hide = 0x06

    /// A window's pixels and dirty rectangles (binary body).
    case frame = 0x07

    /// A key or mouse event for a shown window.
    case input = 0x08

    /// A pane's new size, so the real window can be resized to match.
    case resize = 0x09

    /// Asks for the shared app's menu bar.
    case menuRequest = 0x0A

    /// Answers `menuRequest`.
    case menuReply = 0x0B

    /// Presses a menu entry.
    case menuPress = 0x0C

    /// A status update.
    case status = 0x0D

    /// Reports a failed or refused request.
    case error = 0x0E

    /// Where the CLI's SSH session comes from, for display only.
    case clientInfo = 0x0F

    /// Asks for the installed apps that can be launched.
    case appsRequest = 0x10

    /// Answers `appsRequest`.
    case appsReply = 0x11

    /// Answers `launch` with the started app and its windows.
    case launchReply = 0x12

    /// Asks the app to raise a shared window on the Mac.
    case raise = 0x13
}
