import SashwireCore

// Reads the window list `listRequest`s ask for: the catalog, with each
// window off screen placed (`CatalogPlaces`). Placing asks other apps
// through Accessibility, which can take seconds, so the read runs as a
// session task and the session goes on reading requests meanwhile; the
// requests that come during one read are answered from the next
// (`SessionState.queueList(_:read:answer:)`). The session sends the
// answers.
struct WindowLister: Sendable {
    private let dependencies: SessionDependencies

    init(dependencies: SessionDependencies) {
        self.dependencies = dependencies
    }

    // The window list, each window off screen with its place and each app
    // with whether it takes input, or why it couldn't be read. Once the task is cancelled, no further app is
    // placed; the session, ending, sends no answer then.
    func read() async -> WindowList {
        do throws(CatalogError) {
            let own = dependencies.ownBundleID
            let control = dependencies.permissions.control
            let catalog = try await dependencies.catalog.windows()
            let windows = await CatalogPlaces.placed(
                catalog, excludingBundleID: own, reads: dependencies.places, control: control)
            let apps = CatalogFilter.apps(
                from: windows, excludingBundleID: own, control: control)
            return WindowList(.success(apps))
        } catch {
            return WindowList(.failure(error))
        }
    }
}

// One read of the window list, which answers any list request.
struct WindowList: Sendable {
    private let apps: Result<[AppEntry], CatalogError>

    init(_ apps: Result<[AppEntry], CatalogError>) {
        self.apps = apps
    }

    // The answer to request `id`: the list, or why it couldn't be read,
    // naming `id`.
    func answer(_ id: RequestID) -> Message {
        switch apps {
        case .success(let apps):
            .listReply(id, apps)
        case .failure(let error):
            .error(SessionReplies.listing(error).keyed(.request(id)))
        }
    }
}
