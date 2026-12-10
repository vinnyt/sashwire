import SashwireAppCore

/// A `ToolPathInspecting` over a file system held in memory: each path
/// reads as given or as last set, and any other path as missing. Every
/// volume is writable except those given as read-only, and unknown for
/// the paths given as gone. Nothing reaches the disk.
@MainActor
public final class FakeToolPathInspector: ToolPathInspecting {
    private static let separator = "/"

    private var paths: [String: ToolPathState]
    private let readOnlyVolumes: [String]
    private let gone: Set<String>

    /// A file system holding `paths`, each with what is there, where the
    /// volumes mounted at `readOnlyVolumes` are read-only. Nothing is at
    /// the paths in `gone`, as at a damaged copy's helper or a deleted
    /// app's: their volume can't be read, and a link to one leads nowhere.
    public init(
        _ paths: [String: ToolPathState] = [:], readOnlyVolumes: [String] = [],
        gone: Set<String> = []
    ) {
        self.paths = paths
        self.readOnlyVolumes = readOnlyVolumes
        self.gone = gone
    }

    /// Puts `state` at `path`, as a command run as root would.
    public func set(_ state: ToolPathState, at path: String) {
        paths[path] = state
    }

    /// What `paths` holds at `path`; `.missing` when it holds nothing.
    public func state(at path: String) -> ToolPathState {
        paths[path] ?? .missing
    }

    /// Whether `path` holds something other than a link, or a link whose
    /// target isn't gone. A relative target is read from the link's
    /// folder.
    public func resolves(at path: String) -> Bool {
        switch state(at: path) {
        case .missing:
            return false
        case .otherFile:
            return true
        case .link(pointingTo: let target):
            return !gone.contains(Self.absolute(target, from: path))
        }
    }

    /// Unknown when `path` is gone; read-only when it is a read-only
    /// volume's mount point or inside one; writable otherwise.
    public func volumeAccess(at path: String) -> VolumeAccess {
        guard !gone.contains(path) else {
            return .unknown
        }

        let inReadOnly = readOnlyVolumes.contains { volume in
            path == volume || path.hasPrefix(volume + Self.separator)
        }
        return inReadOnly ? .readOnly : .writable
    }

    // `target` as stored in the link at `link`, made absolute from the
    // link's folder when it is relative. Dots are left as they are.
    private static func absolute(_ target: String, from link: String) -> String {
        guard !target.hasPrefix(separator) else {
            return target
        }

        let folder = link.split(separator: Character(separator)).dropLast().joined(
            separator: separator)
        return separator + folder + separator + target
    }
}

/// A `PrivilegedRunning` that records every AppleScript it is given and
/// ends each as a test asks. Nothing runs, and no password is asked for.
@MainActor
public final class FakePrivilegedRunner: PrivilegedRunning {
    /// Every script `run` was given, in order.
    public private(set) var scripts: [String] = []

    /// Runs inside each `run`, before it returns, as the command acting on
    /// the file system would; nil runs nothing.
    public var onRun: (@MainActor () -> Void)?

    private let outcome: ToolInstallOutcome

    /// A runner whose every run ends as `outcome`.
    public init(_ outcome: ToolInstallOutcome = .installed) {
        self.outcome = outcome
    }

    /// Records `appleScript`, runs `onRun`, and returns the outcome given
    /// at init.
    public func run(appleScript: String) -> ToolInstallOutcome {
        scripts.append(appleScript)
        onRun?()
        return outcome
    }
}

/// A `ToolInstallPresenting` that records every message it is given.
/// Nothing is shown.
@MainActor
public final class FakeToolInstallPresenter: ToolInstallPresenting {
    /// Every message shown, in order.
    public private(set) var shown: [ToolInstallMessage] = []

    /// A presenter that has shown nothing yet.
    public init() {}

    /// Records `message`.
    public func show(_ message: ToolInstallMessage) {
        shown.append(message)
    }
}
