import SashwireCore

// Reads the window list a `listRequest` asks for: the catalog, with each
// window off screen placed (`CatalogPlaces`). Placing asks other apps
// through Accessibility, which can take seconds, so the read runs as a
// session task and the session goes on reading requests meanwhile
// (`SessionState.queueList(_:answer:)`); the session sends the answer.
struct WindowLister: Sendable {
    private let dependencies: SessionDependencies

    init(dependencies: SessionDependencies) {
        self.dependencies = dependencies
    }

    // The window list answering request `id`, each window off screen with
    // its place, or why not, naming `id`. Once the task is cancelled, no
    // further app is placed; the session, ending, sends no answer then.
    func list(answering id: RequestID) async -> Message {
        do throws(CatalogError) {
            let own = dependencies.ownBundleID
            let catalog = try await dependencies.catalog.windows()
            let windows = await CatalogPlaces.placed(
                catalog, excludingBundleID: own, reads: dependencies.places)
            return .listReply(id, CatalogFilter.apps(from: windows, excludingBundleID: own))
        } catch {
            return .error(SessionReplies.listing(error).keyed(.request(id)))
        }
    }
}
