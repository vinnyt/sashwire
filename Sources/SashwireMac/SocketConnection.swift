import SashwireAppCore
import SashwireCore
import SashwirePOSIX

/// One CLI's connection: wire messages over a `MessageSocket`.
public struct SocketConnection: Connection {
    private let socket: MessageSocket

    /// The connection `socket` carries.
    public init(_ socket: MessageSocket) {
        self.socket = socket
    }

    /// Sends `message` whole; concurrent sends never interleave.
    public func send(_ message: Message) async throws {
        try await socket.send(message)
    }

    /// The next message, or nil once the CLI closed between messages.
    public func receive() async throws -> Message? {
        try await socket.receive()
    }

    /// Returns once the CLI has closed its end, or once the socket is
    /// closed or can't be watched, without reading from it.
    public func waitForHangUp() async {
        try? await socket.waitForHangUp()
    }

    /// Closes the socket. Closing shuts it down both ways at once, so a
    /// pending `receive()` returns nil or throws, and a `send()` blocked on
    /// a full socket throws (`EPIPE`), even though neither watches for
    /// cancellation. Closing twice does nothing.
    public func close() async {
        socket.close()
    }
}
