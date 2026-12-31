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

    // Window `id` of the app with process ID `pid`, as Accessibility is
    // asked about it.
    private static func target(_ pid: Int32, _ id: UInt32) -> FocusTarget {
        FocusTarget(pid: pid, windowID: id)
    }

    // `catalog` placed by `places`, every app under Sashwire's control.
    private static func placed(_ catalog: [CatalogWindow], _ places: FakePlaces) async
        -> [CatalogWindow]
    {
        await CatalogPlaces.placed(
            catalog, excludingBundleID: Fixtures.ownBundleID, reads: places, control: granted)
    }

    // Every app is under Sashwire's control.
    private static func granted(_ bundleID: String) -> Permission {
        .granted
    }

    @Test("a minimised window of an app that isn't hidden is in the Dock")
    func minimisedInDock() async {
        let places = FakePlaces(minimised: [2: .minimised])

        let catalog = await Self.placed([Self.away(2, 100)], places)

        #expect(catalog.map(\.place) == [.dock])
        #expect(places.hiddenReads == [100])
        #expect(places.minimisedBatchReads == [[Self.target(100, 2)]])
    }

    @Test("a hidden app's window is hidden, and isn't asked whether it is minimised")
    func hiddenAppNotAsked() async {
        let places = FakePlaces(hidden: [100])

        let catalog = await Self.placed([Self.away(2, 100)], places)

        #expect(catalog.map(\.place) == [.hiddenApp])
        #expect(places.minimisedBatchReads.isEmpty)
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
        #expect(places.minimisedBatchReads.isEmpty)
        #expect(places.hiddenReads.isEmpty)
    }

    @Test("each app is asked once whether it is hidden")
    func hiddenReadOncePerApp() async {
        let places = FakePlaces()

        _ = await Self.placed([Self.away(2, 100), Self.away(3, 100), Self.away(4, 200)], places)

        #expect(places.hiddenReads == [100, 200])
    }

    // Review: one read of each app's window list, not one per window.
    @Test("each app's windows off screen are asked about in one read, apps in catalog order")
    func oneReadPerApp() async {
        let places = FakePlaces()
        let catalog = [Self.away(2, 100), Self.away(4, 200), Self.away(3, 100)]

        _ = await Self.placed(catalog, places)

        #expect(
            places.minimisedBatchReads == [
                [Self.target(100, 2), Self.target(100, 3)], [Self.target(200, 4)],
            ])
        #expect(places.minimisedReads.isEmpty)
    }

    @Test("a window the read leaves out stays on another Space")
    func leftOutStaysAway() async {
        let places = FakePlaces(minimised: [2: .minimised, 3: .minimised], unread: [3])

        let catalog = await Self.placed([Self.away(2, 100), Self.away(3, 100)], places)

        #expect(catalog.map(\.place) == [.dock, .otherSpace])
    }

    // `onScreen` windows on screen leave room for `asked` of the windows
    // off screen, which are asked about in the order the list takes them;
    // the rest keep the catalog's place. A menu on screen isn't listed, so
    // it takes no room.
    @Test(
        "only windows off screen that fit the list after those on screen are asked about",
        arguments: [
            (4094, [UInt32(5001), 5002], [WindowPlace.dock, .dock, .otherSpace]),
            (4096, [], [.otherSpace, .otherSpace, .otherSpace]),
        ]
    )
    func placesOnlyWhatFits(onScreen: Int, asked: [UInt32], expected: [WindowPlace]) async {
        let places = FakePlaces(minimised: [5001: .minimised, 5002: .minimised, 5003: .minimised])
        let shown = (1...onScreen).map { Fixtures.window(id: UInt32($0)) }
        let away = [Self.away(5001, 200), Self.away(5002, 200), Self.away(5003, 200)]
        let catalog = shown + [Fixtures.window(id: 9000, layer: 25)] + away

        let placed = await Self.placed(catalog, places)

        let asks = places.minimisedBatchReads.flatMap { $0.map(\.windowID) }
        #expect(asks == asked)
        #expect(places.hiddenReads == (asked.isEmpty ? [] : [200]))
        #expect(placed.suffix(3).map(\.place) == expected)
    }

    @Test("a list cancelled while an app is read asks about no other app")
    func cancelStopsPlacing() async {
        let places = FakePlaces(minimised: [2: .minimised, 3: .minimised], reads: .held)
        let catalog = [Self.away(2, 100), Self.away(3, 200)]
        let task = Task { await Self.placed(catalog, places) }
        await places.hiddenGate.waitForArrivals(1)

        task.cancel()
        places.hiddenGate.release()
        let placed = await task.value

        #expect(placed.map(\.place) == [.dock, .otherSpace])
        #expect(places.hiddenReads == [100])
        #expect(places.minimisedBatchReads == [[Self.target(100, 2)]])
    }

    // 4,095 windows on screen leave room for one more: the chosen app's,
    // though the other app's is first in the catalog.
    @Test("a window of an app Sashwire may not control isn't asked about and takes no room")
    func otherAppTakesNoRoom() async {
        let places = FakePlaces(minimised: [5001: .minimised, 5002: .minimised])
        let shown = (1...4095).map { Fixtures.window(id: UInt32($0)) }
        let other = Fixtures.window(
            id: 5001, pid: 200, bundleID: "com.example.other", title: "Other", place: .otherSpace)

        let placed = await CatalogPlaces.placed(
            shown + [other, Self.away(5002, 300)], excludingBundleID: Fixtures.ownBundleID,
            reads: places
        ) { $0 == "com.example.other" ? .denied : .granted }

        #expect(placed.suffix(2).map(\.place) == [.otherSpace, .dock])
        #expect(places.hiddenReads == [300])
        #expect(places.minimisedBatchReads == [[Self.target(300, 5002)]])
    }

    @Test("one window is placed the same way")
    func oneWindowPlaced() async {
        let places = FakePlaces(minimised: [2: .minimised])

        let placed = await CatalogPlaces.placed(
            Self.away(2, 100), reads: places, control: Self.granted)

        #expect(placed.place == .dock)
        #expect(places.minimisedReads == [Self.target(100, 2)])
        #expect(places.minimisedBatchReads.isEmpty)
    }

    @Test("one window on screen passes through, and nothing is asked")
    func oneOnScreenPassesThrough() async {
        let places = FakePlaces()

        let placed = await CatalogPlaces.placed(
            Fixtures.w42, reads: places, control: Self.granted)

        #expect(placed == Fixtures.w42)
        #expect(places.hiddenReads.isEmpty)
        #expect(places.minimisedReads.isEmpty)
        #expect(places.minimisedBatchReads.isEmpty)
    }
}
