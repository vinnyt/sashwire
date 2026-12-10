import SashwireTestSupport
import Testing

@testable import SashwireAppCore

private let bundleHelper = "/Applications/Sashwire.app/Contents/Helpers/sashwire"
private let otherHelper = "/Users/v/Applications/Sashwire.app/Contents/Helpers/sashwire"
private let link = "/usr/local/bin/sashwire"
private let homebrewLink = "/opt/homebrew/bin/sashwire"

// A copy opened where it was downloaded, which macOS runs from a
// temporary copy (App Translocation), and one opened on a disk image.
private let translocatedHelper =
    "/private/var/folders/x1/abc123/T/AppTranslocation/6A1D9C2E-0F3B-4C5D-8E7F-9A0B1C2D3E4F"
    + "/d/Sashwire.app/Contents/Helpers/sashwire"
private let diskImage = "/Volumes/Sashwire"
private let diskImageHelper = diskImage + "/Sashwire.app/Contents/Helpers/sashwire"

// A file system the installer can link in, and the AppleScript it runs
// there. The label names the case in test output.
struct LinkableSystem: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let paths: [String: ToolPathState]
    let script: String
}

private let linkable = [
    LinkableSystem(
        testDescription: "nothing at /usr/local/bin/sashwire", paths: [:],
        script: #"do shell script "/bin/mkdir -p /usr/local/bin && "#
            + #"/bin/test ! -d /usr/local/bin/sashwire && /bin/ln -sh "#
            + #"'/Applications/Sashwire.app/Contents/Helpers/sashwire' "#
            + #"/usr/local/bin/sashwire" with administrator privileges"#),
    LinkableSystem(
        testDescription: "another copy's link there",
        paths: [
            link: .link(pointingTo: "/Users/v/Applications/Sashwire.app/Contents/Helpers/sashwire")
        ],
        script: #"do shell script "/bin/test -L /usr/local/bin/sashwire && /bin/ln -sfh "#
            + #"'/Applications/Sashwire.app/Contents/Helpers/sashwire' "#
            + #"/usr/local/bin/sashwire" with administrator privileges"#),
]

// A file system where the installer has nothing to link, and what it
// says instead. The label names the case in test output.
struct SettledSystem: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let paths: [String: ToolPathState]
    let message: ToolInstallMessage
}

private let settled = [
    SettledSystem(
        testDescription: "already installed", paths: [link: .link(pointingTo: bundleHelper)],
        message: ToolInstallText.alreadyInstalled),
    SettledSystem(
        testDescription: "Homebrew's link",
        paths: [homebrewLink: .link(pointingTo: "../Cellar/sashwire/0.1.0/bin/sashwire")],
        message: ToolInstallText.homebrewInstalled),
    SettledSystem(
        testDescription: "something else there", paths: [link: .otherFile],
        message: ToolInstallText.blocked),
]

// Install Command-Line Tool…: reads what is there, makes the link behind
// one password prompt, and says what happened. The fakes stand for the
// file system, the prompt and the alert.
@MainActor
@Suite("Tool installer")
struct ToolInstallerTests {
    // An installer of `helper` over `paths`, whose prompt ends as `outcome`.
    @MainActor
    struct Rig {
        let runner: FakePrivilegedRunner
        let presenter = FakeToolInstallPresenter()
        let installer: ToolInstaller

        init(
            helper: String = bundleHelper, paths: [String: ToolPathState] = [:],
            readOnlyVolumes: [String] = [], gone: Set<String> = [],
            outcome: ToolInstallOutcome = .installed
        ) {
            runner = FakePrivilegedRunner(outcome)
            installer = ToolInstaller(
                helper: helper,
                inspector: FakeToolPathInspector(
                    paths, readOnlyVolumes: readOnlyVolumes, gone: gone),
                runner: runner, presenter: presenter)
        }
    }

    // MARK: - A copy that can't install the tool

    @Test("a copy macOS translocated shows the move message and links nothing")
    func translocatedRefused() {
        let rig = Rig(helper: translocatedHelper)

        rig.installer.install()

        #expect(rig.runner.scripts.isEmpty)
        #expect(rig.presenter.shown == [ToolInstallText.unavailable(.needsMove)])
    }

    @Test(
        "a copy on a read-only volume, such as a disk image, shows the move message and links nothing"
    )
    func readOnlyRefused() {
        let rig = Rig(helper: diskImageHelper, readOnlyVolumes: [diskImage])

        rig.installer.install()

        #expect(rig.runner.scripts.isEmpty)
        #expect(rig.presenter.shown == [ToolInstallText.unavailable(.needsMove)])
    }

    @Test("a copy whose helper can't be read says it is missing and links nothing")
    func helperMissingRefused() {
        let rig = Rig(gone: [bundleHelper])

        rig.installer.install()

        #expect(rig.runner.scripts.isEmpty)
        #expect(rig.presenter.shown == [ToolInstallText.unavailable(.helperMissing)])
    }

    // Homebrew's link points into its own copy, so it keeps working.
    @Test("a translocated copy beside Homebrew's link shows Homebrew's message and links nothing")
    func translocatedBesideHomebrew() {
        let rig = Rig(
            helper: translocatedHelper,
            paths: [homebrewLink: .link(pointingTo: "../Cellar/sashwire/0.1.0/bin/sashwire")])

        rig.installer.install()

        #expect(rig.runner.scripts.isEmpty)
        #expect(rig.presenter.shown == [ToolInstallText.homebrewInstalled])
    }

    // MARK: - Homebrew's link must work

    // The cask's app was deleted by hand, leaving its link.
    @Test("a translocated copy beside a Homebrew link that leads nowhere shows the move message")
    func translocatedBesideDanglingHomebrew() {
        let rig = Rig(
            helper: translocatedHelper, paths: [homebrewLink: .link(pointingTo: bundleHelper)],
            gone: [bundleHelper])

        rig.installer.install()

        #expect(rig.runner.scripts.isEmpty)
        #expect(rig.presenter.shown == [ToolInstallText.unavailable(.needsMove)])
    }

    @Test("a copy that can stay links as usual beside a Homebrew link that leads nowhere")
    func linksBesideDanglingHomebrew() {
        let rig = Rig(
            helper: otherHelper, paths: [homebrewLink: .link(pointingTo: bundleHelper)],
            gone: [bundleHelper])

        rig.installer.install()

        #expect(
            rig.runner.scripts == [
                #"do shell script "/bin/mkdir -p /usr/local/bin && "#
                    + #"/bin/test ! -d /usr/local/bin/sashwire && /bin/ln -sh "#
                    + #"'/Users/v/Applications/Sashwire.app/Contents/Helpers/sashwire' "#
                    + #"/usr/local/bin/sashwire" with administrator privileges"#
            ])
        #expect(rig.presenter.shown == [ToolInstallText.installed])
    }

    // Homebrew linked this very copy, whose helper is gone.
    @Test("a damaged copy that Homebrew linked says its tool is missing")
    func damagedHomebrewCopy() {
        let rig = Rig(paths: [homebrewLink: .link(pointingTo: bundleHelper)], gone: [bundleHelper])

        rig.installer.install()

        #expect(rig.runner.scripts.isEmpty)
        #expect(rig.presenter.shown == [ToolInstallText.unavailable(.helperMissing)])
    }

    // Only the volume holding this copy counts.
    @Test("a copy in /Applications still links while a disk image is mounted read-only")
    func applicationsLinks() {
        let rig = Rig(readOnlyVolumes: [diskImage])

        rig.installer.install()

        #expect(rig.runner.scripts.count == 1)
        #expect(rig.presenter.shown == [ToolInstallText.installed])
    }

    // Setup's tool step reads it, so it says the same.
    @Test(
        "step reads a translocated copy or one on a read-only volume as having to move first",
        arguments: [(translocatedHelper, []), (diskImageHelper, [diskImage])]
    )
    func stepNeedsMove(helper: String, readOnlyVolumes: [String]) {
        let rig = Rig(helper: helper, readOnlyVolumes: readOnlyVolumes)

        #expect(rig.installer.step() == .unavailable(.needsMove))
        #expect(rig.runner.scripts.isEmpty)
        #expect(rig.presenter.shown.isEmpty)
    }

    @Test(
        "the installer runs the link and shows the installed message with the copy line",
        arguments: linkable)
    func installs(_ system: LinkableSystem) {
        let rig = Rig(paths: system.paths)

        rig.installer.install()

        #expect(rig.runner.scripts == [system.script])
        #expect(rig.presenter.shown == [ToolInstallText.installed])
        #expect(rig.presenter.shown.first?.copyLine == #"export PATH="/usr/local/bin:$PATH""#)
    }

    @Test(
        "a cancelled prompt shows nothing; a failed one shows the failure message, which names the helper"
    )
    func cancelledOrFailed() {
        let cancelled = Rig(outcome: .cancelled)
        let awkward = "/Applications/My Apps/Ca'se.app/Contents/Helpers/sashwire"
        let failed = Rig(helper: awkward, outcome: .failed)

        cancelled.installer.install()
        failed.installer.install()

        #expect(cancelled.runner.scripts.count == 1)
        #expect(cancelled.presenter.shown.isEmpty)
        #expect(failed.runner.scripts.count == 1)
        #expect(failed.presenter.shown == [ToolInstallText.failed(helper: awkward)])
        #expect(
            failed.presenter.shown.first?.body.hasSuffix(
                #"sudo ln -s '/Applications/My Apps/Ca'\''se.app/Contents/Helpers/sashwire' "#
                    + "/usr/local/bin/sashwire") == true)
    }

    // Setup's tool step reads the same answer, so it can't disagree with
    // what Install… then does.
    @Test(
        "step reads what installing would do, and neither runs nor shows anything",
        arguments: [
            ([:], ToolInstallStep.link(.create)),
            ([link: .link(pointingTo: bundleHelper)], .alreadyInstalled),
            (
                [homebrewLink: .link(pointingTo: "../Cellar/sashwire/0.1.0/bin/sashwire")],
                .homebrewInstalled
            ),
            ([link: .otherFile], .blocked),
            (
                [
                    link: .link(
                        pointingTo: "/Users/v/Applications/Sashwire.app/Contents/Helpers/sashwire")
                ],
                .link(.replace)
            ),
        ] as [([String: ToolPathState], ToolInstallStep)]
    )
    func step(paths: [String: ToolPathState], expected: ToolInstallStep) {
        let rig = Rig(paths: paths)

        #expect(rig.installer.step() == expected)
        #expect(rig.runner.scripts.isEmpty)
        #expect(rig.presenter.shown.isEmpty)
    }

    @Test(
        "already installed, Homebrew and blocked show their messages without running anything",
        arguments: settled)
    func showsWithoutRunning(_ system: SettledSystem) {
        let rig = Rig(paths: system.paths)

        rig.installer.install()

        #expect(rig.runner.scripts.isEmpty)
        #expect(rig.presenter.shown == [system.message])
    }
}
