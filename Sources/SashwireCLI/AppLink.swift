import SashwireCore

/// A `ServerLink` that speaks in `CLIFailure`s: it does the handshake and
/// turns the link's errors into failures to print. `next()` hands the
/// app's error replies over as messages, for a caller that decides what
/// each one means; `reply()` turns them into failures too.
///
/// A failed send doesn't throw. It is held, and reading still goes on,
/// because the app may have sent its reason for closing (such as "sharing
/// is off") before the send failed; that reason is more use than "lost the
/// connection". Any send or read error means the app is gone.
///
/// Once closed, the link sends nothing and closing it again does nothing,
/// so a show can close it at once on a terminate signal and still run its
/// usual cleanup.
///
/// It numbers the run's requests, 1 first (`nextRequestID()`); a one-shot
/// request takes only the reply naming its id.
actor AppLink {
    // Whether a send has failed.
    private enum Sending {
        case healthy
        case failed
    }

    // Whether `close()` has been called.
    private enum Connection {
        case open
        case closed
    }

    private let link: any ServerLink
    private var sending = Sending.healthy
    private var connection = Connection.open

    // The id the last request took; 0 before the first.
    private var lastRequestID: UInt32 = 0

    /// Failures over `link`.
    init(_ link: any ServerLink) {
        self.link = link
    }

    /// Sends our hello and reads the app's, which must be of our protocol
    /// version.
    func handshake() async throws(CLIFailure) {
        await send(.hello(.current))
        switch try await reply() {
        case .hello(let hello) where hello.version == SashwireVersion.protocolVersion:
            return
        case .hello(let hello):
            throw .versionMismatch(ours: SashwireVersion.protocolVersion, peer: hello.version)
        default:
            throw .unexpectedReply
        }
    }

    /// The id for the run's next request: 1, then 2, 3 and so on. Past
    /// `RequestID.largest` it wraps to 0; the app only echoes ids.
    func nextRequestID() -> RequestID {
        lastRequestID &+= 1
        return RequestID(lastRequestID)
    }

    /// Asks for the app's windows and reads the reply, which must be the
    /// list answering that request. Throws `.unexpectedReply` for any
    /// other reply.
    func windows() async throws(CLIFailure) -> [AppEntry] {
        let id = nextRequestID()
        await send(.listRequest(id))
        guard case .listReply(id, let apps) = try await reply() else {
            throw .unexpectedReply
        }

        return apps
    }

    /// Asks for the apps installed in the app folders and reads the reply,
    /// which must be their list answering that request. Throws
    /// `.unexpectedReply` for any other reply.
    func installedApps() async throws(CLIFailure) -> [InstalledApp] {
        let id = nextRequestID()
        await send(.appsRequest(id))
        guard case .appsReply(id, let apps) = try await reply() else {
            throw .unexpectedReply
        }

        return apps
    }

    /// Asks the app to start the bundle `target` names and reads the reply,
    /// which must be the started app with its windows, answering that
    /// request. Throws `.unexpectedReply` for any other reply.
    func launch(_ target: LaunchTarget) async throws(CLIFailure) -> AppEntry {
        let id = nextRequestID()
        await send(.launch(id, target))
        guard case .launchReply(id, let app) = try await reply() else {
            throw .unexpectedReply
        }

        return app
    }

    /// Sends `message`, unless the link is closed. A failure is held for
    /// the next read to report.
    func send(_ message: Message) async {
        guard connection == .open else {
            return
        }

        do {
            try await link.send(message)
        } catch {
            sending = .failed
        }
    }

    /// The app's next message, an error reply among them. Throws
    /// `.versionMismatch` for a peer of another protocol version,
    /// `.serverClosed` when the app closed the connection, and
    /// `.connectionLost` when reading failed, or the app closed the
    /// connection after a send failed.
    func next() async throws(CLIFailure) -> Message {
        let received: Message?
        do {
            received = try await link.receive()
        } catch {
            throw Self.failure(reading: error)
        }

        guard let received else {
            throw sending == .failed ? .connectionLost : .serverClosed
        }

        return received
    }

    /// What a read that threw `error` means: `.versionMismatch` for a peer
    /// of another protocol version, `.connectionLost` for anything else.
    static func failure(reading error: any Error) -> CLIFailure {
        guard case .versionMismatch(let peer) = error as? WireError else {
            return .connectionLost
        }

        return .versionMismatch(ours: SashwireVersion.protocolVersion, peer: peer)
    }

    /// The app's next message, as `next()` reads it, but an error reply
    /// throws `.server`.
    func reply() async throws(CLIFailure) -> Message {
        let received = try await next()
        if case .error(let reply) = received {
            throw .server(reply)
        }

        return received
    }

    /// Closes the connection, once.
    func close() async {
        guard connection == .open else {
            return
        }

        connection = .closed
        await link.close()
    }
}
