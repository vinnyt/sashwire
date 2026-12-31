import Foundation
import SashwireAppCore
import SashwireCore
import SashwireMac
import SashwireTestSupport
import Testing

@testable import SashwireCLI

// The CLI against an `AppSession` over a real socket pair, full duplex:
// the app end is SashwireMac's `SocketConnection`. Only the edges are
// fakes: the catalog, capture, the peer's facts and the terminal.
@Suite("End to end: CLI and app session", .timeLimit(.minutes(1)))
struct EndToEndTests {
    typealias Rig = EndToEndRig

    @Test("list prints the windows the app session lists")
    func listEndToEnd() async {
        let rig = Rig()

        let outcome = await rig.run(["list"])
        await rig.transport.finish()

        #expect(outcome.exitCode == .success)
        #expect(outcome.standardOutput == "42\tSafari\tGitHub\n")
        #expect(outcome.standardError.isEmpty)
    }

    @Test(
        "show draws the app's frames until prefix q, then the app stops the capture and the share")
    func showEndToEnd() async throws {
        let rig = Rig(terminal: FakeTerminal(.size(Rig.fullSize)))
        async let outcome = rig.run(["show", "Safari"])
        let start = try await rig.startShowing()

        start.sink.deliver(Rig.frame)
        await rig.terminal.waitForWrites(Rig.openingWrites + 1)
        // Ctrl-] then q in a legacy terminal, from
        // ghostty-1.4.0-macos-legacy.tsv, row "ctrl+]".
        rig.terminal.type("\u{1D}q")

        let result = await outcome
        await rig.transport.finish()
        #expect(result.exitCode == .success)
        #expect(result.standardError.isEmpty)
        let drawing = try #require(
            FrameDrawing.whole(Rig.frame, at: Rig.placement, band: .lowest, clearing: .all))
        #expect(Array(rig.terminal.written.dropFirst(Rig.openingWrites)) == [drawing, Rig.leave])
        #expect(start.stream.stopCount == 1)
        #expect(await rig.registry.current().isEmpty)
    }

    // The app holds a refused CLI's connection for a while; here that
    // wait ends at once.
    @Test("a CLI outside an SSH session is told why the app refuses it")
    func deniedEndToEnd() async {
        let rig = Rig(peer: Rig.outsideSSH, sleeper: FakePollSleeper(.immediate))

        let outcome = await rig.run(["list"])
        await rig.transport.finish()

        #expect(outcome.exitCode == .failure)
        #expect(outcome.standardOutput.isEmpty)
        #expect(
            outcome.standardError
                == "sashwire: sashwire must run inside an SSH session to this Mac "
                + "(not inside tmux or screen).\n")
    }

    @Test(
        "a window closing before its first frame ends the show with the reason, terminal restored")
    func windowClosedEndToEnd() async throws {
        let rig = Rig(terminal: FakeTerminal(.size(Rig.fullSize)))
        async let outcome = rig.run(["show", "Safari"])
        let start = try await rig.startShowing()

        start.sink.end(.windowClosed)

        let result = await outcome
        await rig.transport.finish()
        #expect(result.exitCode == .failure)
        #expect(result.standardError == "sashwire: The window was closed.\n")
        #expect(rig.terminal.written.last == Rig.leave)
        #expect(rig.terminal.restoreCount == 1)
        #expect(await rig.registry.current().isEmpty)
    }
}

// One CLI run, as user 501 in an SSH session from 10.0.0.12, against an
// app session whose catalog lists Safari's window 42, "GitHub", unless a
// test gives other windows; it finds the bundles a test gives, none by
// default, and starts apps with a test's launcher, one that fails by
// default.
struct EndToEndRig {
    static let userID: UInt32 = 501

    static let sshConnection = "10.0.0.12 52144 10.0.0.2 22"

    // A signed CLI run from zsh inside an SSH session.
    static let inSSH = PeerFacts(
        uid: userID, signature: .satisfiesRequirement, runtime: .hardened,
        ancestors: [
            PeerAncestor(pid: 900, path: "/bin/zsh", uid: userID),
            PeerAncestor(pid: 700, path: "/usr/libexec/sshd-session", uid: 0),
            PeerAncestor(pid: 1, path: "/sbin/launchd", uid: 0),
        ])

    // The same CLI run from a local Terminal: no SSH server above it.
    static let outsideSSH = PeerFacts(
        uid: userID, signature: .satisfiesRequirement, runtime: .hardened,
        ancestors: [
            PeerAncestor(pid: 900, path: "/bin/zsh", uid: userID),
            PeerAncestor(pid: 1, path: "/sbin/launchd", uid: 0),
        ])

    // Safari's window 42, "GitHub", 1440 × 900 points at (100, 100).
    static let safari = CatalogWindow(
        id: 42, layer: 0, appPID: 100, bundleID: "com.apple.Safari", appName: "Safari",
        title: "GitHub", frame: rect(100, 100, 1440, 900))

    // The main display: 1440 × 900 points at the origin, Retina.
    static let main = DisplayInfo(id: 1, frame: rect(0, 0, 1440, 900), scale: 2)

    // 24 rows by 80 columns of 10 × 20-pixel cells.
    static let fullSize = TerminalWindowSize(
        rows: 24, columns: 80, pixelWidth: 800, pixelHeight: 480)

