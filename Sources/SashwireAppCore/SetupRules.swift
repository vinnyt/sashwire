import SashwireCore

/// How the setup window comes to the front.
public enum SetupFocus: Equatable, Sendable {
    /// Ordered front but never made key, so nobody's typing is
    /// interrupted.
    case front

    /// Sashwire is activated and the window made key: the person asked
    /// for it.
    case focused
}

/// Whether setup is under way. Raw values are stored in the app's
/// defaults and never change.
public enum SetupProgress: String, Equatable, Sendable {
    /// Setup isn't under way: it never opened, or the person closed it or
    /// pressed Done.
    case idle

    /// The setup window is open. A launch that finds this, after a reopen
    /// or a quit mid-setup, opens it again.
    case inProgress
}

/// What setup remembers between launches.
public struct SetupRecord: Equatable, Sendable {
    /// Nothing put off, no setup under way and no grant awaited.
    public static let fresh = SetupRecord(deferred: [], progress: .idle, awaiting: [])

    /// The steps put off with "Not now" or "Skip".
    public var deferred: Set<DeferrableStep>

    /// Whether setup is under way.
    public var progress: SetupProgress

    /// The permissions the person was sent to System Settings to grant
    /// whose grant setup hasn't announced yet.
    public var awaiting: Set<PermissionKind>

    /// A record of these choices, this progress and these awaited grants.
    public init(
        deferred: Set<DeferrableStep>, progress: SetupProgress, awaiting: Set<PermissionKind>
    ) {
        self.deferred = deferred
        self.progress = progress
        self.awaiting = awaiting
    }

    /// A record read back from the app's defaults. Step and permission
    /// names it doesn't know are dropped; a missing or unknown progress
    /// reads as `.idle`.
    public init(storedDeferred: [String], storedProgress: String?, storedAwaiting: [String]) {
        deferred = Set(storedDeferred.compactMap(DeferrableStep.init(rawValue:)))
        progress = storedProgress.flatMap(SetupProgress.init(rawValue:)) ?? .idle
        awaiting = Set(storedAwaiting.compactMap(PermissionKind.init(rawValue:)))
    }

    /// The put-off steps' names to store, in step order.
    public var storedDeferred: [String] {
        DeferrableStep.allCases.filter(deferred.contains).map(\.rawValue)
    }

    /// The progress's name to store.
    public var storedProgress: String {
        progress.rawValue
    }

    /// The awaited permissions' names to store, in `PermissionKind` order.
    public var storedAwaiting: [String] {
        PermissionKind.allCases.filter(awaiting.contains).map(\.rawValue)
    }
}

/// The state of the connection a Remote Login probe opens: one case per
/// state the Network framework reports, plus the probe's own timeout.
public enum ProbeConnectionState: Equatable, Sendable {
    /// Not started yet.
    case setup

    /// Connecting.
    case preparing

    /// Connected: something accepted the connection.
    case ready

    /// Waiting for the network to change, such as after a refusal.
    case waiting

    /// Failed.
    case failed

    /// Cancelled.
    case cancelled

    /// The probe's timeout passed before any answer.
    case timedOut
}

/// What a Remote Login probe found.
public enum RemoteLoginProbe: Equatable, Sendable {
    /// Something on this Mac accepted an SSH connection.
    case accepted

    /// Nothing accepted one.
    case notAccepted

    /// The answer a connection state gives, or nil while the connection is
    /// still starting.
    public init?(connection state: ProbeConnectionState) {
        switch state {
        case .setup, .preparing:
            return nil
        case .ready:
            self = .accepted
        case .waiting, .failed, .cancelled, .timedOut:
            self = .notAccepted
        }
    }
}

// Both permissions as read at one moment.
struct PermissionSnapshot: Equatable {
    let screenRecording: Permission
    let reach: ControlReach

    // Whether Sashwire may control any app.
    var accessibility: Permission {
        reach.permission
    }
}

// Why setup is asked to open.
enum SetupTrigger: Equatable {
    // Sashwire started, by itself or from the CLI.
    case launch

    // The person chose "Set Up Sashwire…" or a ✗ in the menu.
    case menu

    // Sashwire was opened again while it runs: from Finder, Spotlight or
    // `open`. That includes the CLI's `open -g`, which it runs only when
    // its first connect finds nothing listening (ENOENT or ECONNREFUSED):
    // after a failed claim, with the listener closed or the app quitting,
    // with the socket file deleted, in a race with a launch, or with the
    // listen backlog full. A socket that accepts never sets it off.
    case openedAgain

    // The menu found a granted permission missing.
    case revoked

    // A session's request was refused for this permission.
    case request(PermissionKind)

    // A permission the person was sent to grant is on now.
    case granted
}

// Whether Screen Recording was seen missing during this run. A grant made
// while Sashwire runs takes effect only after a reopen.
enum ScreenRecordingHistory: Equatable {
    case grantedThroughout
    case missingThisRun
}

// When the setup window opens, what it remembers, and what the
// permission, Remote Login and command-line tool readings mean for its
// steps.
enum SetupRules {
    // The command-line tool's "Skip", which the menu doesn't forget: its
    // menu item, Install Command-Line Tool…, stays for later.
    private static let keptByMenu: Set<DeferrableStep> = [.commandLineTool]

