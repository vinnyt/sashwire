import SashwireCore

/// Serves one CLI connection inside Sashwire.app.
///
/// It gathers the peer's facts and sends `hello`. A peer that fails
/// `PeerPolicy` gets the reason and is closed unread once it hangs up or
/// `refusalHold` has passed, or at once if `HeldRefusals` is full. An
/// allowed peer must answer with a `hello` of the same protocol version;
/// then the session answers `listRequest`, `appsRequest`, `clientInfo`,
/// `show`, `resize`, `hide` and `launch`, and accepts `raise`, which gets
/// no reply. It shares any number of windows, one share each (a `show` of
/// a window it shares is that share's `resize`), sends each one's frames
/// and posts the CLI's `input` into the window it names, one event at a
/// time. A `raise` brings a shared window forward and confirms its focus,
/// as before a key, posting nothing. Only a share's newest frame waits
/// to be sent, so a slow CLI skips frames rather than queueing them.
///
/// Nothing is served until Sashwire's setup at the Mac is finished
/// (`SetupGate`): while Screen Recording or Accessibility is missing, the
/// window list, `show`, the installed apps and `launch` are refused with
/// `setupNeeded`, and nothing is listed, scanned, captured or opened;
/// input stops its window's share. A `show` or `launch` while remote
/// viewing is off is refused for that first. A `show` of a window the
/// session already shares is that share's `resize` and, like a resize,
/// goes through no gate. A `raise` is held to input's gates but is never
/// refused: it is ignored for a window the session doesn't share, while
/// remote viewing is off and until setup is finished, and stops no share.
/// A launched app is started and its first window waited for
/// (`LaunchRunner`) as a session task, so the session answers other
/// requests meanwhile; one launch waits at a time, and another is refused
/// while it does. The window list is read as a session task too
/// (`WindowLister`), as placing windows off screen asks other apps, so
/// input and hides don't wait for them; one list is read at a time, and
/// the list requests that come meanwhile are answered from the next.
///
/// After the handshake every error names what it answers (`ErrorKey`): a
/// refused request its id, a refusal or end about a window that window.
/// A request this version doesn't serve gets `.unsupported` and the
/// session goes on; a message only the app sends ends it as a protocol
/// error, and so do bytes that break the protocol (`WireError`; a hello of
/// another version is `.versionMismatch`). Any other send or read error
/// means the peer is gone (`.ioError`). However a share stops, every key
/// and button its input holds is released first. However the session ends
/// (the CLI closes, I/O fails, a protocol error, a version mismatch,
/// `run()` is cancelled) every share stops side by side (its capture, its
/// tasks, its window put back, its registry entry), a launch's wait for a
/// window and a list's read are cancelled, answering nothing, and the
/// connection is closed, each once.
/// The first end found is the one logged: a session that ended for its
/// own reason before it was cancelled logs that reason. A capture that
/// ends on its own ends only its share: the CLI is told why, about its
/// window, and the session goes on.
///
/// The log gets `SessionEvent`s only, which never hold a title, app name,
/// client label, input or any string the peer sent. A `setupNeeded`
/// refusal logs `.permissionMissing` before it is sent, naming the first
/// permission missing, Screen Recording before Accessibility, so setup can
/// ask for it. Setup brings its window forward for each one and the
/// picker asks every 2 seconds, so only the first such refusal of a run is
/// logged. The next run starts once a request of this session has
/// succeeded: one answered with anything but an error, or a `show`,
/// `resize` or `launch` that goes ahead. Each session counts its own runs.
public final class AppSession: Sendable {
    /// The longest a refused peer stays connected after its reason is
    /// sent; it is closed sooner if it hangs up. The CLI checks who is at
    /// the app's end of the socket once the hello is in, and macOS can't
    /// name the process at an end that has closed; so closing at once
    /// would refuse the app in turn, hiding the reason.
    static let refusalHold: Duration = .seconds(5)

    // What a read gave.
    private enum Incoming {
        case message(Message)
        case ended(SessionEnd)
    }

    private let connection: any Connection
    private let verifier: any PeerVerifier
    private let dependencies: SessionDependencies
    private let state: SessionState
    private let gate: SetupGate
    private let shares: ShareController

    /// A session on `connection`, whose peer `verifier` describes.
    public init(
        connection: any Connection,
        verifier: any PeerVerifier,
        dependencies: SessionDependencies
    ) {
        self.connection = connection
        self.verifier = verifier
        self.dependencies = dependencies
        state = SessionState(
            connection: connection, registry: dependencies.registry, log: dependencies.log)
        gate = SetupGate(permissions: dependencies.permissions, state: state, log: dependencies.log)
        shares = ShareController(
            connection: connection, dependencies: dependencies, state: state, gate: gate)
    }

