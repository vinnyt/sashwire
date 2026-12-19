import SashwireCore
import Testing

@testable import SashwireAppCore

@Suite("Which windows off screen Sashwire.app lists")
struct CatalogFilterPlaceTests {
    typealias Fixtures = AppCoreFixtures

    private static let hostile = String(repeating: "\u{1B}", count: WireLimits.maxStringBytes)

    private static func apps(_ catalog: [CatalogWindow]) -> [AppEntry] {
        CatalogFilter.apps(from: catalog, excludingBundleID: Fixtures.ownBundleID)
    }

    // The bytes `.listReply` of `apps` takes on the wire, answering the
    // largest request id.
    private static func encodedBytes(_ apps: [AppEntry]) throws -> Int {
        try WireEncoder.encode(.listReply(.largest, apps)).reduce(0) { $0 + $1.count }
    }

    @Test(
        "windows in the Dock and of hidden apps follow their app's windows on screen, with their place"
    )
    func offScreenFollow() {
        let catalog = [
            Fixtures.window(id: 1, title: "Docked", place: .dock), Fixtures.window(id: 2),
            Fixtures.window(id: 3, title: "Hidden", place: .hiddenApp),
        ]
        let expected = AppEntry(
            pid: 100, bundleID: "com.apple.Safari", name: "Safari",
            windows: [
                WindowEntry(id: 2, title: "GitHub", width: 1440, height: 900),
                WindowEntry(id: 1, title: "Docked", width: 1440, height: 900, place: .dock),
                WindowEntry(id: 3, title: "Hidden", width: 1440, height: 900, place: .hiddenApp),
            ])

        #expect(Self.apps(catalog) == [expected])
    }

    @Test("a window off screen without a title is left out", arguments: [String?.none, "", "   "])
    func untitledLeftOut(title: String?) {
        #expect(Self.apps([Fixtures.window(id: 1, title: title, place: .dock)]).isEmpty)
    }

    @Test("Sashwire's own windows are left out off screen too")
    func ownLeftOut() {
        let own = Fixtures.window(id: 5, bundleID: Fixtures.ownBundleID, place: .dock)

        #expect(Self.apps([own]).isEmpty)
    }

    // Task 10 replaces this test.
    @Test("windows on another Space aren't listed yet, but are candidates")
    func otherSpaceCandidate() {
        let away = Fixtures.window(id: 2, place: .otherSpace)
        let own = Fixtures.ownBundleID

        #expect(Self.apps([away]).isEmpty)
        #expect(CatalogFilter.window(2, in: [away], excludingBundleID: own) == nil)
        #expect(CatalogFilter.candidate(2, in: [away], excludingBundleID: own) == away)
    }

    @Test("windows on screen count first toward the cap")
    func onScreenFirst() {
        let catalog =
            (1...4096).map { Fixtures.window(id: UInt32($0), place: .dock) }
            + [Fixtures.window(id: 5000)]

        let ids = Self.apps(catalog).flatMap(\.windows).map(\.id)

        #expect(ids.count == WireLimits.maxListWindows)
        #expect(Array(ids.prefix(2)) == [5000, 1])
        #expect(ids.last == 4095)
    }

    // Review Focus 5.
    @Test("every cut keeps each window's place, and the worst case still fits")
    func placesSurviveCuts() throws {
        let apps = (1...4096).map { index in
            AppEntry(
                pid: Int32(index), bundleID: Self.hostile, name: Self.hostile,
                windows: [
                    WindowEntry(
                        id: UInt32(index), title: Self.hostile, width: .max, height: .max,
                        place: .otherSpace)
                ])
        }

        // The real estimate, then two that undercount, as each cut's
        // fallback does.
        let estimates: [CatalogFilter.ScalarCost] = [
            CatalogFilter.jsonBytes, { _ in 1 }, { _ in 0 },
        ]
        for estimate in estimates {
            let fitted = CatalogFilter.fittedToControlMessage(apps, estimate: estimate)
            let windows = fitted.flatMap(\.windows)

            #expect(try Self.encodedBytes(fitted) <= WireLimits.maxControlBytes)
            #expect(windows.allSatisfy { $0.place == .otherSpace })
            #expect(windows.count == 4096)
        }
    }
}
