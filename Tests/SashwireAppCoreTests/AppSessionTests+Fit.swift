import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension AppSessionTests {
    // The shared window fitted to its pane through Accessibility, and put
    // back. Window 42 starts 1440 × 900 points at (100, 100) on the 2×
    // main display; an 800 × 460 pane fits it to 400 × 230 points there.
    // The reader reports wherever the fake window is when it is read.
    @Suite("App session: fitting the window to its pane", .timeLimit(.minutes(1)))
    struct Fit {
        static let original = Fixtures.w42.frame
        static let fitted = Fixtures.rect(100, 100, 400, 230)

        // Reads that find window 42 wherever `resizer` has it.
        static func following(_ resizer: FakeResizer) -> [FakeReader.Answer] {
            let read: @Sendable () -> WindowSnapshot? = {
                resizer.frame.map { WindowSnapshot(frame: $0, displays: [Fixtures.main]) }
            }
            return [.reading(read)]
        }

        // How the window at `frame` is captured into the 800 × 460 pane.
        static func config(_ frame: Rect) throws -> CaptureConfig {
            try #require(
                CaptureGeometry.configuration(
                    window: frame, displays: [Fixtures.main],
                    pane: PixelSize(width: 800, height: 460)))
        }

        // MARK: - Fitting

        @Test("showing a window resizes it so its pixels match the pane")
        func showFits() async {
            let resizer = FakeResizer(window: Self.original)
            let rig = Rig([.show(Rig.pane)], then: .staysOpen, resizer: resizer)
            async let served: Void = rig.session.run()

            await resizer.waitForSets(1)

            #expect(resizer.sets == [Self.fitted])
            #expect(resizer.targets.first == FocusTarget(pid: 100, windowID: 42))
            rig.connection.hangUp()
            await served
        }

        @Test("the capture follows the resized window, pixel for pixel")
        func captureFollows() async throws {
            let resizer = FakeResizer(window: Self.original)
            let rig = Rig(
                [.show(Rig.pane)], then: .staysOpen, reader: Self.following(resizer),
                resizer: resizer)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))
            let stream = try rig.firstStart().stream

            await stream.waitForApplies(1)

            #expect(stream.applied == [try Self.config(Self.fitted)])
            #expect(stream.applied.first?.outputSize == PixelSize(width: 800, height: 460))
            rig.connection.hangUp()
            await served
        }

        @Test("a resized pane resizes the window again")
        func resizeFits() async {
            let resizer = FakeResizer(window: Self.original)
            let resized = PaneSize(windowID: 42, pixelWidth: 1000, pixelHeight: 580)
            let rig = Rig([.show(Rig.pane)], then: .staysOpen, resizer: resizer)
            async let served: Void = rig.session.run()
            await resizer.waitForSets(1)

            rig.connection.push(.resize(resized))
            await resizer.waitForSets(2)

            #expect(resizer.sets == [Self.fitted, Fixtures.rect(100, 100, 500, 290)])
            rig.connection.hangUp()
            await served
        }

        // The window is already as large as its app lets it be, 300 × 200
        // points, smaller than the pane, so the CLI letterboxes it.
        @Test("a window held to its maximum size is captured pixel for pixel at that size")
        func heldToMaximum() async throws {
            let largest = Fixtures.rect(100, 100, 300, 200)
            let resizer = FakeResizer(window: largest, maximum: largest.size)
            let rig = Rig(
                [.show(Rig.pane)], then: .staysOpen,
                reader: [.window(WindowSnapshot(frame: largest, displays: [Fixtures.main]))],
                resizer: resizer)
            async let served: Void = rig.session.run()
            await resizer.waitForSets(1)

            #expect(resizer.frame == largest)
            #expect(try rig.firstStart().config.outputSize == PixelSize(width: 600, height: 400))
            rig.connection.hangUp()
            await served
            #expect(resizer.frame == largest)
        }

        // 600 × 400 points are 1200 × 800 pixels, fitted to 690 × 460.
        @Test("a window held to its minimum size is scaled to fit the pane")
        func heldToMinimum() async throws {
            let resizer = FakeResizer(
                window: Self.original, minimum: Size(width: 600, height: 400))
            let rig = Rig(
                [.show(Rig.pane)], then: .staysOpen, reader: Self.following(resizer),
                resizer: resizer)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))
            let stream = try rig.firstStart().stream

            await stream.waitForApplies(1)

            #expect(stream.applied == [try Self.config(Fixtures.rect(100, 100, 600, 400))])
            #expect(stream.applied.first?.outputSize == PixelSize(width: 690, height: 460))
            rig.connection.hangUp()
            await served
        }

        // The hang-up comes once the fit has given up on the window, which
        // it logs, so the stop can't end the fit first.
        @Test("a window of a fixed size is captured scaled to fit, as before, and left alone")
        func fixedSize() async throws {
            let resizer = FakeResizer(window: Self.original, sizing: .fixed)
            let rig = Rig(
                [.show(Rig.pane)], then: .staysOpen, reader: Self.following(resizer),
                resizer: resizer)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .windowKeptSize(windowID: 42))

            rig.connection.hangUp()
            await served

            #expect(try rig.firstStart().config == Rig.config(PixelSize(width: 800, height: 460)))
            #expect(resizer.sets.isEmpty)
            #expect(resizer.frame == Self.original)
        }

        // MARK: - Input after a fit

        // The resized window is captured from (100, 100, 400, 230) into
        // 800 × 460 frames: pixel (400, 230) is (300, 215) on screen.
        @Test("a click after the window is resized lands where the resized window shows it")
        func clickAfterFit() async throws {
            let resizer = FakeResizer(window: Self.original)
            let rig = Rig(
                [.show(Rig.pane)], then: .staysOpen, reader: Self.following(resizer),
                resizer: resizer)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))
            let start = try rig.firstStart()
            await start.stream.waitForApplies(1)
            let frame = Frame(
                windowID: 42, sequence: 1, width: 800, height: 460, bytesPerRow: 3200,
                dirtyRects: [], pixels: Data(count: 3200 * 460))

            start.sink.deliver(frame)
            await rig.connection.waitForSent { $0.contains(.frame(frame)) }
            rig.connection.push(.input(Fixtures.mouse(.down, .left, at: Point(x: 400, y: 230))))
            await rig.poster.waitForPosts(2)

            #expect(
                rig.poster.posted.last
                    == Fixtures.postedMouse(
                        .down, .left, at: Point(x: 300, y: 215), clickCount: 1))
            rig.connection.hangUp()
            await served
        }

        // Remote viewing goes off while the show's capture starts, so the
        // show stops its own share once installed. The list reply means the
        // show is done.
        @Test("a share stopped as it is installed never touches the window")
        func stoppedAtInstall() async {
            let registry = ShareRegistry { _ in }
            let sharing = SharingSwitch(store: FakeSettings(), registry: registry)
            let resizer = FakeResizer(window: Self.original)
            let rig = Rig(
                [.show(Rig.pane), .listRequest(1)], then: .staysOpen, resizer: resizer,
                capture: FakeCapture(starts: .held), registry: registry, sharing: sharing)
            async let served: Void = rig.session.run()
            await rig.capture.waitForStartRequests(1)

            await sharing.set(.disallowed)
            rig.capture.releaseStarts()
            await rig.connection.waitForSent { $0.count == 3 }

            #expect(resizer.targets.isEmpty)
            rig.connection.hangUp()
            await served
        }

        // MARK: - Putting the window back

        @Test("hiding the window puts it back where and as large as it was")
        func hideRestores() async {
            let resizer = FakeResizer(window: Self.original)
            let rig = Rig([.show(Rig.pane)], then: .staysOpen, resizer: resizer)
            async let served: Void = rig.session.run()
            await resizer.waitForSets(1)

            rig.connection.push(.hide(windowID: 42))
            await rig.log.wait(for: .stoppedSharing(windowID: 42))

            #expect(resizer.sets == [Self.fitted, Self.original])
            #expect(resizer.frame == Self.original)
            rig.connection.hangUp()
            await served
        }

        @Test("stopping all sharing at the Mac puts the window back")
        func stopAllRestores() async {
            let resizer = FakeResizer(window: Self.original)
            let rig = Rig([.show(Rig.pane)], then: .staysOpen, resizer: resizer)
            async let served: Void = rig.session.run()
            await resizer.waitForSets(1)

            await rig.registry.stopAll(.stoppedAtMac)

            #expect(resizer.frame == Self.original)
            rig.connection.hangUp()
            await served
        }

        @Test("the session dropping puts the window back")
        func disconnectRestores() async {
            let resizer = FakeResizer(window: Self.original)
            let rig = Rig([.show(Rig.pane)], then: .staysOpen, resizer: resizer)
            async let served: Void = rig.session.run()
            await resizer.waitForSets(1)

            rig.connection.hangUp()
            await served

            #expect(resizer.sets == [Self.fitted, Self.original])
            #expect(resizer.frame == Self.original)
        }

        // Quitting the app stops its server, which cancels every session.
        @Test("cancelling the session, as quitting does, puts the window back")
        func quitRestores() async {
            let resizer = FakeResizer(window: Self.original)
            let rig = Rig([.show(Rig.pane)], then: .staysOpen, resizer: resizer)
            let running = Task { await rig.session.run() }
            await resizer.waitForSets(1)

            running.cancel()
            await rig.connection.waitForClose()
            rig.connection.hangUp()
            await running.value

            #expect(resizer.sets == [Self.fitted, Self.original])
            #expect(resizer.frame == Self.original)
        }

        // A CLI still connected, as when the Mac hasn't noticed a dropped
        // connection, while the same window is shown from a second one.
        // The second's list reply means its show is done.
        @Test("a second session showing the window leaves it, and it goes back after both")
        func twoSessions() async {
            let resizer = FakeResizer(window: Self.original)
            let rig = Rig([.show(Rig.pane)], then: .staysOpen, resizer: resizer)
            async let firstServed: Void = rig.session.run()
            await resizer.waitForSets(1)
            let other = FakeConnection(
                Rig.opening([
                    .show(PaneSize(windowID: 42, pixelWidth: 1000, pixelHeight: 580)),
                    .listRequest(1),
                ]), then: .staysOpen)
            async let secondServed: Void = rig.session(over: other).run()
            await other.waitForSent { $0.count == 2 }

            rig.connection.hangUp()
            await firstServed
            #expect(resizer.sets == [Self.fitted])

            other.hangUp()
            await secondServed
            #expect(resizer.sets == [Self.fitted, Self.original])
            #expect(resizer.frame == Self.original)
        }

        // The first CLI's session ends while a second shows the window, as
        // when the Mac notices a dropped connection after the owner has
        // reconnected. The second's next pane change fits the window, and
        // its end puts the window back once, as it first was.
        @Test("a second session left alone with the window fits it at its next pane change")
        func secondTakesOver() async {
            let resizer = FakeResizer(window: Self.original)
            let otherPane = PaneSize(windowID: 42, pixelWidth: 1000, pixelHeight: 580)
            let rig = Rig([.show(Rig.pane)], then: .staysOpen, resizer: resizer)
            async let firstServed: Void = rig.session.run()
            await resizer.waitForSets(1)
            let other = FakeConnection(
                Rig.opening([.show(otherPane), .listRequest(1)]), then: .staysOpen)
            async let secondServed: Void = rig.session(over: other).run()
            await other.waitForSent { $0.count == 2 }
            rig.connection.hangUp()
            await firstServed

            other.push(.resize(otherPane))
            await resizer.waitForSets(2)
            other.hangUp()
            await secondServed

            #expect(
                resizer.sets == [Self.fitted, Fixtures.rect(100, 100, 500, 290), Self.original])
            #expect(resizer.frame == Self.original)
        }

        // Each window has a resizer of its own; Notes's window 43 starts as
        // window 42 does, so its fit is the same.
        @Test("showing another window fits it and leaves the first as fitted")
        func switchLeavesFirst() async {
            let notes = Fixtures.window(
                id: 43, pid: 200, bundleID: "com.apple.Notes", appName: "Notes", title: "Groceries")
            let safari = FakeResizer(window: Self.original)
            let other = FakeResizer(window: notes.frame)
            let rig = Rig(
                [.show(Rig.pane)], then: .staysOpen,
                catalog: FakeCatalog([Fixtures.w42, notes]),
                resizing: FakeWindowResizers([42: safari, 43: other]))
            async let served: Void = rig.session.run()
            await safari.waitForSets(1)

            rig.connection.push(.show(PaneSize(windowID: 43, pixelWidth: 800, pixelHeight: 460)))
            await other.waitForSets(1)

            #expect(safari.sets == [Self.fitted])
            #expect(other.sets == [Self.fitted])
            rig.connection.hangUp()
            await served
        }
    }
}
