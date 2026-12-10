import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

// Input while the shared window's panel or sheet has its app's focus: it
// is posted into the panel or sheet, and the shared window is never
// raised over it. A press or scroll lands only where the window server's
// hit test finds the shared window, its sheet, a popover of them or any
// menu of the app, never in a crop corner another window may fill nor on
// a window floating over them; its drags and release stay on the window
// it was pressed on, unless they go where a press may land now.
extension InputInjectorTests {
    @Suite("Input injector: panels", .timeLimit(.minutes(1)))
    struct Panel {
        // The TextEdit document captured at full size, 1760 × 896 pixels,
        // and with its sheet, 1760 × 1056: the union reaches 80 points
        // below the document.
        static let fullPane = PixelSize(width: 2000, height: 2000)
        static let sheet = Fixtures.rect(190, 128, 700, 500)
        static let sheetMatch = PanelMatch(kind: .sheet, frames: [sheet], windowIDs: [78])

        // Pixels of the union crop, and the points they map to: in the
        // sheet below the document, in the document, and in the bottom
        // left corner, below the document and left of the sheet.
        static let inSheet = (pixel: Point(x: 800, y: 1000), point: Point(x: 500, y: 600))
        static let inDocument = (pixel: Point(x: 800, y: 400), point: Point(x: 500, y: 300))
        static let inCorner = Point(x: 10, y: 1000)

        @Test("a panel behind another app gets its app made frontmost, not the window raised")
        func panelBehindActivates() async {
            let rig = InjectorRig(focus: FakeFocus(states: [.panelBehind, .focused]))

            let result = await rig.injector.inject(Fixtures.keyDown(0, "a"))

            #expect(result == .posted)
            #expect(rig.focus.calls == [.state, .activate, .state])
            #expect(rig.poster.posted == [Fixtures.postedKey(.down, 0, "a")])
        }

        @Test("a press is dropped when the panel's app can't be made frontmost")
        func failedActivationDrops() async {
            let rig = InjectorRig(focus: FakeFocus(states: [.panelBehind], activate: .failed))

            let result = await rig.injector.inject(Fixtures.keyDown(0, "a"))

            #expect(result == .dropped(.unfocused))
            #expect(rig.focus.calls == [.state, .activate])
            #expect(rig.poster.posted.isEmpty)
        }

        // Another document or an inspector of the app has its focus: no
        // panel matched (`PanelMatching`), so the window is raised as
        // before, and the press dropped when it never gets the focus.
        @Test("a press while another window of the app has its focus is dropped")
        func otherWindowDrops() async {
            let rig = InjectorRig(focus: FakeFocus(states: [], then: .notFocused))

            let result = await rig.injector.inject(Fixtures.keyDown(0, "a"))

            #expect(result == .dropped(.unfocused))
            #expect(!rig.focus.calls.contains(.activate))
            #expect(rig.focus.calls.prefix(2) == [.state, .raise])
            #expect(rig.poster.posted.isEmpty)
        }

        @Test("a press in the sheet or the window is posted at its point", arguments: [0, 1])
        func pressInsidePosted(row: Int) async throws {
            let target = [Self.inSheet, Self.inDocument][row]
            let rig = try Self.rig(match: Self.sheetMatch)

            let result = await rig.injector.inject(Fixtures.mouse(.down, .left, at: target.pixel))

            #expect(result == .posted)
            #expect(
                rig.poster.posted == [
                    Fixtures.postedMove(to: target.point),
                    Fixtures.postedMouse(.down, .left, at: target.point, clickCount: 1),
                ])
        }

        @Test("a press in a crop corner outside the window and the sheet is dropped")
        func pressInCornerDropped() async throws {
            let rig = try Self.rig(match: Self.sheetMatch)

            let result = await rig.injector.inject(Fixtures.mouse(.down, .left, at: Self.inCorner))

            #expect(result == .dropped(.outsideWindow))
            #expect(rig.poster.posted.isEmpty)
        }

        @Test("a scroll in a crop corner outside the window and the sheet is dropped")
        func scrollInCornerDropped() async throws {
            let rig = try Self.rig(match: Self.sheetMatch)

            let result = await rig.injector.inject(
                Fixtures.mouse(.scroll, .noButton, at: Self.inCorner, scrollY: 3))

            #expect(result == .dropped(.outsideWindow))
            #expect(rig.poster.posted.isEmpty)
        }

        // The tracker still crops the union for up to a second.
        @Test("a press where the sheet was, after it closed, is dropped")
        func pressInClosedSheetDropped() async throws {
            let rig = try Self.rig(match: nil)

            let result = await rig.injector.inject(
                Fixtures.mouse(.down, .left, at: Self.inSheet.pixel))

            #expect(result == .dropped(.outsideWindow))
            #expect(rig.poster.posted.isEmpty)
        }

        @Test("a key goes to the sheet wherever the pointer is")
        func keyUnaffected() async throws {
            let rig = try Self.rig(match: Self.sheetMatch, window: nil)

            let result = await rig.injector.inject(Fixtures.keyDown(0, "a"))

            #expect(result == .posted)
        }

