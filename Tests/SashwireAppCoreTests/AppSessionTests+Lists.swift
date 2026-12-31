import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension AppSessionTests {
    // Reading the window list as a session task: placing windows off
    // screen asks other apps through Accessibility, so the request loop
    // goes on meanwhile. Each test holds the places' hidden reads, so a
    // list waits there until the test releases them.
    @Suite("App session: lists", .timeLimit(.minutes(1)))
    struct Lists {
        // A titled Notes window off screen, so a list asks whether Notes is
        // hidden.
        static let groceries = Fixtures.window(
            id: 7, pid: 200, bundleID: "com.apple.Notes", appName: "Notes", title: "Groceries",
            place: .otherSpace)

        // A titled TextEdit window off screen: a second app to place.
        static let draft = Fixtures.window(
            id: 8, pid: 300, bundleID: "com.apple.TextEdit", appName: "TextEdit", title: "Draft",
            place: .otherSpace)

        // A new catalog of window 42 on screen and Notes' window off
        // screen, so each test counts its own reads.
        static var catalog: FakeCatalog {
            FakeCatalog([Fixtures.w42, groceries])
        }

        // The list once placed: Notes' window isn't minimised, so it stays
        // on another Space and isn't listed.
        static let apps = CatalogFilter.apps(
            from: [Fixtures.w42], excludingBundleID: Fixtures.ownBundleID)

        // Whether `message` is a list reply.
        static func isListReply(_ message: Message) -> Bool {
            guard case .listReply = message else {
                return false
            }

            return true
        }

        @Test("input reaches a shared window while a list waits for other apps")
        func inputPassesHeldList() async {
            let places = FakePlaces(reads: .held)
            let rig = Rig(
                [.show(Rig.pane), .listRequest(1), .input(Fixtures.keyDown(0, "a"))],
                then: .staysOpen, catalog: Self.catalog, places: places)
            async let served: Void = rig.session.run()
            await places.hiddenGate.waitForArrivals(1)

            await rig.poster.waitForPosts(1)
            let posted = rig.poster.posted
            let listedEarly = rig.connection.attempted.contains(where: Self.isListReply)
            places.hiddenGate.release()
            await rig.connection.waitForSent { $0.contains(.listReply(1, Self.apps)) }
            rig.connection.hangUp()
            await served

            #expect(posted == [Fixtures.postedKey(.down, 0, "a")])
            #expect(!listedEarly)
        }

        // A burst costs the read running and one more, whatever its size.
        @Test("list requests that come while a list is read are answered from one more read")
        func waitingListsShareRead() async {
            let places = FakePlaces(reads: .held)
            let catalog = Self.catalog
            let rig = Rig(
                [.listRequest(1), .listRequest(2), .listRequest(3)], then: .staysOpen,
                catalog: catalog, places: places)
            async let served: Void = rig.session.run()
            await places.hiddenGate.waitForArrivals(1)
            // The hello, the three requests, then the read that waits for
            // more.
            await rig.connection.waitForReceives(5)

            places.hiddenGate.release()
            await rig.connection.waitForSent { $0.count == 4 }
            rig.connection.hangUp()
            await served

            #expect(
                rig.connection.sent == [
                    .hello(.current), .listReply(1, Self.apps), .listReply(2, Self.apps),
                    .listReply(3, Self.apps),
                ])
            #expect(catalog.callCount == 2)
            #expect(places.hiddenReads == [200, 200])
        }

        // TextEdit would be read next: only the cancelled read keeps it,
        // and the reply, from happening.
        @Test("a session that ends while a list is read sends no list and reads no other app")
        func endDropsHeldList() async {
            let places = FakePlaces(reads: .held)
            let rig = Rig(
                [.listRequest(1)], then: .staysOpen,
                catalog: FakeCatalog([Fixtures.w42, Self.groceries, Self.draft]), places: places)
            async let served: Void = rig.session.run()
            await places.hiddenGate.waitForArrivals(1)

            rig.connection.hangUp()
            await served

            #expect(rig.connection.attempted == [.hello(.current)])
            #expect(places.hiddenReads == [200])
            #expect(rig.log.events == [.started, .ended(.peerClosed)])
        }
    }
}
