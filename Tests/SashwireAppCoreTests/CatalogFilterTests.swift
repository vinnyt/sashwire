import Foundation
import SashwireCore
import Testing

@testable import SashwireAppCore

@Suite("Which windows Sashwire.app lists")
struct CatalogFilterTests {
    typealias Fixtures = AppCoreFixtures

    private static let hostileString = String(repeating: "\u{1B}", count: WireLimits.maxStringBytes)

    private static func apps(_ catalog: [CatalogWindow]) -> [AppEntry] {
        CatalogFilter.apps(from: catalog, excludingBundleID: Fixtures.ownBundleID)
    }

    // The bytes `.listReply` of `apps` takes on the wire, answering the
    // largest request id (Review Focus 4).
    private static func encodedBytes(_ apps: [AppEntry]) throws -> Int {
        try WireEncoder.encode(.listReply(.largest, apps)).reduce(0) { $0 + $1.count }
    }

    // Titles too long to all fit are cut, which makes every entry anew.
    @Test("each app's control is kept, even when the list is cut to fit", arguments: [1, 700])
    func controlKept(windows: UInt32) {
        let title = String(repeating: "t", count: 4000)
        let catalog = [("com.example.yes", Int32(1)), ("com.example.no", 2)].flatMap { id, pid in
            (1...windows).map { number in
                CatalogWindow(
                    id: UInt32(pid) * 10_000 + number, layer: 0, appPID: pid, bundleID: id,
                    appName: id, title: title, frame: Fixtures.rect(0, 0, 600, 400),
                    isOnScreen: true)
            }
        }

        let apps = CatalogFilter.apps(from: catalog, excludingBundleID: Fixtures.ownBundleID) {
            $0 == "com.example.yes" ? .granted : .denied
        }

        #expect(apps.map(\.bundleID) == ["com.example.no", "com.example.yes"])
        #expect(apps.map(\.control) == [.denied, .granted])
    }

    @Test("a normal window is listed under its app")
    func listsWindow() {
        let expected = AppEntry(
            pid: 100,
            bundleID: "com.apple.Safari",
            name: "Safari",
            windows: [WindowEntry(id: 42, title: "GitHub", width: 1440, height: 900)]
        )

        #expect(Self.apps([Fixtures.w42]) == [expected])
    }

    @Test(
        "windows that can't be shown are left out",
        arguments: [
            Fixtures.window(id: 1, layer: 25),
            CatalogWindow(
                id: 2, layer: 0, appPID: 100, bundleID: "com.apple.Safari", appName: "Safari",
                title: "GitHub", frame: Fixtures.rect(100, 100, 1440, 900), isOnScreen: false),
            Fixtures.window(id: 3, frame: Fixtures.rect(0, 0, 39, 600)),
            Fixtures.window(id: 4, frame: Fixtures.rect(0, 0, 600, 39)),
            Fixtures.window(id: 5, bundleID: Fixtures.ownBundleID),
        ]
    )
    func leftOut(window: CatalogWindow) {
        #expect(Self.apps([window]).isEmpty)
    }

    @Test("a 40 × 40 window is listed")
    func smallestListed() {
        let window = Fixtures.window(id: 7, frame: Fixtures.rect(0, 0, 40, 40))

        #expect(Self.apps([window]).first?.windows.map(\.id) == [7])
    }

    @Test("apps are sorted by name, ignoring case")
    func sortedByName() {
        let catalog = [
            Fixtures.w42,
            Fixtures.window(id: 7, pid: 200, bundleID: "com.example.notes", appName: "notes"),
        ]

        #expect(Self.apps(catalog).map(\.name) == ["notes", "Safari"])
    }

    @Test("apps with the same name are ordered by process ID")
    func sameNameByPID() {
        let catalog = [
            Fixtures.window(id: 1, pid: 300, appName: "Safari"),
            Fixtures.window(id: 2, pid: 100, appName: "safari"),
        ]

        #expect(Self.apps(catalog).map(\.pid) == [100, 300])
    }

    @Test("an app's windows are listed together, in catalog order")
    func groupedByApp() {
        let catalog = [
            Fixtures.window(id: 3),
            Fixtures.window(id: 9, pid: 200, appName: "Notes"),
            Fixtures.window(id: 1),
        ]

        let apps = Self.apps(catalog)

        #expect(apps.map(\.name) == ["Notes", "Safari"])
        #expect(apps.last?.windows.map(\.id) == [3, 1])
    }

