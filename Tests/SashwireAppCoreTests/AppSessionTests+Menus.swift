import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension AppSessionTests {
    // A context menu of the shared TextEdit document reaching past its
    // bottom-right corner: the tracker finds it among the app's windows
    // and widens the picture; a click on its part past the window, where
    // the window server and Accessibility find the menu, is posted there,
    // one where no window lies is dropped.
    @Suite("App session: menus", .timeLimit(.minutes(1)))
    struct Menus {
        static let menu = Fixtures.rect(900, 450, 250, 300)
        static let snapshot = WindowSnapshot(
            frame: Fixtures.document, displays: [Fixtures.main],
            appWindows: [
                Fixtures.appWindow(50, menu, layer: 101), Fixtures.appWindow(42, Fixtures.document),
            ])

        // The menu and the document, as the window server's hit test
        // finds them, front to back.
        static let windows = [
            ScreenWindow(windowID: 50, frame: menu, ownerPID: 100, layer: 101),
            ScreenWindow(windowID: 42, frame: Fixtures.document, ownerPID: 100, layer: 0),
        ]

        // Focus checks that find the document focused, and hit tests that
        // find `windows`, the menu's an Accessibility menu.
        static func focus() -> FakeFocus {
            FakeFocus(states: [], windows: windows, element: .menu)
        }

        // Pixels of the widened picture: on the menu past the window's
        // right edge, and below the window left of the menu.
        static let onMenu = Point(x: 700, y: 400)
        static let inCorner = Point(x: 10, y: 440)

        @Test("an open menu widens the picture, and a click on it past the window lands on it")
        func clickOnMenuPastWindow() async throws {
            let sleeper = FakePollSleeper(.stepped)
            let rig = Rig(
                [.show(Rig.pane)], then: .staysOpen, reader: [.window(Self.snapshot)],
                sleeper: sleeper,
                focus: Self.focus())
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))
            await sleeper.waitForPark()
            let start = try rig.firstStart()

            sleeper.advance()
            await start.stream.waitForApplies(1)
            let widened = try Self.widened()
            start.sink.deliver(AppSessionTests.Panel.frame(1, widened.outputSize))
            await rig.connection.waitForSent { Rig.sequences($0) == [1] }
            rig.connection.push(.input(Fixtures.mouse(.down, .left, at: Self.inCorner)))
            rig.connection.push(.input(Fixtures.mouse(.down, .left, at: Self.onMenu)))
            await rig.poster.waitForPosts(2)

            let geometry = ShareGeometry(display: Fixtures.main.frame, config: widened)
            let point = try #require(geometry.screenPoint(Self.onMenu, clamp: .inside))
            #expect(start.stream.applied == [widened])
            #expect(point.x > Fixtures.document.origin.x + Fixtures.document.size.width)
            #expect(RoundedFrame(frame: Self.menu, cornerRadius: 0).contains(point))
            #expect(
                rig.poster.posted == [
                    Fixtures.postedMove(to: point),
                    Fixtures.postedMouse(.down, .left, at: point, clickCount: 1),
                ])
            rig.connection.hangUp()
            await served
        }

        // The share's picture follows the capture's before the capture
        // changes, and a frame in flight of the window alone keeps its
        // mapping by its size.
        @Test("frames arriving while the capture widens over a menu keep their own mapping")
        func framesDuringApply() async throws {
            let sleeper = FakePollSleeper(.stepped)
            let rig = Rig(
                [.show(Rig.pane)], then: .staysOpen, reader: [.window(Self.snapshot)],
                capture: FakeCapture(applies: .held), sleeper: sleeper,
                focus: Self.focus())
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))
            await sleeper.waitForPark()
            let start = try rig.firstStart()
            let widened = try Self.widened()

            sleeper.advance()
            await start.stream.applyGate.waitForArrivals(1)
            start.sink.deliver(AppSessionTests.Panel.frame(1, start.config.outputSize))
            await rig.connection.waitForSent { Rig.sequences($0) == [1] }
            rig.connection.push(.input(Fixtures.mouse(.down, .left, at: Self.inWindow)))
            rig.connection.push(.input(Fixtures.mouse(.up, .left, at: Self.inWindow)))
            await rig.poster.waitForPosts(3)
            start.sink.deliver(AppSessionTests.Panel.frame(2, widened.outputSize))
            await rig.connection.waitForSent { Rig.sequences($0) == [1, 2] }
            rig.connection.push(.input(Fixtures.mouse(.down, .left, at: Self.onMenu)))
            await rig.poster.waitForPosts(5)
            start.stream.applyGate.releaseOne()

            let inWindow = try Self.point(Self.inWindow, in: start.config)
            let onMenu = try Self.point(Self.onMenu, in: widened)
            #expect(
                rig.poster.posted == [
                    Fixtures.postedMove(to: inWindow),
                    Fixtures.postedMouse(.down, .left, at: inWindow, clickCount: 1),
                    Fixtures.postedMouse(.up, .left, at: inWindow, clickCount: 1),
                    Fixtures.postedMove(to: onMenu),
                    Fixtures.postedMouse(.down, .left, at: onMenu, clickCount: 1),
                ])
            rig.connection.hangUp()
            await served
        }

        // `raise` is accepted and does nothing yet: the session doesn't
        // end, answer or move focus.
        @Test("raise is accepted and changes nothing")
        func raiseIgnored() async {
            let rig = Rig([.show(Rig.pane), .raise(windowID: 42)])
            await rig.session.run()
            #expect(rig.connection.sent == [.hello(.current)])
            #expect(rig.focus.calls.isEmpty)
            #expect(
                rig.log.events == [
                    .started, .sharing(windowID: 42), .stoppedSharing(windowID: 42),
                    .ended(.peerClosed),
                ])
        }

        // A pixel of the window alone's picture, in the document.
        static let inWindow = Point(x: 200, y: 200)

        // The global point `pixel` of `config`'s picture maps to.
        static func point(_ pixel: Point, in config: CaptureConfig) throws -> Point {
            let geometry = ShareGeometry(display: Fixtures.main.frame, config: config)
            return try #require(geometry.screenPoint(pixel, clamp: .inside))
        }

        // The document captured with the menu into the 800 × 460 pane.
        static func widened() throws -> CaptureConfig {
            try #require(
                CaptureGeometry.configuration(
                    window: Fixtures.document, displays: [Fixtures.main],
                    pane: PixelSize(width: 800, height: 460), including: [menu]))
        }
    }
}
