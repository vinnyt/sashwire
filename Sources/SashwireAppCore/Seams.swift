import SashwireCore

// The protocols Sashwire.app's logic uses to reach macOS. SashwireMac
// adapts them to the system; tests use the fakes in SashwireTestSupport.

/// Reads where a shared window is now.
public protocol WindowFrameReading: Sendable {
    /// Where window `windowID` is and the displays connected now; nil when
    /// the window is gone.
    func snapshot(windowID: UInt32) async throws(CatalogError) -> WindowSnapshot?
}

/// Waits between polls.
public protocol PollSleeper: Sendable {
    /// Returns after `duration`. Throws `CancellationError` when the task
    /// is cancelled; any other error is a failure that ends the capture.
    func sleep(for duration: Duration) async throws
}

/// The descriptor calls Sashwire.app makes as it starts.
public protocol DescriptorCalls: Sendable {
    /// A new descriptor open on `/dev/null` for reading and writing.
    /// Throws when it can't be opened.
    func openNull() throws -> Int32

    /// Makes `target` refer to what `descriptor` refers to, closing what
    /// `target` referred to before. Throws when that fails.
    func duplicate(_ descriptor: Int32, onto target: Int32) throws

    /// Closes `descriptor`.
    func close(_ descriptor: Int32)
}

/// One CLI's connection to Sashwire.app, as wire messages.
public protocol Connection: Sendable {
    /// Sends `message`. Any number of tasks may send at once; each message
    /// goes out whole. Throws when the message can't be sent, as when the
    /// peer has gone (`EPIPE`, `ENOTCONN`, `ECONNRESET`) or the connection
    /// is closed.
    func send(_ message: Message) async throws

    /// The next message from the peer, or nil once the peer closed the
    /// connection between messages. Throws `WireError` for bytes that break
    /// the protocol, and other errors when reading fails. One task
    /// receives at a time.
    func receive() async throws -> Message?

    /// Returns once the peer has closed its end, or once this connection
    /// is closed, without reading: what the peer sent stays unread, and
    /// doesn't end the wait. Doesn't watch for cancellation: `close()`
    /// ends it.
    func waitForHangUp() async

    /// Closes the connection. A `receive()` waiting on it returns nil or
    /// throws, and a `send()` waiting on it (as on a full socket) throws,
    /// even ones that don't watch for cancellation: the session relies on
    /// closing to end them.
    func close() async
}

/// Sashwire's listening socket, as connections from CLIs.
public protocol Listener: Sendable {
    /// The next CLI's connection. Waits until one connects, and keeps
    /// waiting when the task is cancelled: `close()` ends the wait. Throws
    /// `.closed` once the listener is closed, and `.transient` when this
    /// accept failed but a later one may succeed.
    func next() async throws(ListenerError) -> IncomingPeer

    /// Stops listening, which ends a waiting `next()`. Closing twice does
    /// nothing.
    func close() async
}

/// Claims Sashwire's socket path.
public protocol SocketBinder: Sendable {
    /// A listener on Sashwire's socket. Throws `.liveListener` when a
    /// program already accepts connections there (it is never taken over
    /// or removed), and `.setupFailed` for any other failure.
    func bind() async throws(SocketBindError) -> any Listener
}

/// Gathers the facts `PeerPolicy` judges about a connecting process.
public protocol PeerVerifier: Sendable {
    /// The peer's user, signature, runtime and ancestors. Throws when they
    /// can't be gathered. Must not block indefinitely: the session waits
    /// for it before it sends anything, and cancelling the session doesn't
    /// end the wait. Blocking work belongs on a queue of its own, not on
    /// Swift's cooperative pool.
    func facts() async throws -> PeerFacts
}

/// Lists the windows ScreenCaptureKit can capture.
public protocol WindowCatalog: Sendable {
    /// The windows now, on screen or not, in the catalog's order.
    func windows() async throws(CatalogError) -> [CatalogWindow]
}

/// Starts captures of single windows.
public protocol CaptureService: Sendable {
    /// Starts capturing window `windowID` as `config`. Its frames, and the
    /// reason if the capture ends on its own, go to `sink`.
    func start(windowID: UInt32, config: CaptureConfig, sink: FrameSink)
        async throws(CaptureError) -> any CaptureStream
}

/// A running capture.
public protocol CaptureStream: Sendable {
    /// Captures as `config` from now on.
    func apply(_ config: CaptureConfig) async throws(CaptureError)

    /// Stops the capture. The session first cancels the task that reads
    /// its sink, so frames delivered afterwards aren't sent.
    func stop() async
}

/// Reads whether macOS has granted Sashwire.app Screen Recording and
/// Accessibility.
public protocol PermissionReading: Sendable {
    /// The Screen Recording permission now.
    func screenRecording() -> Permission

    /// Which apps the Accessibility permission lets Sashwire.app post input
    /// to and raise windows of, now. Reading never asks macOS for it.
    func reach() -> ControlReach

    /// Whether Sashwire.app may control the app `bundleID` now. Reading
    /// never asks macOS for it.
    func control(of bundleID: String) -> Permission
}

extension PermissionReading {
    /// The Accessibility permission now: granted once Sashwire.app may
    /// control any app.
    public func accessibility() -> Permission {
        reach().permission
    }
}

/// Reads the app's sharing settings.
public protocol SharingSettings: Sendable {
    /// The "Allow remote viewing" switch now.
    func remoteViewing() -> RemoteViewing
}

/// Reads and stores the app's sharing settings, which last across
/// launches. Only `SharingSwitch` reads it, once at launch: sessions read
/// the switch, so this isn't `SharingSettings`.
public protocol SharingSettingsStore: Sendable {
    /// The "Allow remote viewing" switch as stored.
    func remoteViewing() -> RemoteViewing

    /// Stores the "Allow remote viewing" switch as `value`: `remoteViewing()`
    /// reads it from now on. `SharingSwitch` calls it under its lock, so it
    /// must not call back into the switch.
    func setRemoteViewing(_ value: RemoteViewing)
}

/// Keeps the display from sleeping when the Mac is idle, so the screen
/// doesn't lock under a remote session.
public protocol DisplaySleepBlocking: Sendable {
    /// Stops the display sleeping when idle, until `unblock()`. False when
    /// macOS refused, which leaves nothing to unblock.
    func block() -> Bool

    /// Lets the display sleep again, ending the block `block()` made.
    func unblock()
}

/// Where Sashwire.app logs session events.
public protocol SessionLog: Sendable {
    /// Logs `event` by its `description`, which holds no text from other
    /// apps or the peer.
    func record(_ event: SessionEvent)
}