    /// Serves the connection until it ends, then returns once everything
    /// the session started has stopped. Call it once.
    public func run() async {
        let verdict = await verdict()
        let greeting = await connection.deliver(.hello(.current))
        if case .deny(let denial) = verdict {
            await refuse(denial)
            return
        }

        dependencies.log.record(.started)
        await withTaskCancellationHandler {
            // A cancellation that came after `serve` found its end doesn't
            // replace it; one that ended a read is `.cancelled` already.
            let end = await serve(after: greeting)
            await state.finish(end)
        } onCancel: { [state] in
            // A read that doesn't watch for cancellation ends when the
            // teardown closes the connection.
            Task { await state.finish(.cancelled) }
        }
        await state.drain()
    }

    // MARK: - Handshake

    // The policy's verdict on the peer's facts. Keeps the client they
    // name for the menu, ahead of anything the CLI reports.
    private func verdict() async -> PeerVerdict {
        guard let facts = try? await verifier.facts() else {
            return .deny(.unverifiable)
        }

        await state.setVerifiedClient(facts.client)
        return dependencies.policy.evaluate(facts)
    }

    // Tells a refused peer why, then closes without reading from it: at
    // once when `heldRefusals` has no place free, otherwise once the hold
    // ends.
    private func refuse(_ denial: PeerDenial) async {
        _ = await connection.deliver(.error(SessionReplies.denied(denial)))
        dependencies.log.record(.denied(denial))
        guard dependencies.heldRefusals.take() else {
            await connection.close()
            return
        }

        await holdThenClose()
        dependencies.heldRefusals.release()
    }

