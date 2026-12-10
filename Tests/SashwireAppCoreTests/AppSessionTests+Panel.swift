import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension AppSessionTests {
    // A panel or sheet of window 42's app, reaching left of the window:
    // once the tracker finds it focused, the picture covers it and a click
    // on it is posted on it. Another window of the app is never shown and
    // never takes input.
    @Suite("App session: panels", .timeLimit(.minutes(1)))
    struct Panel {
        // A sheet of window 42 reaching left of it.
        static let sheet = Fixtures.rect(40, 128, 700, 500)

        // Another document of the app, left of window 42 and overlapping it.
        static let otherDocument = Fixtures.rect(20, 80, 600, 500)

        // A pixel near the left edge of the widened picture: on the sheet,
        // left of the window.
        static let nearLeftEdge = Point(x: 5, y: 230)

        @Test("a focused sheet widens the picture, and a click on it is posted on it")
        func clickOnSheetPosted() async throws {
            let panel = Self.sheet
            let sleeper = FakePollSleeper(.stepped)
            let focus = FakeFocus(
                states: [], window: Fixtures.w42.frame,
                match: PanelMatch(kind: .sheet, frames: [panel]),
                panels: [PanelMatch(kind: .sheet, frames: [panel])])
            let rig = Rig(
                [.show(Rig.pane)], then: .staysOpen,
                reader: [.window(Self.snapshot(listing: panel))], sleeper: sleeper, focus: focus)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))
            await sleeper.waitForPark()
            let stream = try rig.firstStart().stream

            let widened = try #require(
                CaptureGeometry.configuration(
                    window: Fixtures.w42.frame, displays: [Fixtures.main],
                    pane: PixelSize(width: 800, height: 460), including: [panel]))
            sleeper.advance()
            await stream.waitForApplies(1)
            try rig.firstStart().sink.deliver(Self.frame(1, widened.outputSize))
            await rig.connection.waitForSent { Rig.sequences($0) == [1] }
            rig.connection.push(.input(Fixtures.mouse(.down, .left, at: Self.nearLeftEdge)))
            await rig.poster.waitForPosts(2)

            let geometry = ShareGeometry(display: Fixtures.main.frame, config: widened)
            let point = try #require(geometry.screenPoint(Self.nearLeftEdge, clamp: .inside))
            #expect(stream.applied == [widened])
            #expect(point.x > panel.origin.x && point.x < Fixtures.w42.frame.origin.x)
            #expect(point.y > panel.origin.y && point.y < panel.origin.y + panel.size.height)
            #expect(focus.calls == [.state])
            #expect(
                rig.poster.posted == [
                    Fixtures.postedMove(to: point),
                    Fixtures.postedMouse(.down, .left, at: point, clickCount: 1),
                ])
            rig.connection.hangUp()
            await served
        }

        // The app's focus is on another document: the focus check finds
        // the shared window not focused for the whole of the first press,
        // which is dropped, then focused for the second.
        @Test("another window of the app with its focus is never shown and takes no press")
        func otherWindowNeverJoins() async throws {
            let sleeper = FakePollSleeper(.stepped)
            let focus = FakeFocus(
                states: Array(repeating: .notFocused, count: 11), then: .focused, panels: [nil])
            let rig = Rig(
                [.show(Rig.pane)], then: .staysOpen,
                reader: [.window(Self.snapshot(listing: Self.otherDocument))],
                sleeper: sleeper, focus: focus)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))
            await sleeper.waitForPark()
            let stream = try rig.firstStart().stream

            sleeper.advance()
            await sleeper.waitForPark()
            rig.connection.push(.input(Fixtures.mouse(.down, .left, at: Self.nearLeftEdge)))
            rig.connection.push(.input(Fixtures.keyDown(0, "a")))
            await rig.poster.waitForPosts(1)

            #expect(stream.applied.isEmpty)
            #expect(rig.poster.posted == [Fixtures.postedKey(.down, 0, "a")])
            #expect(!focus.calls.contains(.activate))
            rig.connection.hangUp()
            await served
        }

        // The Open panel: captured without the app's other windows, drawn
        // centred over a backdrop of the window's last frame; a click on it
        // goes to it, and when it closes the picture is the window again.
        @Test("a focused Open panel is shown over the dimmed window, takes a click, and goes")
        func openPanelShown() async throws {
            let openPanel = Fixtures.rect(300, 150, 400, 300)
            let match = PanelMatch(kind: .panel, frames: [openPanel])
            let sleeper = FakePollSleeper(.stepped)
            let rig = Rig(
                [.show(Rig.pane)], then: .staysOpen,
                reader: [.window(Self.snapshot(listing: openPanel))], sleeper: sleeper,
                focus: FakeFocus(states: [], match: match, panels: [match, nil]))
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))
            await sleeper.waitForPark()
            let start = try rig.firstStart()
            let window = try Rig.config(PixelSize(width: 800, height: 460))
            let shown = try #require(
                CaptureGeometry.panelConfiguration(
                    panel: [openPanel], over: Fixtures.w42.frame, displays: [Fixtures.main],
                    pane: PixelSize(width: 800, height: 460))
            ).filtered(.app(excluding: [42]))
            let canvas = try #require(shown.panel).canvas
            start.sink.deliver(Self.frame(1, window.outputSize))
            await rig.connection.waitForSent { Rig.sequences($0) == [1] }

            sleeper.advance()
            await sleeper.waitForPark()
            start.sink.deliver(Self.frame(2, shown.outputSize))
            await rig.connection.waitForSent { Rig.sequences($0) == [1, 2] }
            let pixel = try Self.centre(of: shown)
            // The press wakes the tracker once posted; the release, which
            // closes the panel, then has it wait 30 ms for its next read.
            rig.connection.push(.input(Fixtures.mouse(.down, .left, at: pixel)))
            await sleeper.waitForParks(3)
            rig.connection.push(.input(Fixtures.mouse(.up, .left, at: pixel)))
            await sleeper.waitForParks(4)
            sleeper.advance()
            await sleeper.waitForPark()
            start.sink.deliver(Self.frame(3, window.outputSize))
            await rig.connection.waitForSent { Rig.sequences($0) == [1, 2, 3] }

            let point = try #require(
                ShareGeometry(display: Fixtures.main.frame, config: shown)
                    .screenPoint(pixel, clamp: .inside))
            #expect(start.stream.applied == [shown, window])
            #expect(
                Self.sizes(rig.connection.sent) == [window.outputSize, canvas, window.outputSize])
            #expect(
                rig.backdrops.made == [FakeBackdrops.Request(sequence: 1, size: canvas)])
            #expect(abs(point.x - 500) <= 1 && abs(point.y - 300) <= 1)
            #expect(
                rig.poster.posted == [
                    Fixtures.postedMove(to: point),
                    Fixtures.postedMouse(.down, .left, at: point, clickCount: 1),
                    Fixtures.postedMouse(.up, .left, at: point, clickCount: 1),
                ])
            rig.connection.hangUp()
            await served
        }

        // The terminal shows the window's picture until the panel's first
        // picture reaches it: a click on that picture goes where it shows.
        @Test("until the panel's picture is sent, a click maps onto the window's picture")
        func clickBeforePanelPicture() async throws {
            let openPanel = Fixtures.rect(300, 150, 400, 300)
            let match = PanelMatch(kind: .panel, frames: [openPanel])
            let sleeper = FakePollSleeper(.stepped)
            let rig = Rig(
                [.show(Rig.pane)], then: .staysOpen,
                reader: [.window(Self.snapshot(listing: openPanel))], sleeper: sleeper,
                focus: FakeFocus(states: [], match: match, panels: [match]))
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))
            await sleeper.waitForPark()
            let start = try rig.firstStart()
            let window = try Rig.config(PixelSize(width: 800, height: 460))
            start.sink.deliver(Self.frame(1, window.outputSize))
            await rig.connection.waitForSent { Rig.sequences($0) == [1] }

            sleeper.advance()
            await sleeper.waitForPark()
            await start.stream.waitForApplies(1)
            let pixel = Point(x: 100, y: 100)
            rig.connection.push(.input(Fixtures.mouse(.down, .left, at: pixel)))
            await rig.poster.waitForPosts(2)

            let point = try #require(
                ShareGeometry(display: Fixtures.main.frame, config: window)
                    .screenPoint(pixel, clamp: .inside))
            #expect(
                rig.poster.posted.last
                    == Fixtures.postedMouse(.down, .left, at: point, clickCount: 1))
            rig.connection.hangUp()
            await served
        }

        // The panel's picture is drawn before the capture changes to it,
        // and the window's after the capture changes back: no frame of the
        // window is sent as the panel's, nor a panel frame as the window's.
        @Test("frames arriving while the capture changes are shown as the picture they match")
        func framesDuringApply() async throws {
            let openPanel = Fixtures.rect(300, 150, 400, 300)
            let match = PanelMatch(kind: .panel, frames: [openPanel])
            let sleeper = FakePollSleeper(.stepped)
            let rig = Rig(
                [.show(Rig.pane)], then: .staysOpen,
                reader: [.window(Self.snapshot(listing: openPanel))],
                capture: FakeCapture(applies: .held), sleeper: sleeper,
                focus: FakeFocus(states: [], match: match, panels: [match, nil]))
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))
            await sleeper.waitForPark()
            let start = try rig.firstStart()
            let window = try Rig.config(PixelSize(width: 800, height: 460))
            let shown = try #require(
                CaptureGeometry.panelConfiguration(
                    panel: [openPanel], over: Fixtures.w42.frame, displays: [Fixtures.main],
                    pane: PixelSize(width: 800, height: 460)))
            let canvas = try #require(shown.panel).canvas
            start.sink.deliver(Self.frame(1, window.outputSize))
            await rig.connection.waitForSent { Rig.sequences($0) == [1] }

            // Opening: the capture is still of the window.
            sleeper.advance()
            await start.stream.applyGate.waitForArrivals(1)
            start.sink.deliver(Self.frame(2, window.outputSize))
            start.stream.applyGate.releaseOne()
            await sleeper.waitForPark()
            start.sink.deliver(Self.frame(3, shown.outputSize))
            await rig.connection.waitForSent { Rig.sequences($0) == [1, 3] }

            // Closing: the capture is still of the panel.
            sleeper.advance()
            await start.stream.applyGate.waitForArrivals(2)
            start.sink.deliver(Self.frame(4, shown.outputSize))
            await rig.connection.waitForSent { Rig.sequences($0) == [1, 3, 4] }
            start.stream.applyGate.releaseOne()
            await sleeper.waitForPark()
            start.sink.deliver(Self.frame(5, window.outputSize))
            await rig.connection.waitForSent { Rig.sequences($0) == [1, 3, 4, 5] }

            #expect(
                Self.sizes(rig.connection.sent) == [
                    window.outputSize, canvas, canvas, window.outputSize,
                ])
            rig.connection.hangUp()
            await served
        }

        // The pixel at the centre of the panel in the picture `config`
        // draws.
        static func centre(of config: CaptureConfig) throws -> Point {
            let picture = try #require(config.panel)
            return Point(
                x: Double(picture.left + config.outputSize.width / 2),
                y: Double(picture.top + config.outputSize.height / 2))
        }

        // A black frame of window 42 numbered `sequence`, of `size`.
        static func frame(_ sequence: UInt64, _ size: PixelSize) -> Frame {
            Frame(
                windowID: 42, sequence: sequence, width: UInt32(size.width),
                height: UInt32(size.height), bytesPerRow: UInt32(size.width * Frame.bytesPerPixel),
                dirtyRects: [], pixels: Data(count: size.width * size.height * Frame.bytesPerPixel))
        }

        // The sizes of the frames in `messages`.
        static func sizes(_ messages: [Message]) -> [PixelSize] {
            messages.compactMap { message in
                guard case .frame(let frame) = message else {
                    return nil
                }
                return PixelSize(width: Int(frame.width), height: Int(frame.height))
            }
        }

        // Window 42 on the main display, with `listed` among its app's
        // on-screen windows.
        static func snapshot(listing listed: Rect) -> WindowSnapshot {
            WindowSnapshot(
                frame: Fixtures.w42.frame, displays: [Fixtures.main],
                appWindows: [
                    Fixtures.appWindow(42, Fixtures.w42.frame), Fixtures.appWindow(78, listed),
                ])
        }
    }
}