        // A drag-and-drop released in the crop's corner would drop onto
        // whatever lies there: another app's window, or the desktop.
        @Test("a drag that started in the sheet is kept on it, and so is its release")
        func dragKeptOnSheet() async throws {
            let rig = try Self.rig(match: Self.sheetMatch)
            _ = await rig.injector.inject(Fixtures.mouse(.down, .left, at: Self.inSheet.pixel))

            let drag = await rig.injector.inject(Fixtures.mouse(.drag, .left, at: Self.inCorner))
            let release = await rig.injector.inject(Fixtures.mouse(.up, .left, at: Self.inCorner))

            // The corner pixel maps to (105, 600), left of the sheet.
            let kept = Point(x: 190, y: 600)
            #expect(drag == .posted)
            #expect(release == .posted)
            #expect(
                rig.poster.posted.suffix(2) == [
                    Fixtures.postedMouse(.drag, .left, at: kept, clickCount: 1),
                    Fixtures.postedMouse(.up, .left, at: kept, clickCount: 1),
                ])
        }

        // TextEdit's Fonts panel floats over documents and their sheets;
        // Accessibility finds it a window of its own.
        @Test("a press on a floating window of the app, over the sheet, is dropped")
        func floatingWindowDrops() async throws {
            let fonts = ScreenWindow(
                windowID: 60, frame: Fixtures.rect(400, 500, 600, 300), ownerPID: 100, layer: 3)
            let rig = try Self.rig(
                match: Self.sheetMatch, windows: [fonts, Self.sheetWindow, Self.documentWindow],
                element: .window(WindowSummary(frame: fonts.frame, title: nil, windowID: 60)))

            let result = await rig.injector.inject(
                Fixtures.mouse(.down, .left, at: Self.inSheet.pixel))

            #expect(result == .dropped(.outsideWindow))
            #expect(rig.poster.posted.isEmpty)
        }

        // Levels 20 and up: the visible Dock or a notification banner over
        // the window, another app's menu.
        @Test(
            "a press or scroll on another app's window over the window is dropped",
            arguments: [0, 20, 101])
        func otherAppDrops(layer: Int) async throws {
            let other = ScreenWindow(
                windowID: 61, frame: Fixtures.rect(400, 250, 300, 200), ownerPID: 200,
                layer: layer)
            let rig = try Self.rig(match: nil, windows: [other, Self.documentWindow])

            let press = await rig.injector.inject(
                Fixtures.mouse(.down, .left, at: Self.inDocument.pixel))
            let scroll = await rig.injector.inject(
                Fixtures.mouse(.scroll, .noButton, at: Self.inDocument.pixel, scrollY: 3))

            #expect(press == .dropped(.outsideWindow))
            #expect(scroll == .dropped(.outsideWindow))
            #expect(rig.poster.posted.isEmpty)
            #expect(rig.focus.elementReadCount == 0)
        }

        @Test("a press on a popover of the window is posted; on another document, dropped")
        func popoverTakes() async throws {
            let over = ScreenWindow(
                windowID: 70, frame: Fixtures.rect(400, 250, 300, 200), ownerPID: 100, layer: 0)
            let shared = WindowSummary(frame: Fixtures.document, title: nil, windowID: 42)
            let other = WindowSummary(frame: over.frame, title: nil, windowID: 70)
            let popover = try Self.rig(
                match: nil, windows: [over, Self.documentWindow], element: .window(shared))
            let document = try Self.rig(
                match: nil, windows: [over, Self.documentWindow], element: .window(other))

            let onPopover = await popover.injector.inject(
                Fixtures.mouse(.down, .left, at: Self.inDocument.pixel))
            let onDocument = await document.injector.inject(
                Fixtures.mouse(.down, .left, at: Self.inDocument.pixel))

            #expect(onPopover == .posted)
            #expect(onDocument == .dropped(.outsideWindow))
            #expect(document.poster.posted.isEmpty)
        }

        // The hit test waits on the main actor, which a password prompt
        // can hold, and the walk on the app.
        @Test("a press whose hit test ends past its deadline is dropped")
        func lateHitDrops() async throws {
            let clock = FakeInputClock()
            let rig = try Self.rig(match: nil, clock: clock, hitTime: .milliseconds(301))

            let result = await rig.injector.inject(
                Fixtures.mouse(.down, .left, at: Self.inDocument.pixel))

            #expect(result == .dropped(.unfocused))
            #expect(rig.poster.posted.isEmpty)
        }

        // The deadline counts from the first check, not from the hit test:
        // a 250 ms check and a 60 ms hit end at 310 ms, past it.
        @Test("a press whose focus check and hit test together pass its deadline is dropped")
        func focusAndHitDrop() async throws {
            let clock = FakeInputClock()
            let rig = try Self.rig(
                match: nil, clock: clock, callTime: .milliseconds(250), hitTime: .milliseconds(60))

            let result = await rig.injector.inject(
                Fixtures.mouse(.down, .left, at: Self.inDocument.pixel))

            #expect(result == .dropped(.unfocused))
            #expect(rig.focus.calls == [.state])
            #expect(rig.poster.posted.isEmpty)
        }

        @Test("a press on a popover that closes while Accessibility is asked is dropped")
        func changedHitDrops() async throws {
            let over = ScreenWindow(
                windowID: 70, frame: Fixtures.rect(400, 250, 300, 200), ownerPID: 100, layer: 0)
            let shared = WindowSummary(frame: Fixtures.document, title: nil, windowID: 42)
            let rig = try Self.rig(
                match: nil, windows: [over, Self.documentWindow], element: .window(shared),
                laterWindows: [Self.documentWindow])

            let result = await rig.injector.inject(
                Fixtures.mouse(.down, .left, at: Self.inDocument.pixel))

            #expect(result == .dropped(.outsideWindow))
            #expect(rig.focus.windowReadCount == 2)
            #expect(rig.poster.posted.isEmpty)
        }

        // A popover of the sheet reaching past the widened picture is left
        // out of it; the terminal shows the sheet there.
        @Test("a press on a popover the picture leaves out is dropped")
        func leftOutPopoverDrops() async throws {
            let over = ScreenWindow(
                windowID: 70, frame: Fixtures.rect(400, 500, 300, 200), ownerPID: 100, layer: 0)
            let rig = try Self.rig(
                match: Self.sheetMatch, windows: [over, Self.sheetWindow, Self.documentWindow],
                element: .window(WindowSummary(frame: Self.sheet, title: nil, windowID: 78)),
                leftOut: [70])

            let result = await rig.injector.inject(
                Fixtures.mouse(.down, .left, at: Self.inSheet.pixel))

            #expect(result == .dropped(.outsideWindow))
            #expect(rig.focus.elementReadCount == 0)
        }

        // A drag and a release off the sheet are decided too: they may go
        // onto a menu the press opened (InputInjectorTests+Menus.swift). A
        // drag that nothing may take asks again where it would be kept; a
        // release left unmoved, whether a menu lies where the pointer went.
        @Test(
            "a press or scroll asks the window server once, a drag or release off its part twice")
        func hitReadPerPress() async throws {
            let rig = try Self.rig(match: Self.sheetMatch)

            _ = await rig.injector.inject(Fixtures.keyDown(0, "a"))
            let afterKey = rig.focus.windowReadCount
            _ = await rig.injector.inject(Fixtures.mouse(.down, .left, at: Self.inSheet.pixel))
            _ = await rig.injector.inject(Fixtures.mouse(.drag, .left, at: Self.inCorner))
            _ = await rig.injector.inject(Fixtures.mouse(.up, .left, at: Self.inCorner))
            _ = await rig.injector.inject(
                Fixtures.mouse(.scroll, .noButton, at: Self.inSheet.pixel, scrollY: 3))

            #expect(afterKey == 0)
            #expect(rig.focus.windowReadCount == 6)
            #expect(rig.focus.elementReadCount == 0)
        }

        // The document and its sheet as the window server reports them.
        static let documentWindow = ScreenWindow(
            windowID: 42, frame: Fixtures.document, ownerPID: 100, layer: 0)
        static let sheetWindow = ScreenWindow(
            windowID: 78, frame: sheet, ownerPID: 100, layer: 0)

        // An injector capturing the document with its sheet into
        // `fullPane`, whose focus check finds `match`, whose hit test finds
        // the first of `windows` at a point, or by default `match`'s
        // windows over the document at `window`, then `laterWindows` if
        // given, each focus call moving `clock` on by `callTime` and each
        // hit read by `hitTime`; where Accessibility finds `element`, and
        // whose capture leaves out `leftOut`.
        static func rig(
            match: PanelMatch?, window: Rect? = Fixtures.document,
            windows: [ScreenWindow]? = nil, element: ElementHit? = nil, leftOut: [UInt32] = [],
            laterWindows: [ScreenWindow]? = nil, clock: FakeInputClock = FakeInputClock(),
            callTime: Duration = .zero, hitTime: Duration = .zero
        ) throws -> InjectorRig {
            let widened = try #require(
                CaptureGeometry.configuration(
                    window: Fixtures.document, displays: [Fixtures.main], pane: fullPane,
                    including: [sheet]))
            let config = CaptureConfig(
                displayID: widened.displayID, sourceRect: widened.sourceRect,
                outputSize: widened.outputSize, filter: .app(excluding: leftOut))
            return InjectorRig(
                focus: FakeFocus(
                    states: [.focused], window: window, match: match, windows: windows,
                    laterWindows: laterWindows, element: element, clock: clock,
                    callTime: callTime, hitTime: hitTime),
                clock: clock,
                geometry: ShareGeometry(display: Fixtures.main.frame, config: config))
        }
    }
}