    // Holds a refused peer's connection open, unread, until `refusalHold`
    // has passed, the peer hangs up or the session is cancelled, then
    // closes it.
    private func holdThenClose() async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { [connection] in
                await connection.waitForHangUp()
            }
            group.addTask { [sleeper = dependencies.sleeper] in
                // A wait that throws, as when cancelled, only ends the hold early.
                try? await sleeper.sleep(for: Self.refusalHold)
            }
            await group.next()
            // The hang-up wait doesn't watch for cancellation: closing ends it.
            await connection.close()
            group.cancelAll()
        }
    }

    // Reads the CLI's hello, then answers requests; returns why the
    // session ends.
    private func serve(after greeting: Delivery) async -> SessionEnd {
        guard greeting == .sent else {
            return .ioError
        }

        if let end = await handshake() {
            return end
        }

        while true {
            switch await receive() {
            case .message(let message):
                if let end = await handle(message) {
                    return end
                }
            case .ended(let end):
                return end
            }
        }
    }

    // Nil when the CLI's first message is a hello of our protocol version;
    // otherwise why the session ends.
    private func handshake() async -> SessionEnd? {
        switch await receive() {
        case .message(.hello(let hello)) where hello.version == Hello.current.version:
            return nil
        case .message(.hello(let hello)):
            return .versionMismatch(peer: hello.version)
        case .message:
            return .protocolError
        case .ended(let end):
            return end
        }
    }

    // MARK: - Requests

    // Answers one request; returns why the session ends, or nil to go on.
    private func handle(_ message: Message) async -> SessionEnd? {
        switch message {
        case .listRequest(let id):
            return await list(id)
        case .show(let pane):
            return await answer(keyedTo: .window(pane.windowID)) { () async throws(Refusal) in
                try await shares.show(pane)
            }
        case .resize(let pane):
            return await answer(keyedTo: .window(pane.windowID)) { () async throws(Refusal) in
                try await shares.resize(pane)
            }
        case .appsRequest(let id):
            return await reply(await gated(id) { await installedApps(id) })
        case .launch(let id, let target):
            return await answer(keyedTo: .request(id)) { () async throws(Refusal) in
                try await launch(target, id)
            }
        case .menuRequest(let id, _):
            return await reply(.error(SessionReplies.unsupported.keyed(.request(id))))
        case .menuPress(let press):
            return await reply(.error(SessionReplies.unsupported.keyed(.window(press.windowID))))
        case .clientInfo, .hide, .input, .raise:
            return await follow(message)
        case .hello, .listReply, .appsReply, .launchReply, .frame, .status, .menuReply, .error:
            return .protocolError
        }
    }

    // Acts on a message that gets no answer; `handle(_:)` passes no other.
    private func follow(_ message: Message) async -> SessionEnd? {
        switch message {
        case .clientInfo(let info):
            await state.setReportedClient(info.sshClient)
        case .hide(let windowID):
            await shares.hide(windowID)
        case .input(let event):
            return await shares.input(event)
        case .raise(let windowID):
            await shares.raise(windowID)
        default:
            // Never: `handle(_:)` answers the rest, or ends the session.
            return .protocolError
        }

        return nil
    }

    // What `request` answers once setup is finished; until then
    // `setupNeeded`, refusing request `id`, and `request` doesn't run.
    private func gated(_ id: RequestID, _ request: () async -> Message) async -> Message {
        do throws(Refusal) {
            try gate.require()
        } catch {
            return .error(error.reply.keyed(.request(id)))
        }

        return await request()
    }

    // Queues request `id` for the window list, read as a session task
    // (`WindowLister`) and answered from the next read; until setup is
    // finished, refuses it here with `setupNeeded`, and nothing is read.
    private func list(_ id: RequestID) async -> SessionEnd? {
        do throws(Refusal) {
            try gate.require()
        } catch {
            return await reply(.error(error.reply.keyed(.request(id))))
        }

        let lister = WindowLister(dependencies: dependencies)
        await state.queueList(
            id, read: { await lister.read() },
            answer: { [self] message in await answerTask(message) })
        return nil
    }

    // The installed apps, from a scan made for request `id`.
    private func installedApps(_ id: RequestID) async -> Message {
        let scan = await dependencies.launching.scanner.bundles()
        return .appsReply(
            id, InstalledAppList.apps(from: scan, excludingBundleID: dependencies.ownBundleID))
    }

    // Starts launching `target` as a session task, which answers request
    // `id`, or throws why not: remote viewing off, as for `show`; then
    // setup not finished; then another launch still waiting. A session
    // that is ending starts none.
    private func launch(_ target: LaunchTarget, _ id: RequestID) async throws(Refusal) {
        guard dependencies.settings.remoteViewing() == .allowed else {
            throw Refusal(reply: SessionReplies.remoteViewingOff)
        }

        try gate.require()
        let runner = LaunchRunner(dependencies: dependencies)
        let start = await state.startLaunch(
            { await runner.run(target, answering: id) },
            answer: { [self] message in await answerTask(message) })
        guard start != .busy else {
            throw Refusal(reply: SessionReplies.launchBusy)
        }
    }

    // Sends the answer a session task gives, a launch's or a list's; when
    // the peer is gone, the session ends.
    private func answerTask(_ message: Message) async {
        if await reply(message) != nil {
            await state.finish(.ioError)
        }
    }

    // Runs `request`, which answers by acting, so going ahead is its
    // success; a refusal is answered with its reply, about `key`.
    private func answer(
        keyedTo key: ErrorKey, _ request: () async throws(Refusal) -> Void
    ) async -> SessionEnd? {
        do throws(Refusal) {
            try await request()
            await state.requestSucceeded()
            return nil
        } catch {
            return await reply(.error(error.reply.keyed(key)))
        }
    }

    // MARK: - I/O

    // Sends `message`; nil on success, `.ioError` when the peer is gone.
    // Every answer to a request goes out here, noted first.
    private func reply(_ message: Message) async -> SessionEnd? {
        await note(message)
        return await connection.deliver(message) == .sent ? nil : .ioError
    }

    // An answer that isn't an error is a success. A refusal because setup
    // isn't finished, whatever it names, is noted, so setup can ask for
    // what it lacks.
    private func note(_ answer: Message) async {
        guard case .error(let refusal) = answer else {
            await state.requestSucceeded()
            return
        }

        if refusal.unkeyed == SessionReplies.setupNeeded {
            await gate.noteRefusal()
        }
    }

    // The next message, or why the session ends. A read that ended while
    // the session was cancelled may have ended because of it, by watching
    // for cancellation or when the teardown closed the connection: that
    // end is `.cancelled`.
    private func receive() async -> Incoming {
        let incoming = await read()
        guard case .ended = incoming, Task.isCancelled else {
            return incoming
        }

        return .ended(.cancelled)
    }

    private func read() async -> Incoming {
        do {
            guard let message = try await connection.receive() else {
                return .ended(.peerClosed)
            }

            return .message(message)
        } catch let error as WireError {
            return .ended(Self.end(for: error))
        } catch {
            return .ended(.ioError)
        }
    }

    // Why bytes that break the protocol end the session.
    private static func end(for error: WireError) -> SessionEnd {
        guard case .versionMismatch(let peer) = error else {
            return .protocolError
        }

        return .versionMismatch(peer: peer)
    }
}
