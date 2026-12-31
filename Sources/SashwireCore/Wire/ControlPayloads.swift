import Foundation

// Payloads of the control messages, sent as JSON bodies. Every string in
// them may come from another, possibly hostile, app: it is bounded here
// and must go through `TerminalText.fitted(_:toCells:)` before display.

// MARK: - List

/// A running app and its windows, as listed in a `listReply` or sent in
/// a `launchReply`.
public struct AppEntry: Codable, Equatable, Sendable {
    /// The app's process ID.
    public let pid: Int32

    /// The app's bundle identifier, such as `com.apple.Notes`.
    public let bundleID: String

    /// The app's name for people.
    public let name: String

    /// The app's windows that can be shown.
    public let windows: [WindowEntry]

    /// Whether macOS lets Sashwire.app control the app. When denied, its
    /// windows can be shown but take no input.
    public let control: Permission

    /// An entry for the app with process ID `pid`.
    public init(
        pid: Int32, bundleID: String, name: String, windows: [WindowEntry],
        control: Permission = .granted
    ) {
        self.pid = pid
        self.bundleID = bundleID
        self.name = name
        self.windows = windows
        self.control = control
    }

    // Throws `.malformed(type)` when a string is over its limit. `type` is
    // the message the entry is sent in: `listReply` or `launchReply`.
    func validate(in type: MessageType) throws(WireError) {
        try WireLimits.checkLength(bundleID, type)
        try WireLimits.checkLength(name, type)
        for window in windows {
            try window.validate(in: type)
        }
    }
}

/// A window that can be shown.
public struct WindowEntry: Codable, Equatable, Sendable {
    /// The window's ID, used to show, hide and address it.
    public let id: UInt32

    /// The window's title.
    public let title: String

    /// The window's width, in points, for display.
    public let width: UInt32

    /// The window's height, in points, for display.
    public let height: UInt32

    /// Where the window is when it isn't on screen; nil means on screen.
    public let place: WindowPlace?

    /// An entry for the window with ID `id`.
    public init(
        id: UInt32, title: String, width: UInt32, height: UInt32, place: WindowPlace? = nil
    ) {
        self.id = id
        self.title = title
        self.width = width
        self.height = height
        self.place = place
    }

    // Throws `.malformed(type)` when the title is over its limit.
    func validate(in type: MessageType) throws(WireError) {
        try WireLimits.checkLength(title, type)
    }
}

// MARK: - Show and resize

/// The pixel size of the terminal pane a window is shown in. Sent with
/// `show` and `resize`, so the window can be resized to match.
public struct PaneSize: Codable, Equatable, Sendable {
    /// The window shown in the pane.
    public let windowID: UInt32

    /// The pane's width, in pixels.
    public let pixelWidth: UInt32

    /// The pane's height, in pixels.
    public let pixelHeight: UInt32

    /// Set when the person agreed to bring an off-screen window onto the
    /// Mac's screen; nil means not agreed. `resize` carries the same
    /// payload, and its value means nothing.
    public let bringHere: BringHere?

    /// The size of the pane showing window `windowID`.
    public init(
        windowID: UInt32, pixelWidth: UInt32, pixelHeight: UInt32, bringHere: BringHere? = nil
    ) {
        self.windowID = windowID
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.bringHere = bringHere
    }
}

// MARK: - Menu

/// One item of an app's menu bar. A menu is sent as a flat list in
/// pre-order: each item's submenu items follow it, one level deeper.
public struct MenuEntry: Codable, Equatable, Sendable {
    /// Nesting depth: 0 for the menu bar's own items.
    public let level: UInt8

    /// The item's title.
    public let title: String

    /// Whether the item can be pressed.
    public let isEnabled: Bool

    /// A menu item at depth `level`.
    public init(level: UInt8, title: String, isEnabled: Bool) {
        self.level = level
        self.title = title
        self.isEnabled = isEnabled
    }
}

/// The menu bar of a shown window's app, answering `menuRequest`.
public struct MenuReply: Codable, Equatable, Sendable {
    /// The window whose app's menu this is.
    public let windowID: UInt32

    /// The menu items in pre-order.
    public let entries: [MenuEntry]

    /// The menu of window `windowID`'s app.
    public init(windowID: UInt32, entries: [MenuEntry]) {
        self.windowID = windowID
        self.entries = entries
    }
}

/// Presses a menu item.
public struct MenuPress: Codable, Equatable, Sendable {
    /// The window whose app's menu holds the item.
    public let windowID: UInt32

    /// The item's position in the `entries` of the latest `MenuReply`.
    public let index: UInt32

    /// Presses item `index` of window `windowID`'s app's menu.
    public init(windowID: UInt32, index: UInt32) {
        self.windowID = windowID
        self.index = index
    }
}

// MARK: - Status and errors

/// The app's sharing switch and permissions.
public struct Status: Codable, Equatable, Sendable {
    /// Whether the "Allow remote viewing" switch is on.
    public let remoteViewing: RemoteViewing

    /// The Screen Recording permission.
    public let screenRecording: Permission

    /// The Accessibility permission, needed for input and menus.
    public let accessibility: Permission

