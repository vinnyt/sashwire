import SashwireAppCore
import Synchronization

/// The About window's reading of the bundle: a version and the text of
/// named resources, as a test gives them.
public struct FakeBundle: VersionReading, ResourceReading {
    private let version: String?
    private let resources: [String: String]

    /// A bundle whose short version is `version` (nil, as outside a
    /// bundle), holding `resources` by file name.
    public init(version: String? = nil, resources: [String: String] = [:]) {
        self.version = version
        self.resources = resources
    }

    /// The version given at init.
    public func shortVersion() -> String? {
        version
    }

    /// The text given for `name`; nil when there is none.
    public func text(named name: String) -> String? {
        resources[name]
    }
}

/// An `AboutMemory` that keeps the last version seen in memory and lists
/// every version remembered.
public final class FakeAboutMemory: AboutMemory {
    private struct State {
        var lastSeen: String?
        var remembered: [String] = []
    }

    private let state: Mutex<State>

    /// Memory that holds `lastSeen` until the first `remember(_:)`.
    public init(lastSeen: String?) {
        state = Mutex(State(lastSeen: lastSeen))
    }

    /// Every version remembered, in order.
    public var remembered: [String] {
        state.withLock { $0.remembered }
    }

    /// The version last remembered, else the one given at init.
    public func lastSeenVersion() -> String? {
        state.withLock { $0.lastSeen }
    }

    /// Keeps `version` and lists it.
    public func remember(_ version: String) {
        state.withLock { state in
            state.lastSeen = version
            state.remembered.append(version)
        }
    }
}

/// A `LinkOpening` that lists every address it was asked to open.
public final class FakeLinkOpener: LinkOpening {
    private let addresses = Mutex<[String]>([])

    /// An opener that has opened nothing yet.
    public init() {}

    /// Every address opened, in order.
    public var opened: [String] {
        addresses.withLock { $0 }
    }

    /// Lists `address`.
    public func open(_ address: String) {
        addresses.withLock { $0.append(address) }
    }
}
