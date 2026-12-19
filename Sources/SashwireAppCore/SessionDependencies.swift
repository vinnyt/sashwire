import SashwireCore

/// What an `AppSession` uses besides its connection and verifier.
public struct SessionDependencies: Sendable {
    /// Lists the windows that can be captured.
    public let catalog: any WindowCatalog

    /// Reads where a shared window is.
    public let reader: any WindowFrameReading

    /// Moves and resizes a shared window to fit its pane, and back.
    public let resizer: any WindowResizing

    /// Starts captures.
    public let capture: any CaptureService

    /// Makes the backdrop a shared window's Open or Save panel is shown
    /// over.
    public let backdrops: any BackdropMaking

    /// Reads the Screen Recording and Accessibility permissions.
    public let permissions: any PermissionReading

    /// Reads the "Allow remote viewing" switch.
    public let settings: any SharingSettings

    /// The app's shares, which the menu lists.
    public let registry: ShareRegistry

    /// Where session events are logged.
    public let log: any SessionLog

    /// The checks every connecting process must pass.
    public let policy: PeerPolicy

    /// Sashwire.app's own bundle ID, whose windows are never listed.
    public let ownBundleID: String

    /// How capture tracking waits between polls, and putting a window
    /// back between tries.
    public let sleeper: any PollSleeper

    /// What each share's input injector uses to reach the Mac.
    public let input: InputDependencies

    /// What the session lists and launches installed apps with.
    public let launching: LaunchDependencies

    /// Reads why a window off screen isn't on screen, for the list and
    /// for bringing it here.
    public let places: any PlaceReading

    /// Brings a window that isn't on screen here, and sends it back.
    public let bringing: any WindowBringing

    /// The places for refused peers held open, shared by every session.
    public let heldRefusals: HeldRefusals

    // The shared windows and their frames before they were fitted, shared
    // by every session that shares these dependencies, as a server's do.
    let fittedWindows = FittedWindows()

    // The shown windows and what bringing them here changed, shared the
    // same way: a window goes back only once its last share ends, in any
    // session.
    let broughtWindows = BroughtWindows()

    /// Dependencies for a session. Every session of one server must share
    /// `heldRefusals`.
    public init(
        catalog: any WindowCatalog,
        reader: any WindowFrameReading,
        resizer: any WindowResizing,
        capture: any CaptureService,
        backdrops: any BackdropMaking,
        permissions: any PermissionReading,
        settings: any SharingSettings,
        registry: ShareRegistry,
        log: any SessionLog,
        policy: PeerPolicy,
        ownBundleID: String,
        sleeper: any PollSleeper,
        input: InputDependencies,
        launching: LaunchDependencies,
        places: any PlaceReading,
        bringing: any WindowBringing,
        heldRefusals: HeldRefusals = HeldRefusals()
    ) {
        self.catalog = catalog
        self.reader = reader
        self.resizer = resizer
        self.capture = capture
        self.backdrops = backdrops
        self.permissions = permissions
        self.settings = settings
        self.registry = registry
        self.log = log
        self.policy = policy
        self.ownBundleID = ownBundleID
        self.sleeper = sleeper
        self.input = input
        self.launching = launching
        self.places = places
        self.bringing = bringing
        self.heldRefusals = heldRefusals
    }
}

extension SessionDependencies {
    // What each share's `WindowFitter` uses.
    var fitting: FitDependencies {
        FitDependencies(resizer: resizer, windows: fittedWindows, sleeper: sleeper, log: log)
    }

    // What each share's `WindowBringer` uses.
    var bringingHere: BringDependencies {
        BringDependencies(
            places: places, bringing: bringing, reader: reader, windows: broughtWindows,
            sleeper: sleeper, log: log)
    }
}