    @Test("a window without a title is listed with an empty title")
    func nilTitle() {
        let window = Fixtures.window(id: 42, title: nil)

        #expect(Self.apps([window]).first?.windows.first?.title.isEmpty == true)
    }

    @Test("long titles, app names and bundle IDs are clamped to the wire's limit")
    func longTitleClamped() throws {
        let long = String(repeating: "x", count: 5000)
        let window = Fixtures.window(id: 42, bundleID: long, appName: long, title: long)

        let app = try #require(Self.apps([window]).first)
        let title = try #require(app.windows.first?.title)

        #expect(title.utf8.count <= WireLimits.maxStringBytes)
        #expect(app.name.utf8.count <= WireLimits.maxStringBytes)
        #expect(app.bundleID.utf8.count <= WireLimits.maxStringBytes)
    }

    @Test("at most maxListWindows windows are listed, the first in the catalog")
    func windowCountCapped() {
        let catalog = (1...5000).map { Fixtures.window(id: UInt32($0)) }

        let ids = Self.apps(catalog).flatMap(\.windows).map(\.id)

        #expect(ids.count == WireLimits.maxListWindows)
        #expect(ids == (1...4096).map { UInt32($0) })
    }

    @Test(
        "windows whose size isn't finite or doesn't fit the wire are left out",
        arguments: [Double.nan, .infinity, 1e12, -50]
    )
    func nonFiniteSizeDropped(side: Double) {
        let wide = Fixtures.window(id: 1, frame: Fixtures.rect(0, 0, side, 900))
        let tall = Fixtures.window(id: 2, frame: Fixtures.rect(0, 0, 1440, side))

        #expect(Self.apps([wide, tall]).isEmpty)
    }

    @Test("windows whose position isn't finite are left out", arguments: [Double.nan, .infinity])
    func nonFiniteOriginDropped(position: Double) {
        let catalog = [
            Fixtures.window(id: 1, frame: Fixtures.rect(position, 0, 1440, 900)),
            Fixtures.window(id: 2, frame: Fixtures.rect(0, position, 1440, 900)),
        ]

        #expect(Self.apps(catalog).isEmpty)
    }

    @Test("looking up a window applies the listing's rules")
    func windowLookupUsesSameRules() {
        let menu = Fixtures.window(id: 50, layer: 25)
        let catalog = [Fixtures.w42, menu]

        let found = CatalogFilter.window(42, in: catalog, excludingBundleID: Fixtures.ownBundleID)
        let hidden = CatalogFilter.window(50, in: catalog, excludingBundleID: Fixtures.ownBundleID)

        #expect(found == Fixtures.w42)
        #expect(hidden == nil)
    }

    // MARK: - One control message

    @Test("a list that fits one control message is sent unchanged")
    func smallListUnchanged() {
        let title = "a \"quoted\" path/to\\file\t\u{1B}"
        let catalog = [Fixtures.window(id: 42, title: title)]

        #expect(Self.apps(catalog).first?.windows.first?.title == title)
    }

    @Test("4,096 windows with 4 KiB control-character titles still fit one control message")
    func listFitsControlBudget() throws {
        let catalog = (1...4096).map { Fixtures.window(id: UInt32($0), title: Self.hostileString) }

        let apps = Self.apps(catalog)

        #expect(apps.flatMap(\.windows).count == WireLimits.maxListWindows)
        #expect(try Self.encodedBytes(apps) <= WireLimits.maxControlBytes)
    }

    @Test("titles are cut evenly to fit: short titles keep their length")
    func shortTitlesKept() throws {
        var catalog = (1...4095).map { Fixtures.window(id: UInt32($0), title: Self.hostileString) }
        catalog.append(Fixtures.window(id: 4096, title: "GitHub"))

        let apps = Self.apps(catalog)
        let titles = apps.flatMap(\.windows).map(\.title)

        #expect(try Self.encodedBytes(apps) <= WireLimits.maxControlBytes)
        #expect(titles.last == "GitHub")
        #expect(titles.first?.isEmpty == false)
    }

