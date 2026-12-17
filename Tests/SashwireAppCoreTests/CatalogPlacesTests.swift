import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

@Suite("Where each window off screen is")
struct CatalogPlacesTests {
    typealias Fixtures = AppCoreFixtures

    // Window `id` of the app with process ID `pid`, off screen, titled.
    private static func away(_ id: UInt32, _ pid: Int32) -> CatalogWindow {
        Fixtures.window(id: id, pid: pid, title: "Notes \(id)", place: .otherSpace)
    }

    private static func placed(_ catalog: [CatalogWindow], _ places: FakePlaces) async
        -> [CatalogWindow]
    {
        await CatalogPlaces.placed(catalog, excludingBundleID: Fixtures.ownBundleID, reads: places)
    }

    @Test("a minimised window of an app that isn't hidden is in the Dock")
    func minimisedInDock() async {
        let places = FakePlaces(minimised: [2: .minimised])

        let catalog = await Self.placed([Self.away(2, 100)], places)

        #expect(catalog.map(\.place) == [.dock])
        #expect(places.hiddenReads == [100])
        #expect(places.minimisedReads == [FocusTarget(pid: 100, windowID: 2)])
    }

    @Test("a hidden app's window is hidden, and isn't asked whether it is minimised")
    func hiddenAppNotAsked() async {
        let places = FakePlaces(hidden: [100])

        let catalog = await Self.placed([Self.away(2, 100)], places)

        #expect(catalog.map(\.place) == [.hiddenApp])
        #expect(places.minimisedReads.isEmpty)
    }

    @Test("a hidden app's minimised window is hidden too: its ask says every window shows")
    func hiddenWinsOverDock() async {
        let places = FakePlaces(hidden: [100], minimised: [2: .minimised])

        let catalog = await Self.placed([Self.away(2, 100)], places)

        #expect(catalog.map(\.place) == [.hiddenApp])
    }

    @Test(
        "a window neither minimised nor hidden stays on another Space",
        arguments: [MinimisedState.notMinimised, .unknown]
    )
    func staysOtherSpace(state: MinimisedState) async {
        let places = FakePlaces(minimised: [2: state])

        let catalog = await Self.placed([Self.away(2, 100)], places)

        #expect(catalog.map(\.place) == [.otherSpace])
    }

    @Test("windows on screen, untitled ones and Sashwire's own aren't asked about")
    func passThrough() async {
        let places = FakePlaces()
        let catalog = [
            Fixtures.w42, Fixtures.window(id: 3, title: nil, place: .otherSpace),
            Fixtures.window(id: 5, bundleID: Fixtures.ownBundleID, place: .otherSpace),
        ]

        #expect(await Self.placed(catalog, places) == catalog)
        #expect(places.minimisedReads.isEmpty)
        #expect(places.hiddenReads.isEmpty)
    }

    @Test("each app is asked once whether it is hidden")
    func hiddenReadOncePerApp() async {
        let places = FakePlaces()

        _ = await Self.placed([Self.away(2, 100), Self.away(3, 100), Self.away(4, 200)], places)

        #expect(places.hiddenReads == [100, 200])
    }

    @Test("one window is placed the same way")
    func oneWindowPlaced() async {
        let places = FakePlaces(minimised: [2: .minimised])

        #expect(await CatalogPlaces.placed(Self.away(2, 100), reads: places).place == .dock)
    }

    @Test("one window on screen passes through, and nothing is asked")
    func oneOnScreenPassesThrough() async {
        let places = FakePlaces()

        #expect(await CatalogPlaces.placed(Fixtures.w42, reads: places) == Fixtures.w42)
        #expect(places.hiddenReads.isEmpty)
        #expect(places.minimisedReads.isEmpty)
    }
}
