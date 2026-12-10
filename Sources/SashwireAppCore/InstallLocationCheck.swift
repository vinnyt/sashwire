/// What the person chose in the alert asking them to move Sashwire.
public enum MoveChoice: Equatable, Sendable {
    /// Open Applications Folder: Finder opens it, then Sashwire quits.
    case openApplicationsFolder

    /// Quit.
    case quit
}

/// Asks the person, at the Mac, to move Sashwire to Applications, opens a
/// folder in Finder, and quits.
@MainActor
public protocol MovePrompting {
    /// Shows `MoveText`'s alert in front of other apps' windows, and waits
    /// until the person presses a button: the one pressed.
    func askToMove() -> MoveChoice

    /// Opens the folder at `path` in Finder.
    func openFolder(_ path: String)

    /// Quits Sashwire.app the normal way.
    func quit()
}

/// The words of the alert asking to move Sashwire. They appear only in an
/// AppKit alert, never in a terminal.
public enum MoveText {
    /// The alert's title.
    public static let title = "Move Sashwire to Applications"

    /// The alert's text, under the title. Only a Finder drag turns
    /// translocation off, so it names Finder.
    public static let body =
        "In Finder, drag Sashwire to your Applications folder, then open it from there. "
        + "Updates, the login item and the command-line tool only work from there."

    /// The default button: opens Applications in Finder, then quits.
    public static let openFolderTitle = "Open Applications Folder"

    /// The other button: quits.
    public static let quitTitle = "Quit"
}

/// Sashwire.app's first decision at launch: whether this copy runs from
/// somewhere it can stay. A copy macOS translocated, or one on a
/// read-only volume such as a disk image, can't update, open at login or
/// keep a working command-line tool, so it asks to be moved and quits
/// before anything else starts.
@MainActor
public struct InstallLocationCheck {
    // The system's Applications folder, and the path of the person's own
    // after their home folder.
    private static let applications = "/Applications"

    private let bundle: String
    private let homeDirectory: String
    private let inspector: any ToolPathInspecting
    private let prompt: any MovePrompting
    private let log: any SessionLog

    /// A check of the copy whose bundle is at `bundle`, for the person
    /// whose home folder is `homeDirectory`, which reads the file system
    /// with `inspector`, asks and quits with `prompt`, and logs to `log`.
    public init(
        bundle: String, homeDirectory: String, inspector: any ToolPathInspecting,
        prompt: any MovePrompting, log: any SessionLog
    ) {
        self.bundle = bundle
        self.homeDirectory = homeDirectory
        self.inspector = inspector
        self.prompt = prompt
        self.log = log
    }

    /// Reads where this copy runs from, then runs `start`, which starts
    /// everything else: setup, the login item, updates and sharing. A copy
    /// that has to move never runs `start`: it shows one alert, opens
    /// Applications in Finder if the person chose so, and quits. A volume
    /// that can't be read logs one line and runs `start`: Sparkle and the
    /// tool link check again; the login item doesn't. A compressed disk
    /// image, as apps ship on, always reports read-only, so unknown can't
    /// hide one in practice.
    public func launch(start: () -> Void) {
        let volume = inspector.volumeAccess(at: bundle)
        switch InstallLocation.of(bundle: bundle, volume: volume) {
        case .translocated, .readOnlyVolume:
            askToMove()
        case .unknown:
            log.record(.installLocationUnknown)
            start()
        case .normal:
            start()
        }
    }

    // Asks once, opens Applications if chosen, and quits either way.
    private func askToMove() {
        if prompt.askToMove() == .openApplicationsFolder {
            prompt.openFolder(applicationsFolder())
        }

        prompt.quit()
    }

    // The folder Open Applications Folder opens: ~/Applications when
    // following it reaches something, through any link, since Sparkle
    // updates a copy there without an administrator's password;
    // /Applications otherwise.
    private func applicationsFolder() -> String {
        let own = homeDirectory + Self.applications
        return inspector.resolves(at: own) ? own : Self.applications
    }
}
