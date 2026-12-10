// The protocols the About window uses to reach macOS, and the values
// they carry. SashwireMac adapts them to the system; tests use the fakes
// in SashwireTestSupport.

/// Reads this copy of Sashwire.app's version.
public protocol VersionReading: Sendable {
    /// The bundle's `CFBundleShortVersionString`, such as "0.2.0"; nil
    /// outside a bundle.
    func shortVersion() -> String?
}

/// Reads text files in this copy of Sashwire.app's `Contents/Resources`.
public protocol ResourceReading: Sendable {
    /// The UTF-8 text of the file `name`; nil when it is missing or
    /// unreadable.
    func text(named name: String) -> String?
}

/// Where the About window's memory lives in Sashwire.app's defaults.
public enum AboutDefaults {
    /// The key of the last version About was opened in.
    public static let lastSeenVersionKey = "aboutLastSeenVersion"

    /// The last release without the About window, which never stored a
    /// version: a launch remembers it for a Sashwire that ran before, so
    /// the first About open after the update celebrates.
    static let versionBeforeAbout = "0.1.0"
}

/// Keeps the last version the About window was opened in, between
/// launches.
public protocol AboutMemory: Sendable {
    /// The version remembered last; nil when About has never opened.
    func lastSeenVersion() -> String?

    /// Keeps `version` for later opens.
    func remember(_ version: String)
}

/// Opens web addresses in the default browser.
public protocol LinkOpening: Sendable {
    /// Opens `address`, an absolute `https` address.
    func open(_ address: String)
}

/// What the person did in the About window.
public enum AboutWindowEvent: Equatable, Sendable {
    /// Chose a link to `address`: the credit, an acknowledgement or the
    /// website.
    case choseLink(String)

    /// Closed the window.
    case closed
}

/// What the About window shows: the version, an update just arrived, and
/// the licenses. The rest of its text is `AboutContent`'s.
public struct AboutPage: Equatable, Sendable {
    /// The line under the tagline, such as "Version 0.2.0".
    public let version: String

    /// "Updated to X.Y.Z", the first time About opens after the version
    /// changed; nil otherwise.
    public let notice: String?

    /// Each license's text, in `License.allCases` order.
    public let licenses: [LicenseText]

    /// A page showing `version`, `notice` and `licenses`. Xcode's previews
    /// build pages with it, as `AboutController` does.
    public init(version: String, notice: String?, licenses: [LicenseText]) {
        self.version = version
        self.notice = notice
        self.licenses = licenses
    }

    /// Whether the window plays a short confetti burst as it shows: only
    /// with the notice.
    public var celebrates: Bool {
        notice != nil
    }
}

/// One license as Licenses shows it.
public struct LicenseText: Equatable, Sendable {
    /// Which license.
    public let license: License

    /// Its text, or `AboutContent.licenseMissing`.
    public let text: String

    /// `license` reading `text`.
    public init(license: License, text: String) {
        self.license = license
        self.text = text
    }
}

/// The About window: one window, which shows a page and comes forward.
@MainActor
public protocol AboutWindowShowing {
    /// Shows `page`, focused and in front. What the person does from now
    /// on goes to `events`, until the window sends `.closed`.
    func present(_ page: AboutPage, events: @escaping @MainActor (AboutWindowEvent) -> Void)

    /// Brings the window, already showing, to the front and focuses it.
    func bringForward()
}

/// Everything the About window reaches macOS through.
public struct AboutDependencies {
    /// Reads this copy's version.
    public let version: any VersionReading

    /// Reads the licenses in `Contents/Resources`.
    public let resources: any ResourceReading

    /// Keeps the last version About was opened in.
    public let memory: any AboutMemory

    /// The login item's memory. Every launch since 0.1.0 offers the item
    /// first thing, so an offer on record means Sashwire ran here before.
    public let loginItem: any LoginItemMemory

    /// Setup's memory. Since 0.1.0, setup saves its record whenever its
    /// window opens, so a saved record also means Sashwire ran here
    /// before.
    public let setup: any SetupMemory

    /// Opens the credit's, the acknowledgements' and the website's links.
    public let links: any LinkOpening

    /// Builds the window, on the first open.
    public let makeWindow: @MainActor () -> any AboutWindowShowing

    /// Dependencies for the About controller.
    public init(
        version: any VersionReading,
        resources: any ResourceReading,
        memory: any AboutMemory,
        loginItem: any LoginItemMemory,
        setup: any SetupMemory,
        links: any LinkOpening,
        makeWindow: @escaping @MainActor () -> any AboutWindowShowing
    ) {
        self.version = version
        self.resources = resources
        self.memory = memory
        self.loginItem = loginItem
        self.setup = setup
        self.links = links
        self.makeWindow = makeWindow
    }
}
