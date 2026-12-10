import SashwireCore

/// What is at a path, read without following a symbolic link.
public enum ToolPathState: Equatable, Sendable {
    /// Nothing is there.
    case missing

    /// A symbolic link, pointing to the path stored in it: absolute or
    /// relative, and never resolved.
    case link(pointingTo: String)

    /// Anything other than a symbolic link: a file, a folder or anything
    /// else.
    case otherFile
}

/// Whether the volume holding a path can be written.
public enum VolumeAccess: Equatable, Sendable {
    /// It can be written.
    case writable

    /// It is mounted read-only, as a disk image is, or the copy macOS runs
    /// a translocated app from.
    case readOnly

    /// It couldn't be read, as when nothing is at the path.
    case unknown
}

/// Why this copy of Sashwire can't install the command-line tool.
public enum ToolInstallProblem: Equatable, Sendable {
    /// It runs from a disk image or from a temporary copy macOS made (App
    /// Translocation), so a link to it would break once that copy is
    /// gone: it has to be in Applications first.
    case needsMove

    /// Its helper can't be read, as when it is missing from a damaged
    /// copy: there is nothing to link.
    case helperMissing
}

/// How the link at `/usr/local/bin/sashwire` is made.
public enum ToolLink: Equatable, Sendable {
    /// Nothing is there: a new link.
    case create

    /// A link into another copy of Sashwire.app is there: it now points
    /// at this copy.
    case replace
}

/// What Install Command-Line Tool… does, given what is there now.
public enum ToolInstallStep: Equatable, Sendable {
    /// `/usr/local/bin/sashwire` already links to this copy: nothing to
    /// do.
    case alreadyInstalled

    /// Homebrew's working link is there, so `/usr/local/bin` is left
    /// alone.
    case homebrewInstalled

    /// Something Sashwire didn't make is there, so it is left alone.
    case blocked

    /// This copy can't install it, for the reason given: nothing is
    /// linked.
    case unavailable(ToolInstallProblem)

    /// Makes the link as said, behind one password prompt.
    case link(ToolLink)
}

/// How the password prompt and the command behind it ended.
public enum ToolInstallOutcome: Equatable, Sendable {
    /// The command ran and succeeded: the link is made.
    case installed

    /// The person cancelled the password prompt: nothing ran.
    case cancelled

    /// macOS refused the password, or the command failed.
    case failed
}

/// Reads what is at a path, without following a symbolic link, whether
/// following it reaches something, and whether the volume holding a path
/// can be written.
@MainActor
public protocol ToolPathInspecting {
    /// What is at `path`: a link is reported as a link, never as what it
    /// points to.
    func state(at path: String) -> ToolPathState

    /// Whether following `path`, through any links, reaches something:
    /// false when nothing is there, and for a link whose target is gone.
    func resolves(at path: String) -> Bool

    /// Whether the volume holding `path` can be written; unknown when that
    /// can't be read, as when nothing is at `path`.
    func volumeAccess(at path: String) -> VolumeAccess
}

/// Runs an AppleScript whose shell command needs administrator
/// privileges, so macOS asks for a password first.
@MainActor
public protocol PrivilegedRunning {
    /// Runs `appleScript` and waits until it ends.
    func run(appleScript: String) -> ToolInstallOutcome
}

/// Tells the person, at the Mac, how installing went.
@MainActor
public protocol ToolInstallPresenting {
    /// Shows `message` and waits until the person dismisses it. A copy
    /// line, when there is one, gets a button that copies it.
    func show(_ message: ToolInstallMessage)
}

// Homebrew's link at /opt/homebrew/bin/sashwire, as the plan reads it.
enum HomebrewLink: Equatable, Sendable {
    // Nothing there that works: nothing, or a link whose target is gone,
    // as when the cask's app was deleted by hand.
    case missing

    // Something that works: a link whose target is there, as stored in
    // it, or another file.
    case working(ToolPathState)
}

// Where the link goes, and where Homebrew puts its own.
enum ToolInstallPaths {
    static let linkFolder = "/usr/local/bin"
    static let link = "/usr/local/bin/sashwire"
    static let homebrewLink = "/opt/homebrew/bin/sashwire"
}

// What installing does, from where this copy's `helper` is and what its
// `volume` reads as, what is at the link's path (`existing`) and
// Homebrew's link. A copy that can't install the tool links nothing.
// Only a link into a bundle named exactly Sashwire.app is replaced;
// anything else stays.
enum ToolInstallPlan {
    // Where any copy of Sashwire keeps its helper, after the folder that
    // holds the bundle.
    private static let sashwireHelper = "/Sashwire.app" + BundleLayout.helperPath

