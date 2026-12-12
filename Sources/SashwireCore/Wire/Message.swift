import Foundation

/// The version handshake, the first message each side sends.
///
/// Its binary layout is frozen forever, so peers of any two versions can
/// always tell each other which protocol version they speak.
public struct Hello: Equatable, Sendable {
    /// Wire-protocol version the sender speaks.
    public let version: UInt16

    /// The sender's release version, for people.
    public let release: String

    /// The hello this build sends.
    public static let current = Hello(
        version: SashwireVersion.protocolVersion,
        release: SashwireVersion.release
    )
}

/// A message between the `sashwire` CLI and Sashwire.app.
public enum Message: Equatable, Sendable {
    /// Version handshake; must be the first message.
    case hello(Hello)

    /// Asks for the running apps and their windows. Has no body.
    case listRequest

    /// The running apps and their windows, answering `listRequest`.
    case listReply([AppEntry])

    /// Asks the app to start the installed app `target` names.
    case launch(LaunchTarget)

    /// Starts streaming a window into a pane of the given size.
    case show(PaneSize)

    /// Stops streaming a window.
    case hide(windowID: UInt32)

    /// A shown window's pixels and what changed in them.
    case frame(Frame)

    /// A key or mouse event for a shown window.
    case input(InputEvent)

    /// A pane's new size, so the window can be resized to match.
    case resize(PaneSize)

    /// Asks for the menu bar of a shown window's app.
    case menuRequest(windowID: UInt32)

    /// A menu bar, answering `menuRequest`.
    case menuReply(MenuReply)

    /// Presses a menu item.
    case menuPress(MenuPress)

    /// The app's sharing switch and permissions.
    case status(Status)

    /// A failed or refused request.
    case error(ErrorReply)

    /// Where the CLI's SSH session comes from, for display only.
    case clientInfo(ClientInfo)

    /// Asks for the installed apps that can be launched. Has no body.
    case appsRequest

    /// The installed apps, answering `appsRequest`.
    case appsReply([InstalledApp])

    /// The started app, with at least one window, answering `launch`.
    case launchReply(AppEntry)

    /// Asks the app to raise a shared window on the Mac, without input.
    case raise(windowID: UInt32)

    /// The type byte this message is sent with.
    public var type: MessageType {
        switch self {
        case .hello: .hello
        case .listRequest: .listRequest
        case .listReply: .listReply
        case .launch: .launch
        case .show: .show
        case .hide: .hide
        case .frame: .frame
        case .input: .input
        case .resize: .resize
        case .menuRequest: .menuRequest
        case .menuReply: .menuReply
        case .menuPress: .menuPress
        case .status: .status
        case .error: .error
        case .clientInfo: .clientInfo
        case .appsRequest: .appsRequest
        case .appsReply: .appsReply
        case .launchReply: .launchReply
        case .raise: .raise
        }
    }
}

// MARK: - JSON bodies

// Every type but hello (binary layout), listRequest and appsRequest (no
// body) and frame (binary layout) has a JSON body. `jsonPayload` and
// `jsonDecoders` map between messages and those bodies, one direction
// each.
extension Message {
    private typealias BodyDecoder = @Sendable (Data, MessageType) throws(WireError) -> Message

    // The payload sent as this message's JSON body, or nil if it has none.
    var jsonPayload: (any JSONPayload)? {
        switch self {
        case .hello, .listRequest, .appsRequest, .frame:
            nil
        case .listReply(let apps):
            AppList(apps: apps)
        case .appsReply(let apps):
            AppsList(apps: apps)
        case .launch(let target):
            target
        case .launchReply(let app):
            app
        case .show(let size), .resize(let size):
            size
        case .hide(let windowID), .menuRequest(let windowID), .raise(let windowID):
            WindowRef(windowID: windowID)
        case .input(let event):
            event
        case .menuReply(let reply):
            reply
        case .menuPress(let press):
            press
        case .status(let status):
            status
        case .error(let reply):
            reply
        case .clientInfo(let info):
            info
        }
    }

    // The message of `type` in a JSON `body`. Throws `.malformed(type)` when
    // the body doesn't decode or breaks a limit, or `type` has no JSON body.
    static func decodingJSON(_ type: MessageType, from body: Data) throws(WireError) -> Message {
        guard let decode = jsonDecoders[type] else {
            throw .malformed(type)
        }

        return try decode(body, type)
    }

    private static let jsonDecoders: [MessageType: BodyDecoder] = [
        .listReply: json { (list: AppList) in .listReply(list.apps) },
        .appsReply: json { (list: AppsList) in .appsReply(list.apps) },
        .launch: json(Message.launch),
        .launchReply: json(Message.launchReply),
        .show: json(Message.show),
        .hide: json { (window: WindowRef) in .hide(windowID: window.windowID) },
        .input: json(Message.input),
        .resize: json(Message.resize),
        .menuRequest: json { (window: WindowRef) in .menuRequest(windowID: window.windowID) },
        .raise: json { (window: WindowRef) in .raise(windowID: window.windowID) },
        .menuReply: json(Message.menuReply),
        .menuPress: json(Message.menuPress),
        .status: json(Message.status),
        .error: json(Message.error),
        .clientInfo: json(Message.clientInfo),
    ]

    // Decodes a `Payload` body, then wraps it in its message.
    private static func json<Payload: JSONPayload>(
        _ wrap: @escaping @Sendable (Payload) -> Message
    ) -> BodyDecoder {
        { body, type throws(WireError) in
            wrap(try Payload.decoded(from: body, as: type))
        }
    }
}