    // The terminal's answer to the probe: graphics accepted, then DA1.
    static let ok = "\u{1B}_Gi=31;OK\u{1B}\\\u{1B}[?62c"

    // The probe, entering the session and the title row.
    static let openingWrites = 3

    // A 16 × 10 frame of window 42.
    static let frame = Frame(
        windowID: 42, sequence: 1, width: 16, height: 10, bytesPerRow: 64, dirtyRects: [],
        pixels: Data(repeating: 0x7F, count: 640))

    // Where `frame` is drawn in `fullSize`: letterboxed under the title row.
    static let placement = Placement(column: 3, row: 1, columns: 74, rows: 23)

    // The bytes that turn legacy input off (the answer `ok` has no
    // keyboard flags or mode 1016), delete every image and leave the
    // session, then ask for DA1, whose answer ends the drain.
    static let leave = Data(
        (TerminalControl.disableInput(InputModes(keyboard: .legacy, mouse: .cells))
            + TerminalControl.leaveSession + "\u{1B}[c").utf8)

    // The terminal's answer to that DA1 query.
    static let drainAnswer = "\u{1B}[?62c"

    let terminal: FakeTerminal
    let capture = FakeCapture()
    let registry = ShareRegistry { _ in }
    let log = RecordingLog()
    let poster = FakePoster()
    let focus = FakeFocus(states: [])
    let permissions = FakePermissions()
    let settings = FakeSettings()
    let launcher: FakeLauncher
    let transport: PairTransport

    // A run in `terminal` whose app session sees a CLI described by `peer`,
    // lists `windows`, finds `bundles`, starts apps with `launcher` and
    // waits on `sleeper`, whose waits by default never end.
    init(
        peer: PeerFacts = inSSH, terminal: FakeTerminal = FakeTerminal(.notATerminal),
        windows: [CatalogWindow] = [safari], bundles: [ScannedBundle] = [],
        launcher: FakeLauncher = FakeLauncher(.fails),
        sleeper: FakePollSleeper = FakePollSleeper(.never)
    ) {
        self.terminal = terminal
        self.launcher = launcher
        let dependencies = SessionDependencies(
            catalog: FakeCatalog(windows),
            reader: FakeReader([
                .window(WindowSnapshot(frame: Self.safari.frame, displays: [Self.main]))
            ]),
            resizer: FakeResizer(),
            capture: capture,
            backdrops: FakeBackdrops(),
            permissions: permissions,
            settings: settings,
            registry: registry,
            log: log,
            policy: PeerPolicy(ownerUID: Self.userID),
            ownBundleID: "org.vinnyt.sashwire",
            sleeper: sleeper,
            input: InputDependencies(
                poster: poster, focus: focus, sleeper: FakePollSleeper(.immediate),
                clock: FakeInputClock()),
            launching: LaunchDependencies(scanner: FakeAppScanner(bundles), launcher: launcher),
            places: FakePlaces(),
            bringing: FakeBringing()
        )
        transport = PairTransport(
            userID: Self.userID, verifier: FakeVerifier(.facts(peer)),
            dependencies: dependencies, appEnd: { SocketConnection($0) })
    }

    // `sashwire` with `arguments`, sleeping on `sleeper` and timing the
    // limit on each of the app's answers on `answerTimer`. By default the
    // probe's and the drain's timeouts never fire, nor does any ticker or
    // that limit; the terminal answers the drain's DA1 query, as every
    // terminal does.
    func run(
        _ arguments: [String], sleeper: FakeSleeper = FakeSleeper(.never),
        answerTimer: FakeSleeper = FakeSleeper(.never)
    ) async -> CLIOutcome {
        let terminal = terminal
        let answering = Task {
            await terminal.waitForWrite(where: Self.asksForDrain)
            guard !Task.isCancelled else {
                return
            }

            terminal.type(Self.drainAnswer)
        }
        defer { answering.cancel() }

        let environment = CLIEnvironment(
            transport: transport,
            runner: FakeRunner([]),
            sleeper: sleeper,
            answerTimer: answerTimer,
            questionTimer: FakeSleeper(.never),
            questionLead: FixedQuestionLead(.zero),
            stopwatch: FakeStopwatch(),
            timingLog: RecordingTimingLog(),
            terminal: terminal,
            sshConnection: Self.sshConnection,
            resolvedExecutable: nil,
            userID: Self.userID
        )
        return await CLIRunner.run(arguments, environment: environment)
    }

    // Answers the probe with `answer` once it is written, then returns the
    // capture the app session started for the CLI's `show`.
    func startShowing(answer: String = ok) async throws -> FakeCapture.Start {
        await terminal.waitForWrites(1)
        terminal.type(answer)
        await log.wait(for: .sharing(windowID: 42))
        return try #require(capture.started.first)
    }

    // Whether `bytes` are the cleanup's last write, in either keyboard
    // protocol: it leaves the session, then asks for DA1.
    static func asksForDrain(_ bytes: Data) -> Bool {
        let text = String(bytes: bytes, encoding: .utf8) ?? ""
        return text.hasSuffix(FrameDrawing.endSession + TerminalControl.deviceAttributesQuery)
    }

    // The rectangle `width` × `height` with its top-left corner at `x`, `y`.
    static func rect(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> Rect {
        Rect(origin: Point(x: x, y: y), size: Size(width: width, height: height))
    }
}