    // How the window opens for this trigger, or nil to leave it closed.
    // Only the menu takes focus. Opening Sashwire again can't tell the
    // person's Finder or Spotlight from the CLI's background `open -g`,
    // run when nothing is listening (ENOENT or ECONNREFUSED; see
    // `SetupTrigger.openedAgain`), so it only brings the window to the
    // front, whatever setup asks.
    static func focus(
        for trigger: SetupTrigger,
        permissions: PermissionSnapshot,
        record: SetupRecord,
        input: InputSupport,
        tool: ToolStepState
    ) -> SetupFocus? {
        switch trigger {
        case .menu:
            return .focused
        case .openedAgain, .revoked, .granted, .request(.screenRecording):
            return .front
        case .request(.accessibility):
            return input == .available ? .front : nil
        case .launch:
            let asks = asksAtLaunch(permissions, tool: tool, record: record, input: input)
            return asks ? .front : nil
        }
    }

    // The record after this trigger: the menu forgets "Not now" and
    // Remote Login's "Skip"; a request that needs Accessibility forgets
    // "Not now", but only once Sashwire has input. The rest is left alone.
    static func record(_ record: SetupRecord, after trigger: SetupTrigger, input: InputSupport)
        -> SetupRecord
    {
        var updated = record
        switch trigger {
        case .menu:
            updated.deferred.formIntersection(keptByMenu)
        case .request(.accessibility) where input == .available:
            updated.deferred.remove(.accessibility)
        case .launch, .openedAgain, .revoked, .granted, .request:
            break
        }

        return updated
    }

    // The record after the person closed the window on `step`: closing on
    // the command-line tool's step puts it off as Skip does, so setup
    // never reopens for it on its own; its menu item stays. Closing on any
    // other step puts nothing off.
    static func record(_ record: SetupRecord, closedOn step: SetupStep) -> SetupRecord {
        var updated = record
        if step == .commandLineTool {
            updated.deferred.insert(.commandLineTool)
        }

        return updated
    }

    // The permission granted in `old` and missing in `new`, if any.
    // Accessibility counts only as it does at launch.
    static func revoked(
        from old: PermissionSnapshot,
        to new: PermissionSnapshot,
        record: SetupRecord,
        input: InputSupport
    ) -> PermissionKind? {
        if old.screenRecording == .granted && new.screenRecording == .denied {
            return .screenRecording
        }

        let lost = old.accessibility == .granted
        if lost && missesAccessibility(new.accessibility, record: record, input: input) {
            return .accessibility
        }

        return nil
    }

    // The permissions in `awaiting` now in effect: Screen Recording once
    // granted with no reopen pending, Accessibility once granted, but only
    // once Sashwire has input.
    static func grantsInEffect(
        awaiting: Set<PermissionKind>,
        screenRecording: ScreenRecordingState,
        accessibility: Permission,
        input: InputSupport
    ) -> Set<PermissionKind> {
        awaiting.filter { kind in
            switch kind {
            case .screenRecording:
                screenRecording == .ready
            case .accessibility:
                accessibility == .granted && input == .available
            }
        }
    }

    // The history after a Screen Recording reading.
    static func history(_ history: ScreenRecordingHistory, after permission: Permission)
        -> ScreenRecordingHistory
    {
        permission == .denied ? .missingThisRun : history
    }

    // Screen Recording's step state: a grant after it was seen missing in
    // this run needs a reopen.
    static func screenRecording(_ permission: Permission, history: ScreenRecordingHistory)
        -> ScreenRecordingState
    {
        switch (permission, history) {
        case (.denied, _):
            .missing
        case (.granted, .grantedThroughout):
            .ready
        case (.granted, .missingThisRun):
            .needsReopen
        }
    }

    // Remote Login after a probe. Once accepted, it stays on for this run.
    static func remoteLogin(_ state: RemoteLoginState, after probe: RemoteLoginProbe)
        -> RemoteLoginState
    {
        probe == .accepted || state == .accepting ? .accepting : .off
    }

    // Whether to probe Remote Login: until it accepts, unless skipped.
    static func needsProbe(_ state: RemoteLoginState, record: SetupRecord) -> Bool {
        state != .accepting && !record.deferred.contains(.remoteLogin)
    }

    // The command-line tool's step from what Install Command-Line Tool…
    // would do: a link to this copy, or Homebrew's, is installed. A copy
    // that can't install it keeps why, so the step and Ready can say so.
    static func tool(_ step: ToolInstallStep) -> ToolStepState {
        switch step {
        case .alreadyInstalled, .homebrewInstalled:
            .installed
        case .unavailable(let problem):
            .unavailable(problem)
        case .blocked, .link:
            .notInstalled
        }
    }

    // A launch opens setup when it's unfinished, a permission it asks for
    // is missing, or the command-line tool isn't installed and its step
    // wasn't skipped.
    private static func asksAtLaunch(
        _ permissions: PermissionSnapshot, tool: ToolStepState, record: SetupRecord,
        input: InputSupport
    ) -> Bool {
        if record.progress == .inProgress || permissions.screenRecording == .denied {
            return true
        }

        if tool != .installed && !record.deferred.contains(.commandLineTool) {
            return true
        }

        return missesAccessibility(permissions.accessibility, record: record, input: input)
    }

    // A missing Accessibility counts only once Sashwire has input, and not
    // after "Not now".
    private static func missesAccessibility(
        _ permission: Permission, record: SetupRecord, input: InputSupport
    ) -> Bool {
        permission == .denied && input == .available
            && !record.deferred.contains(.accessibility)
    }
}