    /// A status update.
    public init(
        remoteViewing: RemoteViewing,
        screenRecording: Permission,
        accessibility: Permission
    ) {
        self.remoteViewing = remoteViewing
        self.screenRecording = screenRecording
        self.accessibility = accessibility
    }
}

/// The "Allow remote viewing" switch. When off, listing still works but
/// show and input are refused.
public enum RemoteViewing: String, Codable, Equatable, Sendable {
    /// The switch is on.
    case allowed

    /// The switch is off.
    case disallowed
}

/// Whether macOS has granted a permission.
public enum Permission: String, Codable, Equatable, Sendable {
    /// Granted.
    case granted

    /// Not granted.
    case denied
}

/// A failed or refused request. Its JSON coding is in `RequestKeys.swift`.
public struct ErrorReply: Codable, Equatable, Sendable {
    /// What went wrong, for programs.
    public let code: ErrorCode

    /// What went wrong, for people.
    public let message: String

    /// The request it refuses or the window it is about; nil for neither,
    /// as before the handshake.
    public let key: ErrorKey?

    /// An error reply.
    public init(code: ErrorCode, message: String, key: ErrorKey? = nil) {
        self.code = code
        self.message = message
        self.key = key
    }

    /// This reply about `key` instead.
    public func keyed(_ key: ErrorKey) -> ErrorReply {
        ErrorReply(code: code, message: message, key: key)
    }

    /// This reply with no key.
    public var unkeyed: ErrorReply {
        ErrorReply(code: code, message: message)
    }
}

/// Why a request failed. Raw values are part of the protocol.
public enum ErrorCode: String, Codable, Equatable, Sendable {
    /// The peers speak different protocol versions.
    case versionMismatch

    /// Refused: the connection failed Sashwire's checks, or remote viewing is off.
    case notAllowed

    /// The app lacks a permission the request needs.
    case permissionMissing

    /// Input was refused, and the window it was for is still shown.
    case viewOnly

    /// No window has the given ID.
    case noSuchWindow

    /// No app matches the given name.
    case noSuchApp

    /// The request could not be decoded.
    case malformed

    /// The app failed for a reason of its own.
    case `internal`

    /// This version of the app can't serve the request yet.
    case unsupported
}

// MARK: - Bodies

// A payload sent as a JSON message body.
protocol JSONPayload: Codable, Sendable {
    // Throws `.malformed` when the payload breaks a `WireLimits` limit. Run
    // after decoding and before encoding. There is no default: every
    // payload states its checks, even when it has none, so a field added
    // later can't skip them unnoticed.
    func validate() throws(WireError)
}

extension JSONPayload {
    // Decodes and validates a body. Any failure, invalid UTF-8 included, is
    // `.malformed(type)`.
    static func decoded(from body: Data, as type: MessageType) throws(WireError) -> Self {
        // One decoder per call, so no mutable state is shared.
        guard let payload = try? JSONDecoder().decode(Self.self, from: body) else {
            throw .malformed(type)
        }

        try payload.validate()
        return payload
    }

    // Validates this payload, then encodes it as a body. Keys are sorted,
    // or their order changes from call to call and one message has
    // several encodings. The decoder takes keys in any order.
    func encoded(as type: MessageType) throws(WireError) -> Data {
        try validate()

        // One encoder per call, so no mutable state is shared.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let body = try? encoder.encode(self) else {
            throw .malformed(type)
        }

        return body
    }
}

extension PaneSize: JSONPayload {
    // Only fixed-size fields: nothing to check.
    func validate() throws(WireError) {}
}

extension InputEvent: JSONPayload {}

extension MenuPress: JSONPayload {
    // Only fixed-size fields: nothing to check.
    func validate() throws(WireError) {}
}

extension Status: JSONPayload {
    // Only enums of known cases: nothing to check.
    func validate() throws(WireError) {}
}

extension MenuReply: JSONPayload {
    // The list must be pre-order: it starts at level 0, and each entry is
    // at most one level deeper than the one before (any shallower is fine).
    func validate() throws(WireError) {
        guard entries.count <= WireLimits.maxMenuEntries else {
            throw .malformed(.menuReply)
        }

        var deepestAllowed = 0
        for entry in entries {
            let level = Int(entry.level)
            guard level <= deepestAllowed, level <= WireLimits.maxMenuLevel else {
                throw .malformed(.menuReply)
            }

            try WireLimits.checkLength(entry.title, .menuReply)
            deepestAllowed = level + 1
        }
    }
}

extension ErrorReply: JSONPayload {
    func validate() throws(WireError) {
        try WireLimits.checkLength(message, .error)
    }
}

// The body of `listReply`.
struct AppList: JSONPayload {
    let apps: [AppEntry]

    // The window limit counts every app's windows together.
    func validate() throws(WireError) {
        let windowCount = apps.reduce(0) { $0 + $1.windows.count }
        guard windowCount <= WireLimits.maxListWindows else {
            throw .malformed(.listReply)
        }

        for app in apps {
            try app.validate(in: .listReply)
        }
    }
}

// The body of `hide`, `menuRequest` and `raise`.
struct WindowRef: JSONPayload {
    let windowID: UInt32

    // Only a fixed-size field: nothing to check.
    func validate() throws(WireError) {}
}
