import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

// How input travels. With control of every app it goes through the Mac's
// input stream. With only chosen apps macOS refuses that, so it goes
// straight to the app, each pointer event naming the window it is for.
extension InputInjectorTests {
    @Suite("Input injector: how input travels", .timeLimit(.minutes(1)))
    struct Route {
        // The shared window, with `Fixtures.screenPoint` on it, and a menu
        // of its app lower down.
        static let document = ScreenWindow(
            windowID: 42, frame: Fixtures.rect(-1820, -80, 800, 600), ownerPID: 100, layer: 0)
        static let menu = ScreenWindow(
            windowID: 50, frame: Fixtures.rect(-1620, 120, 200, 300), ownerPID: 100, layer: 101)

        // A pixel on the menu, and its point on the screen.
        static let onMenu = (pixel: Point(x: 600, y: 600), point: Point(x: -1520, y: 220))

        @Test("with control of every app, input goes through the Mac's input stream")
        func everyApp() async {
            let rig = Self.rig(windows: [Self.document])
            rig.permissions.set(.accessibility, .granted)

            _ = await rig.injector.inject(Fixtures.keyDown(0, "a"))
            _ = await rig.injector.inject(Fixtures.mouse(.down, .left))

            #expect(rig.poster.routed.map(\.route) == [.stream, .stream])
        }

        @Test("with chosen apps, a key goes to the app")
        func keyToApp() async {
            let rig = Self.chosen(windows: [Self.document])

            _ = await rig.injector.inject(Fixtures.keyDown(0, "a"))
            _ = await rig.injector.inject(Fixtures.keyUp(0))

            let route = InputRoute.app(pid: 100, window: nil)
            #expect(
                rig.poster.routed == [
                    FakePoster.Post([Fixtures.postedKey(.down, 0, "a")], by: route),
                    FakePoster.Post([Fixtures.postedKey(.up, 0)], by: route),
                ])
        }

        @Test("with chosen apps, a click and a scroll name the window they land on")
        func clickNamesWindow() async {
            let rig = Self.chosen(windows: [Self.menu, Self.document])

            _ = await rig.injector.inject(Fixtures.mouse(.down, .right))
            _ = await rig.injector.inject(Fixtures.mouse(.up, .right))
            _ = await rig.injector.inject(Fixtures.mouse(.down, .left, at: Self.onMenu.pixel))
            _ = await rig.injector.inject(Fixtures.mouse(.up, .left, at: Self.onMenu.pixel))
            _ = await rig.injector.inject(Fixtures.mouse(.scroll, .noButton, scrollY: 3))

            // A move leads the first click, the menu's click and the scroll.
            #expect(rig.windows == [42, 42, 42, 50, 50, 50, 42, 42])
            #expect(rig.poster.routed.allSatisfy { $0.route != .stream })
        }

        @Test("with chosen apps, a drag and its release stay with the window pressed on")
        func dragKeepsWindow() async {
            let rig = Self.chosen(windows: [Self.menu, Self.document])

            _ = await rig.injector.inject(Fixtures.mouse(.down, .left))
            _ = await rig.injector.inject(Fixtures.mouse(.drag, .left, at: Self.onMenu.pixel))
            _ = await rig.injector.inject(Fixtures.mouse(.up, .left, at: Self.onMenu.pixel))

            #expect(rig.windows == [42, 42, 42, 42])
            #expect(
                rig.poster.posted.last
                    == Fixtures.postedMouse(.up, .left, at: Self.onMenu.point, clickCount: 1))
        }

        @Test("with chosen apps, a move names the window under it, and none of another app")
        func moveNamesWindow() async {
            let rig = Self.chosen(windows: [Self.menu, Self.document])
            let other = Self.chosen(windows: [
                ScreenWindow(windowID: 9, frame: Self.document.frame, ownerPID: 200, layer: 0),
                Self.document,
            ])

            let onDocument = await rig.injector.inject(Fixtures.mouse(.move, .noButton))
            let onMenu = await rig.injector.inject(
                Fixtures.mouse(.move, .noButton, at: Self.onMenu.pixel))
            let covered = await other.injector.inject(Fixtures.mouse(.move, .noButton))

            #expect([onDocument, onMenu, covered] == [.posted, .posted, .dropped(.outsideWindow)])
            #expect(rig.windows == [42, 50])
            #expect(other.poster.posted.isEmpty)
        }

        @Test("with chosen apps, stopping releases a button on the window pressed on")
        func stopReleases() async {
            let rig = Self.chosen(windows: [Self.document])
            _ = await rig.injector.inject(Fixtures.mouse(.down, .left))
            _ = await rig.injector.inject(Fixtures.keyDown(0, "a"))

            await rig.injector.stop()

            #expect(
                rig.poster.routed.suffix(2) == [
                    FakePoster.Post(
                        [Fixtures.postedMouse(.up, .left, clickCount: 1)],
                        by: .app(pid: 100, window: Self.document)),
                    FakePoster.Post([Fixtures.postedKey(.up, 0)], by: .app(pid: 100, window: nil)),
                ])
        }

        @Test("a button pressed with full access is released on its window once apps are chosen")
        func narrowedMeanwhile() async {
            let rig = Self.rig(windows: [Self.document])
            _ = await rig.injector.inject(Fixtures.mouse(.down, .left))

            rig.permissions.choose(["com.apple.Safari"])
            _ = await rig.injector.inject(Fixtures.mouse(.up, .left))

            #expect(rig.poster.routed.first?.route == .stream)
            #expect(rig.poster.routed.last?.route == .app(pid: 100, window: Self.document))
        }

        @Test(
            "with chosen apps, an Open panel or Save sheet takes no input",
            arguments: [
                PanelMatch(kind: .panel, frames: [document.frame]),
                PanelMatch(kind: .sheet, frames: [document.frame], host: .panelService),
            ],
            [
                Fixtures.keyDown(0, "a"), Fixtures.mouse(.down, .left),
                Fixtures.mouse(.scroll, .noButton, scrollY: 3),
            ])
        func systemPanelRefused(match: PanelMatch, event: InputEvent) async {
            let rig = Self.chosen(windows: [Self.document], match: match)

            #expect(await rig.injector.inject(event) == .dropped(.systemPanel))
            #expect(rig.poster.posted.isEmpty)
        }

        @Test("with chosen apps, the app's own sheet takes input")
        func ownSheetTakesInput() async {
            let match = PanelMatch(kind: .sheet, frames: [Self.document.frame])
            let rig = Self.chosen(windows: [Self.document], match: match)

            #expect(await rig.injector.inject(Fixtures.keyDown(0, "a")) == .posted)
        }

        // An injector for window 42 of app 100, with `windows` on screen,
        // front to back, and `match` shown with the window. The menu is a
        // menu to Accessibility too.
        static func rig(windows: [ScreenWindow], match: PanelMatch? = nil) -> InjectorRig {
            InjectorRig(
                focus: FakeFocus(states: [], match: match, windows: windows, element: .menu))
        }

        // The same, while Sashwire may control only chosen apps.
        static func chosen(windows: [ScreenWindow], match: PanelMatch? = nil) -> InjectorRig {
            let rig = rig(windows: windows, match: match)
            rig.permissions.choose(["com.apple.Safari"])
            return rig
        }
    }
}

extension InjectorRig {
    // The window each input named, in order; 0 for one that named none.
    fileprivate var windows: [UInt32] {
        poster.routed.flatMap { post in
            guard case .app(_, let window) = post.route else {
                return post.inputs.map { _ in UInt32(0) }
            }
            return post.inputs.map { _ in window?.windowID ?? 0 }
        }
    }
}
