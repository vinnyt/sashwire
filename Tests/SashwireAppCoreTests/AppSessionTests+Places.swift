import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension AppSessionTests {
    // Listing windows that aren't on the Mac's screen: the list says where
    // each is, as `CatalogPlaces` decides from the session's place reads.
    @Suite("App session: places", .timeLimit(.minutes(1)))
    struct Places {
        @Test("the list gives a window in the Dock its place")
        func listsDockPlace() async {
            let groceries = Fixtures.window(
                id: 7, pid: 200, bundleID: "com.apple.Notes", appName: "Notes",
                title: "Groceries", place: .otherSpace)
            let rig = Rig(
                [.listRequest(1)], then: .staysOpen,
                catalog: FakeCatalog([Fixtures.w42, groceries]),
                places: FakePlaces(minimised: [7: .minimised]))

            await rig.serve(untilSent: 2)

            let apps = [
                AppEntry(
                    pid: 200, bundleID: "com.apple.Notes", name: "Notes",
                    windows: [
                        WindowEntry(
                            id: 7, title: "Groceries", width: 1440, height: 900, place: .dock)
                    ]),
                AppEntry(
                    pid: 100, bundleID: "com.apple.Safari", name: "Safari",
                    windows: [WindowEntry(id: 42, title: "GitHub", width: 1440, height: 900)]),
            ]
            #expect(rig.connection.sent.contains(.listReply(1, apps)))
        }

        // Bringing a window here acts on its app, and with chosen apps
        // every other app is view-only.
        @Test("a window off screen of an app that isn't chosen isn't listed, nor its app asked")
        func otherAppsWindowNotListed() async {
            let groceries = Fixtures.window(
                id: 7, pid: 200, bundleID: "com.apple.Notes", appName: "Notes",
                title: "Groceries", place: .otherSpace)
            let rig = Rig(
                [.listRequest(1)], then: .staysOpen,
                catalog: FakeCatalog([Fixtures.w42, groceries]),
                places: FakePlaces(hidden: [200], minimised: [7: .minimised]))
            rig.permissions.choose([Fixtures.w42.bundleID])

            await rig.serve(untilSent: 2)

            let safari = CatalogFilter.apps(
                from: [Fixtures.w42], excludingBundleID: Fixtures.ownBundleID)
            #expect(rig.connection.sent.contains(.listReply(1, safari)))
            #expect(rig.places.hiddenReads == [])
            #expect(rig.places.minimisedBatchReads == [])
        }
    }
}
