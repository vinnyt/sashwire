import Foundation
import SashwireAppCore
import SashwireCore
import SashwireTestSupport
import Testing

// One `AppSession` with a fake on every seam, and the fakes to inspect.
struct SessionRig {
    typealias Fixtures = AppCoreFixtures

    // A CLI signed by the developer, run from zsh inside an SSH session.
    static let allowedFacts = PeerFacts(
        uid: 501,
        signature: .satisfiesRequirement,
        runtime: .hardened,
        ancestors: [
            ancestor("/bin/zsh", 501), ancestor("/usr/libexec/sshd-session", 0),
            ancestor("/sbin/launchd", 0),
        ]
    )

    // Window 42 where the catalog has it, on the main display.
    static let start = WindowSnapshot(frame: Fixtures.w42.frame, displays: [Fixtures.main])

    // The pane the CLI shows window 42 in.
    static let pane = PaneSize(windowID: 42, pixelWidth: 800, pixelHeight: 460)

    // Where the CLI's SSH session comes from.
    static let client = ClientInfo(sshClient: "10.0.0.12")

    let connection: FakeConnection
    let catalog: FakeCatalog
    let capture: FakeCapture
    let reader: FakeReader
    let resizer: FakeResizer
    let log: RecordingLog
    let registry: ShareRegistry
    let poster = FakePoster()
    let focus: FakeFocus
    let backdrops: FakeBackdrops
    let permissions: FakePermissions
    let settings: FakeSettings
    let scanner: FakeAppScanner
    let launcher: FakeLauncher
    let places: FakePlaces
    let bringing: FakeBringing
    let dependencies: SessionDependencies
    let session: AppSession
    private let verifier: FakeVerifier.Answer

    // A session whose CLI sends `hello`, then `messages`, then `ending`.
    // The shared window is always focused unless `focus` says, and focus
    // waits end at once. Accessibility finds no window to fit to its pane
    // unless `resizer` has one; `resizing`, when given, answers in its
    // place, as for several windows. Rigs may share `log`, as the app's
    // sessions share one. The session reads remote viewing from `sharing`,
    // as the app's sessions read the menu's switch, when a test passes
    // one, and from `settings` otherwise. Every app is shown and every
    // window off screen is not minimised unless `places` says; bringing a
    // window here, and sending it back, succeed unless `bringing` says.
    // Rigs may share `heldRefusals`, as the app's sessions share one.
    init(
        _ messages: [Message] = [],
        then ending: FakeConnection.Ending = .hangsUp,
        connection: FakeConnection? = nil,
        verifier: FakeVerifier.Answer = .facts(allowedFacts),
        catalog: FakeCatalog = FakeCatalog([Fixtures.w42]),
        reader: [FakeReader.Answer] = [.window(start)],
        resizer: FakeResizer = FakeResizer(),
        resizing: (any WindowResizing)? = nil,
        capture: FakeCapture = FakeCapture(),
        screenRecording: Permission = .granted,
        accessibility: Permission = .granted,
        remoteViewing: RemoteViewing = .allowed,
        registry: ShareRegistry = ShareRegistry { _ in },
        sharing: SharingSwitch? = nil,
        sleeper: FakePollSleeper = FakePollSleeper(.never),
        focus: FakeFocus = FakeFocus(states: []),
        backdrops: FakeBackdrops = FakeBackdrops(),
        scanner: FakeAppScanner = FakeAppScanner([]),
        launcher: FakeLauncher = FakeLauncher(.fails),
        places: FakePlaces = FakePlaces(),
        bringing: FakeBringing = FakeBringing(),
        log: RecordingLog = RecordingLog(),
        heldRefusals: HeldRefusals = HeldRefusals()
    ) {
        let script = Self.opening(messages)
        self.connection = connection ?? FakeConnection(script, then: ending)
        self.catalog = catalog
        self.capture = capture
        self.reader = FakeReader(reader)
        self.resizer = resizer
        self.registry = registry
        self.focus = focus
        self.backdrops = backdrops
        self.scanner = scanner
        self.launcher = launcher
        self.places = places
        self.bringing = bringing
        permissions = FakePermissions(
            screenRecording: screenRecording, accessibility: accessibility)
        settings = FakeSettings(remoteViewing: remoteViewing)
        self.log = log
        let viewing: any SharingSettings = if let sharing { sharing } else { settings }

        let input = InputDependencies(
            poster: poster, focus: focus, sleeper: FakePollSleeper(.immediate),
            clock: FakeInputClock())
        dependencies = SessionDependencies(
            catalog: catalog,
            reader: self.reader,
            resizer: resizing ?? resizer,
            capture: capture,
            backdrops: backdrops,
            permissions: permissions,
            settings: viewing,
            registry: registry,
            log: log,
            policy: PeerPolicy(ownerUID: 501),
            ownBundleID: Fixtures.ownBundleID,
            sleeper: sleeper,
            input: input,
            launching: LaunchDependencies(scanner: scanner, launcher: launcher),
            places: places,
            bringing: bringing,
            heldRefusals: heldRefusals
        )
        self.verifier = verifier
        session = AppSession(
            connection: self.connection, verifier: FakeVerifier(verifier),
            dependencies: dependencies)
    }

    // Another session of the same server, whose CLI speaks over
    // `connection`: it has this rig's fakes and shares its app-wide state,
    // as the app's sessions share theirs.
    func session(over connection: FakeConnection) -> AppSession {
        AppSession(
            connection: connection, verifier: FakeVerifier(verifier), dependencies: dependencies)
    }

    // Runs the session until `count` messages were sent, then hangs up and
    // waits for everything the session started to stop. For a rig whose
    // CLI stays connected: a list is answered from a session task, which
    // the session ending would cancel.
    func serve(untilSent count: Int) async {
        async let served: Void = session.run()
        await connection.waitForSent { $0.count == count }
        connection.hangUp()
        await served
    }

    // The CLI's script: `hello`, then `messages`.
    static func opening(_ messages: [Message]) -> [FakeConnection.Incoming] {
        ([.hello(.current)] + messages).map { .message($0) }
    }

    // The first capture's stream and sink, once it started.
    func firstStart() throws -> FakeCapture.Start {
        try #require(capture.started.first)
    }

    // The shares with their ids zeroed, to compare labels only.
    func shareLabels() async -> [Share] {
        await registry.current().map { share in
            Share(
                id: 0, appName: share.appName, windowTitle: share.windowTitle,
                sshClient: share.sshClient, origin: share.origin)
        }
    }

    // How window 42 is captured into `pane` on the main display.
    static func config(_ pane: PixelSize) throws -> CaptureConfig {
        try #require(
            CaptureGeometry.configuration(
                window: Fixtures.w42.frame, displays: [Fixtures.main], pane: pane))
    }

    // A 1 × 1 frame of window 42 numbered `sequence`.
    static func frame(_ sequence: UInt64) -> Frame {
        Frame(
            windowID: 42, sequence: sequence, width: 1, height: 1, bytesPerRow: 4,
            dirtyRects: [], pixels: Data(count: 4))
    }

    // The sequence numbers of the frames among `messages`.
    static func sequences(_ messages: [Message]) -> [UInt64] {
        messages.compactMap { message in
            guard case .frame(let frame) = message else {
                return nil
            }

            return frame.sequence
        }
    }

    static func ancestor(_ path: String, _ uid: UInt32, pid: Int32 = 0) -> PeerAncestor {
        PeerAncestor(pid: pid, path: path, uid: uid)
    }
}
