import SashwireCore
import SashwireTestSupport

@testable import SashwireAppCore

// One `SetupCoordinator` with a fake on every seam, and the fakes to
// inspect. By default everything is granted, input is unavailable,
// nothing is remembered, nothing accepts SSH connections and the
// command-line tool is linked, so a launch leaves the window closed.
@MainActor
struct SetupRig {
    typealias Fixtures = AppCoreFixtures

    // What is at the command-line tool's paths when the rig starts.
    enum ToolFiles: Sendable {
        // /usr/local/bin/sashwire links to this copy's helper.
        case linked

        // Only Homebrew's link is there.
        case homebrew

        // Nothing is there.
        case missing

        // A file Sashwire didn't make is at /usr/local/bin/sashwire.
        case blocked

        func paths(helper: String) -> [String: ToolPathState] {
            switch self {
            case .linked:
                [ToolInstallPaths.link: .link(pointingTo: helper)]
            case .homebrew:
                [
                    ToolInstallPaths.homebrewLink: .link(
                        pointingTo: "../Cellar/sashwire/bin/sashwire")
                ]
            case .missing:
                [:]
            case .blocked:
                [ToolInstallPaths.link: .otherFile]
            }
        }
    }

    // The setup window's frame, in AppKit space (bottom-left origin, y up).
    static let windowFrame = Fixtures.rect(480, 300, 480, 300)

    let permissions: FakePermissions
    let system: FakeSetupSystem
    let finder: FakeSettingsWindows
    let memory: FakeSetupMemory
    let relauncher: FakeRelauncher
    let window: FakeSetupWindow
    let helper: FakeDragHelper
    let sleeper: FakePollSleeper

    // Sashwire's row in System Settings, the ring around it, and what the
    // ring's looks at the row wait on.
    let rows = FakeSettingsRows()
    let ring = FakeRowRing()
    let ringSleeper = FakePollSleeper(.stepped)

    // The tool's paths, its password prompt and its alerts. A prompt that
    // ends `.installed` links the tool to `toolHelper` as it returns.
    let toolFiles: FakeToolPathInspector
    let runner: FakePrivilegedRunner
    let presenter: FakeToolInstallPresenter
    let toolHelper: String

    let coordinator: SetupCoordinator

    // A coordinator over fakes set up as the arguments say. Each Remote
    // Login probe waits at `probeGate` before it answers; polls wait on
    // `sleeper`. The tool's password prompt ends as `install` says.
    init(
        screenRecording: Permission = .granted,
        accessibility: Permission = .granted,
        input: InputSupport = .unavailable,
        record: SetupRecord = .fresh,
        probes: [RemoteLoginProbe] = [.notAccepted],
        probeGate: Gate = Gate(.open),
        bundlePath: String = Fixtures.host.bundlePath,
        relaunch: FakeRelauncher.Mode = .succeeds,
        sleeper: FakePollSleeper = FakePollSleeper(.stepped),
        tool: ToolFiles = .linked,
        install: ToolInstallOutcome = .installed,
        control: ControlPermission = Fixtures.host.controlPermission
    ) {
        permissions = FakePermissions(
            screenRecording: screenRecording, accessibility: accessibility)
        system = FakeSetupSystem(probes: probes, gate: probeGate)
        finder = FakeSettingsWindows(.closed)
        memory = FakeSetupMemory(record)
        relauncher = FakeRelauncher(relaunch)
        window = FakeSetupWindow(frame: Self.windowFrame)
        helper = FakeDragHelper(layout: Fixtures.layout)
        self.sleeper = sleeper

        let helperPath = bundlePath + BundleLayout.helperPath
        let files = FakeToolPathInspector(tool.paths(helper: helperPath))
        let runner = FakePrivilegedRunner(install)
        if install == .installed {
            runner.onRun = { files.set(.link(pointingTo: helperPath), at: ToolInstallPaths.link) }
        }
        let presenter = FakeToolInstallPresenter()
        toolFiles = files
        self.runner = runner
        self.presenter = presenter
        toolHelper = helperPath

        let dependencies = SetupDependencies(
            permissions: permissions,
            settings: system,
            asking: system,
            settingsWindows: finder,
            remoteLogin: system,
            memory: memory,
            relauncher: relauncher,
            window: window,
            helper: helper,
            pointing: RowPointing(rows: rows, ring: ring, sleeper: ringSleeper),
            sleeper: sleeper,
            host: Self.host(bundlePath: bundlePath, control: control),
            input: input,
            tool: ToolInstaller(
                helper: helperPath, inspector: files, runner: runner, presenter: presenter)
        )
        coordinator = SetupCoordinator(dependencies: dependencies)
    }

    // Every focus the window was presented with, in order.
    var focuses: [SetupFocus] {
        window.presented.map(\.focus)
    }

    // The current step of the page last presented; nil if none was.
    var presentedStep: SetupStep? {
        window.presented.last?.page.current
    }

    // The fixture Mac, with Sashwire.app at `bundlePath` and the permission
    // to control apps in the form `control`.
    private static func host(bundlePath: String, control: ControlPermission) -> HostFacts {
        let host = Fixtures.host
        return HostFacts(
            userName: host.userName,
            localHostName: host.localHostName,
            homeDirectory: host.homeDirectory,
            bundlePath: bundlePath,
            processID: host.processID,
            controlPermission: control
        )
    }
}
