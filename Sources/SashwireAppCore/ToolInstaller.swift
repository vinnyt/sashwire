/// Install Command-Line Tool…: links `/usr/local/bin/sashwire` to this
/// copy's helper, behind one password prompt, and says how it went.
@MainActor
public final class ToolInstaller {
    private let helper: String
    private let inspector: any ToolPathInspecting
    private let runner: any PrivilegedRunning
    private let presenter: any ToolInstallPresenting

    /// An installer of `helper`, the CLI's absolute path inside the
    /// running bundle. It reads the file system with `inspector`, runs the
    /// privileged command with `runner` and tells the person with
    /// `presenter`.
    public init(
        helper: String,
        inspector: any ToolPathInspecting,
        runner: any PrivilegedRunning,
        presenter: any ToolInstallPresenting
    ) {
        self.helper = helper
        self.inspector = inspector
        self.runner = runner
        self.presenter = presenter
    }

    /// Reads what is at `/usr/local/bin/sashwire` and whether Homebrew's
    /// link works, then makes or replaces the link behind one password
    /// prompt, or says why it didn't. A copy running from a disk image or
    /// a temporary copy macOS made, or missing its helper, links nothing
    /// and says what to do. A cancelled prompt shows nothing. Runs on the
    /// main thread until the person dismisses the message.
    public func install() {
        switch step() {
        case .alreadyInstalled:
            presenter.show(ToolInstallText.alreadyInstalled)
        case .homebrewInstalled:
            presenter.show(ToolInstallText.homebrewInstalled)
        case .blocked:
            presenter.show(ToolInstallText.blocked)
        case .unavailable(let problem):
            presenter.show(ToolInstallText.unavailable(problem))
        case .link(let link):
            makeLink(link)
        }
    }

    // What installing would do now, from where this copy's helper is and
    // what its volume reads as, what is at `/usr/local/bin/sashwire` and
    // Homebrew's link. Setup's tool step reads it too, so it agrees with
    // `install()`.
    func step() -> ToolInstallStep {
        ToolInstallPlan.step(
            helper: helper,
            volume: inspector.volumeAccess(at: helper),
            existing: inspector.state(at: ToolInstallPaths.link),
            homebrew: homebrew())
    }

    // Homebrew's link as the plan reads it: only one that reaches
    // something works. A cask app deleted by hand leaves its link behind.
    private func homebrew() -> HomebrewLink {
        guard inspector.resolves(at: ToolInstallPaths.homebrewLink) else {
            return .missing
        }

        return .working(inspector.state(at: ToolInstallPaths.homebrewLink))
    }

    // Runs the command that makes `link` and says how it went.
    private func makeLink(_ link: ToolLink) {
        let shell = ToolInstallCommand.shell(link, helper: helper)
        switch runner.run(appleScript: ToolInstallCommand.appleScript(shell: shell)) {
        case .installed:
            presenter.show(ToolInstallText.installed)
        case .cancelled:
            return
        case .failed:
            presenter.show(ToolInstallText.failed(helper: helper))
        }
    }
}