    static func step(
        helper: String, volume: VolumeAccess, existing: ToolPathState, homebrew: HomebrewLink
    ) -> ToolInstallStep {
        let problem = problem(helper: helper, volume: volume)

        // A link to this copy is installed whatever Homebrew did, while
        // the copy can stay; one to a copy that can't breaks with it.
        if problem == nil && existing == .link(pointingTo: helper) {
            return .alreadyInstalled
        }

        // Homebrew's working link counts, unless it leads into this very
        // copy, which can't install the tool: then it fails with it.
        if case .working(let state) = homebrew,
            problem == nil || state != .link(pointingTo: helper)
        {
            return .homebrewInstalled
        }

        if let problem {
            return .unavailable(problem)
        }

        switch existing {
        case .missing:
            return .link(.create)
        case .link(pointingTo: let target) where target.hasSuffix(sashwireHelper):
            return .link(.replace)
        case .link, .otherFile:
            return .blocked
        }
    }

    // Why this copy can't install the tool, or nil when it can. A volume
    // that can't be read means the helper isn't there to read, wherever
    // the copy is; a read-only or translocated copy has to move.
    private static func problem(helper: String, volume: VolumeAccess) -> ToolInstallProblem? {
        switch volume {
        case .unknown:
            return .helperMissing
        case .readOnly:
            return .needsMove
        case .writable:
            return InstallLocation.isTranslocated(helper) ? .needsMove : nil
        }
    }
}

// The command that makes the link, run as root, and the AppleScript that
// asks for the password and runs it.
//
// The path can change between the check and the prompt, so each command
// checks it again. Each guard holds for the path as it is when its
// `test` runs: that narrows the window, but the same shell runs `ln`
// just after, and the path can still change in between.
//
// - create: `ln -s` without `-f` fails on a file or a link, but would
//   make its link inside a folder or a link to one. `test ! -d` refuses
//   both, and `-h` stops `ln` following a link to a folder that appears
//   after the test. A real folder made between `test ! -d` and `ln`
//   still gets the link inside it.
// - replace: `test -L` runs it only while the path is a link, so `-f`
//   removes the link it found, and `-h` replaces a link to a folder
//   instead of linking inside it. A file swapped in between `test -L`
//   and `ln -sfh` is still replaced.
//
// On stock macOS only root can write /usr/local/bin, so only a process
// already running as root could change the path in either window.
enum ToolInstallCommand {
    private static let createPrefix =
        "/bin/mkdir -p \(ToolInstallPaths.linkFolder) && /bin/test ! -d \(ToolInstallPaths.link)"
        + " && /bin/ln -sh "
    private static let replacePrefix = "/bin/test -L \(ToolInstallPaths.link) && /bin/ln -sfh "
    private static let linkSuffix = " " + ToolInstallPaths.link

    private static let quote = "'"
    private static let escapedQuote = #"'\''"#
    private static let backslash = #"\"#
    private static let escapedBackslash = #"\\"#
    private static let doubleQuote = #"""#
    private static let escapedDoubleQuote = #"\""#
    private static let scriptPrefix = #"do shell script ""#
    private static let scriptSuffix = #"" with administrator privileges"#

    // The command that makes `link` to `helper`:
    //
    //     create:  /bin/mkdir -p /usr/local/bin && /bin/test ! -d /usr/local/bin/sashwire
    //                  && /bin/ln -sh '<helper>' /usr/local/bin/sashwire
    //     replace: /bin/test -L /usr/local/bin/sashwire
    //                  && /bin/ln -sfh '<helper>' /usr/local/bin/sashwire
    static func shell(_ link: ToolLink, helper: String) -> String {
        let prefix =
            switch link {
            case .create:
                createPrefix
            case .replace:
                replacePrefix
            }
        return prefix + shellWord(helper) + linkSuffix
    }

    // `shell` as an AppleScript string, run with administrator privileges.
    // Backslashes are escaped first, so those added before quotes aren't
    // doubled.
    static func appleScript(shell: String) -> String {
        let escaped =
            shell
            .replacing(backslash, with: escapedBackslash)
            .replacing(doubleQuote, with: escapedDoubleQuote)
        return scriptPrefix + escaped + scriptSuffix
    }

    // `text` as one shell word, always single-quoted, each `'` closed,
    // escaped and reopened:
    //
    //     /My Apps/Ca'se.app -> '/My Apps/Ca'\''se.app'
    static func shellWord(_ text: String) -> String {
        quote + text.replacing(quote, with: escapedQuote) + quote
    }
}
