import SashwireCore

/// Opens the About window, and opens the links chosen in it.
///
/// There is one window: choosing About while it is open brings it
/// forward. Each open reads the version and compares it with the one
/// remembered from the last open; when it is newer, the page announces
/// the update with a confetti burst. The version is remembered, so the
/// burst plays once per update. An open with nothing remembered only
/// remembers.
///
/// A launch fills in a missing memory: with the version before About
/// when Sashwire ran here before (an update from 0.1.0, which celebrates
/// at the first open), and with this version on a fresh install (which
/// never celebrates). An earlier launch's login item offer, or setup's
/// record saved by one, means Sashwire ran here before.
@MainActor
public final class AboutController {
    private let dependencies: AboutDependencies

    // The window, built on the first open; a launch never builds it.
    private lazy var window = dependencies.makeWindow()

    // True from `present` until the window sends `.closed`.
    private var windowOpen = false

    /// A controller over `dependencies`.
    public init(dependencies: AboutDependencies) {
        self.dependencies = dependencies
    }

    /// Sashwire.app started and claimed its socket. When no version is
    /// remembered, remembers `AboutDefaults.versionBeforeAbout` if an
    /// earlier launch offered the login item or saved setup's record, else
    /// this version. Runs before `LoginItemController.launched()` and
    /// `SetupCoordinator.launched()`, whose offer and record on a fresh
    /// install would otherwise read as an earlier run.
    public func launched() {
        guard dependencies.memory.lastSeenVersion() == nil else {
            return
        }

        let ranBefore = dependencies.loginItem.wasOffered() || dependencies.setup.wasSaved()
        dependencies.memory.remember(ranBefore ? AboutDefaults.versionBeforeAbout : current)
    }

    /// The person chose "About Sashwire…": the window opens, focused, or
    /// comes forward if it is already open. Opening remembers this
    /// version when it isn't the one remembered.
    public func open() {
        if windowOpen {
            window.bringForward()
            return
        }

        let current = current
        let lastSeen = dependencies.memory.lastSeenVersion()
        if lastSeen != current {
            dependencies.memory.remember(current)
        }

        windowOpen = true
        window.present(page(current: current, lastSeen: lastSeen)) { [weak self] event in
            self?.handle(event)
        }
    }

    // This copy's version; Sashwire's own release outside a bundle.
    private var current: String {
        dependencies.version.shortVersion() ?? SashwireVersion.release
    }

    // The page for `current`, which announces an update from `lastSeen`.
    private func page(current: String, lastSeen: String?) -> AboutPage {
        let licenses = License.allCases.map { license in
            LicenseText(
                license: license,
                text: AboutContent.licenseText(license, reader: dependencies.resources))
        }
        return AboutPage(
            version: AboutContent.versionLine(current),
            notice: AboutContent.updatedNotice(current: current, lastSeen: lastSeen),
            licenses: licenses)
    }

    private func handle(_ event: AboutWindowEvent) {
        switch event {
        case .choseLink(let address):
            dependencies.links.open(address)
        case .closed:
            windowOpen = false
        }
    }
}