    @Test("app names are cut only when titles alone can't make room, and short names are kept")
    func hostileAppNamesStillFit() throws {
        var catalog = (1...30).map { index in
            Fixtures.window(
                id: UInt32(index), pid: Int32(1000 + index), bundleID: Self.hostileString,
                appName: Self.hostileString, title: nil)
        }
        catalog.append(Fixtures.w42)

        let apps = Self.apps(catalog)
        let safari = try #require(apps.first { $0.pid == 100 })

        #expect(try Self.encodedBytes(apps) <= WireLimits.maxControlBytes)
        #expect(apps.flatMap(\.windows).count == 31)
        #expect(safari.name == "Safari")
        #expect(safari.bundleID == "com.apple.Safari")
    }

    // Review Focus 4. 342 titles of 3,000 bytes stay whole and the last,
    // of 4,096, is cut; the name's length makes the cut land on the
    // limit's last byte. A budget that left out the id, or counted a
    // shorter one, would cut that title too little.
    @Test("a list cut to fill the control message leaves room for the largest request id")
    func cutListFitsLargestID() throws {
        var windows = (1...342).map { index in
            WindowEntry(
                id: UInt32(index), title: String(repeating: "a", count: 3_000), width: 800,
                height: 600)
        }
        windows.append(
            WindowEntry(
                id: 343, title: String(repeating: "b", count: 4_096), width: 800, height: 600))
        let app = AppEntry(
            pid: 100, bundleID: "com.example.wide", name: String(repeating: "n", count: 2_961),
            windows: windows)
        let idBytes = #","requestID":4294967295"#.utf8.count

        let bytes = try Self.encodedBytes(CatalogFilter.fittedToControlMessage([app]))

        #expect(bytes <= WireLimits.maxControlBytes)
        #expect(bytes > WireLimits.maxControlBytes - idBytes)
    }

    @Test(
        "the cap is the largest that brings the costs within the budget",
        arguments: [
            ([10, 50, 100], 100, 45),
            ([100, 10, 50], 100, 45),
            ([10, 50], 100, Int.max),
            ([], 0, Int.max),
            ([5, 0], 0, 0),
            ([7, 7, 7], 20, 6),
        ]
    )
    func waterFilling(costs: [Int], budget: Int, cap: Int) {
        #expect(CatalogFilter.cap(costs, budget: budget) == cap)
    }

    @Test(
        "the JSON size estimate never undercounts JSONEncoder",
        arguments: (0..<128).map { Unicode.Scalar(UInt8($0)) }
            + ["\u{80}", "\u{2028}", "\u{2029}", "\u{FEFF}", "\u{202E}", "é", "東", "\u{1F600}"]
    )
    func estimateCoversEncoder(scalar: Unicode.Scalar) throws {
        let text = String(scalar)
        let quotes = 2

        let written = try JSONEncoder().encode(text).count - quotes

        #expect(CatalogFilter.jsonBytes(scalar) >= written)
    }

    // MARK: - When the estimate is wrong

    @Test("if the estimated cut still doesn't fit, titles are dropped and names kept")
    func undercountFallsBackToNoTitles() throws {
        let windows = (1...4096).map { index in
            WindowEntry(id: UInt32(index), title: Self.hostileString, width: 800, height: 600)
        }
        let safari = AppEntry(
            pid: 100, bundleID: "com.apple.Safari", name: "Safari", windows: windows)

        let apps = CatalogFilter.fittedToControlMessage([safari], estimate: { _ in 1 })

        #expect(try Self.encodedBytes(apps) <= WireLimits.maxControlBytes)
        #expect(apps.first?.name == "Safari")
        #expect(apps.first?.bundleID == "com.apple.Safari")
        #expect(apps.flatMap(\.windows).map(\.id) == windows.map(\.id))
        #expect(apps.flatMap(\.windows).allSatisfy { $0.title.isEmpty })
    }

    @Test("if dropping titles still doesn't fit, every string is dropped")
    func undercountFallsBackToSkeleton() throws {
        let hostile = (1...30).map { index in
            AppEntry(
                pid: Int32(index), bundleID: Self.hostileString, name: Self.hostileString,
                windows: [WindowEntry(id: UInt32(index), title: "", width: 800, height: 600)])
        }

        let apps = CatalogFilter.fittedToControlMessage(hostile, estimate: { _ in 0 })

        #expect(try Self.encodedBytes(apps) <= WireLimits.maxControlBytes)
        #expect(apps.map(\.pid) == hostile.map(\.pid))
        #expect(apps.allSatisfy { $0.name.isEmpty && $0.bundleID.isEmpty })
        #expect(apps.flatMap(\.windows).count == 30)
    }
}
