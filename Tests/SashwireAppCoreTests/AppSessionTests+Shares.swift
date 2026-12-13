import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

private typealias Fit = AppSessionTests.Fit

extension AppSessionTests {
    // One session sharing two windows: Safari's window 42, shown in
    // `Rig.pane`, and Notes's window 43, shown in `second`. A show, resize,
    // hide or end of one share leaves the other running; the session's end
    // and Stop all sharing stop both. A share is installed once the session
    // has handled a request after its `show`, so tests that stop a share
    // from outside the request loop wait for a list reply first.
    @Suite("App session: several shares", .timeLimit(.minutes(1)))
    struct Shares {
        static let notes = Fixtures.window(
            id: 43, pid: 200, bundleID: "com.apple.Notes", appName: "Notes", title: "Groceries")

        static let second = PaneSize(windowID: 43, pixelWidth: 800, pixelHeight: 460)

        // The menu's line for Notes's share, from a CLI that sent no
        // client info.
        static let notesShare = Share(
            id: 0, appName: "Notes", windowTitle: "Groceries", sshClient: .reported(nil))

        // What the session ending a share tells the CLI about window
        // `windowID`.
        static func error(_ reply: ErrorReply, about windowID: UInt32) -> Message {
            .error(reply.keyed(.window(windowID)))
        }

        // A session whose CLI shows window 42, then window 43, then sends
        // `messages`, and stays connected.
        static func rig(
            then messages: [Message] = [], resizing: (any WindowResizing)? = nil
        ) -> Rig {
            Rig(
                [.show(Rig.pane), .show(second)] + messages, then: .staysOpen,
                catalog: FakeCatalog([Fixtures.w42, notes]), resizing: resizing)
        }

        // The left button going `action` at the middle of window 43's
        // picture.
        static func click(_ action: MouseAction) -> Message {
            .input(
                .mouse(
                    MouseEvent(
                        windowID: 43, x: Input.middlePixel.x, y: Input.middlePixel.y,
                        button: .left, action: action, scrollX: 0, scrollY: 0, modifiers: [],
                        isPastEdge: false)))
        }

        // Key 0 going `phase` in window 43, typing `text`.
        static func key(_ phase: KeyPhase, typing text: String = "") -> Message {
            .input(
                .key(KeyEvent(windowID: 43, keyCode: 0, text: text, modifiers: [], phase: phase)))
        }

        // The capture of window `windowID`, once it started.
        static func start(of windowID: UInt32, in rig: Rig) throws -> FakeCapture.Start {
            try #require(rig.capture.started.first { $0.windowID == windowID })
        }

        // MARK: - Showing

        @Test("a show of another window adds a share and leaves the first running")
        func secondShowAdds() async {
            let rig = Rig(
                [.clientInfo(Rig.client), .show(Rig.pane), .show(Self.second)], then: .staysOpen,
                catalog: FakeCatalog([Fixtures.w42, Self.notes]))
            async let served: Void = rig.session.run()

            await rig.log.wait(for: .sharing(windowID: 43))

            let streams = rig.capture.started.map(\.stream)
            #expect(rig.capture.started.map(\.windowID) == [42, 43])
            #expect(streams.map(\.stopCount) == [0, 0])
            #expect(
                await rig.shareLabels() == [
                    Share(
                        id: 0, appName: "Safari", windowTitle: "GitHub",
                        sshClient: .reported("10.0.0.12")),
                    Share(
                        id: 0, appName: "Notes", windowTitle: "Groceries",
                        sshClient: .reported("10.0.0.12")),
                ])
            #expect(rig.log.events == [.started, .sharing(windowID: 42), .sharing(windowID: 43)])
            rig.connection.hangUp()
            await served
            #expect(streams.map(\.stopCount) == [1, 1])
        }

        @Test("a show of a window already shared is its resize")
        func showOfSharedResizes() async throws {
            let again = PaneSize(windowID: 42, pixelWidth: 1000, pixelHeight: 580)
            let rig = Rig([.show(Rig.pane), .show(again)], then: .staysOpen)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))
            let stream = try rig.firstStart().stream

            await stream.waitForApplies(1)

            #expect(rig.capture.started.count == 1)
            #expect(stream.applied == [try Rig.config(PixelSize(width: 1000, height: 580))])
            #expect(stream.stopCount == 0)
            rig.connection.hangUp()
            await served
        }

        // MARK: - Changing one share

        @Test("hide stops only its window's share")
        func hideStopsOne() async throws {
            let rig = Self.rig(then: [.hide(windowID: 42)])
            async let served: Void = rig.session.run()

            await rig.log.wait(for: .stoppedSharing(windowID: 42))

            #expect(try Self.start(of: 42, in: rig).stream.stopCount == 1)
            #expect(try Self.start(of: 43, in: rig).stream.stopCount == 0)
            #expect(await rig.shareLabels() == [Self.notesShare])
            #expect(
                rig.log.events == [
                    .started, .sharing(windowID: 42), .sharing(windowID: 43),
                    .stoppedSharing(windowID: 42),
                ])
            rig.connection.hangUp()
            await served
        }

        @Test("one capture ending names its window and leaves the other")
        func oneCaptureEnds() async throws {
            let rig = Self.rig(then: [.listRequest(1)])
            async let served: Void = rig.session.run()
            await rig.connection.waitForSent { $0.count == 2 }
            let ended = Self.error(SessionReplies.windowClosed, about: 42)

            try Self.start(of: 42, in: rig).sink.end(.windowClosed)
            await rig.connection.waitForSent { $0.contains(ended) }

            #expect(try Self.start(of: 43, in: rig).stream.stopCount == 0)
            #expect(await rig.shareLabels() == [Self.notesShare])
            rig.connection.hangUp()
            await served
        }

        @Test("a resize changes only its window's share")
        func resizeChangesOne() async throws {
            let resized = PaneSize(windowID: 43, pixelWidth: 1000, pixelHeight: 580)
            let rig = Self.rig(then: [.resize(resized)])
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 43))
            let safari = try Self.start(of: 42, in: rig).stream
            let notes = try Self.start(of: 43, in: rig).stream

            await notes.waitForApplies(1)

            #expect(notes.applied == [try Rig.config(PixelSize(width: 1000, height: 580))])
            #expect(safari.applied.isEmpty)
            #expect([safari.stopCount, notes.stopCount] == [0, 0])
            rig.connection.hangUp()
            await served
        }

        // MARK: - Input

        // Notes's window 43 (process 200) is the window the window server
        // finds under the click. Only an injector for Notes's window posts
        // a press there: one for Safari's window 42 (process 100) drops
        // it, as another app's window would take it. One focus check is
        // taken, so Safari's share takes no step.
        @Test("input naming one share is posted into its app only")
        func inputGoesToItsShare() async {
            let underClick = ScreenWindow(
                windowID: 43, frame: FakeFocus.anywhere, ownerPID: 200, layer: 0)
            let focus = FakeFocus(states: [], windows: [underClick])
            let rig = Rig(
                [.show(Rig.pane), .show(Self.second), Self.click(.down), Self.click(.up)],
                catalog: FakeCatalog([Fixtures.w42, Self.notes]), focus: focus)

            await rig.session.run()

            #expect(
                rig.poster.posted == [
                    Fixtures.postedMove(to: Input.middle),
                    Fixtures.postedMouse(.down, .left, at: Input.middle, clickCount: 1),
                    Fixtures.postedMouse(.up, .left, at: Input.middle, clickCount: 1),
                ])
            #expect(focus.calls == [.state])
        }

        // Pin: the pane's keys reach only its own share's app. The CLI's
        // key down and key up for Notes's window 43 (process 200) are each
        // posted while the session runs. Only window 43 is checked, as both
        // keys name it, and only the down takes a focus check; Safari's
        // share takes no step.
        // What was posted is read once the list request sent after the keys
        // is answered, before the session ends, so the teardown's release
        // of the held key can't stand in for the CLI's up.
        @Test("a key naming one share is checked against its window only")
        func keyGoesToItsShare() async {
            let focus = FakeFocus(states: [])
            let keys = [Self.key(.down, typing: "a"), Self.key(.up)]
            let rig = Rig(
                [.show(Rig.pane), .show(Self.second)] + keys + [.listRequest(1)],
                then: .staysOpen, catalog: FakeCatalog([Fixtures.w42, Self.notes]), focus: focus)
            async let served: Void = rig.session.run()

            // Requests are handled in order, so the list's reply, after the
            // hello, comes once both keys were.
            await rig.connection.waitForSent { $0.count == 2 }

            #expect(focus.checkedTargets == [FocusTarget(pid: 200, windowID: 43)])
            #expect(
                rig.poster.posted == [
                    Fixtures.postedKey(.down, 0, "a"), Fixtures.postedKey(.up, 0),
                ])
            rig.connection.hangUp()
            await served
        }

        // MARK: - Stopping every share

        // Review Focus 5. Each window is fitted before the stop, so each
        // has a frame to be put back to, and is put back once.
        @Test("Stop all sharing sends each share its keyed error")
        func stopAllKeysEach() async throws {
            let safari = FakeResizer(window: Fit.original)
            let notes = FakeResizer(window: Self.notes.frame)
            let rig = Self.rig(
                then: [.listRequest(1)], resizing: FakeWindowResizers([42: safari, 43: notes]))
            async let served: Void = rig.session.run()
            await rig.connection.waitForSent { $0.count == 2 }
            await safari.waitForSets(1)
            await notes.waitForSets(1)

            await rig.registry.stopAll(.stoppedAtMac)

            let errors = rig.connection.sent.filter(Self.isError)
            #expect(errors.count == 2)
            #expect(errors.contains(Self.error(SessionReplies.stoppedAtMac, about: 42)))
            #expect(errors.contains(Self.error(SessionReplies.stoppedAtMac, about: 43)))
            #expect(rig.capture.started.map(\.stream.stopCount) == [1, 1])
            #expect(await rig.registry.current().isEmpty)
            #expect(safari.frame == Fit.original)
            #expect(notes.frame == Self.notes.frame)
            #expect(safari.sets == [Fit.fitted, Fit.original])
            #expect(notes.sets == [Fit.fitted, Self.notes.frame])
            rig.connection.hangUp()
            await served
            #expect(rig.capture.started.map(\.stream.stopCount) == [1, 1])
            #expect(rig.connection.closeCount == 1)
        }

        @Test("the teardown puts back every window")
        func teardownRestoresEvery() async {
            let safari = FakeResizer(window: Fit.original)
            let notes = FakeResizer(window: Self.notes.frame)
            let rig = Self.rig(resizing: FakeWindowResizers([42: safari, 43: notes]))
            async let served: Void = rig.session.run()
            await safari.waitForSets(1)
            await notes.waitForSets(1)
            #expect(safari.sets == [Fit.fitted])
            #expect(notes.sets == [Fit.fitted])

            rig.connection.hangUp()
            await served

            #expect(safari.sets == [Fit.fitted, Fit.original])
            #expect(safari.frame == Fit.original)
            #expect(notes.sets == [Fit.fitted, Self.notes.frame])
            #expect(notes.frame == Self.notes.frame)
        }

        // Review Focus 5. Window 42's share is installed and fitted, and
        // still running, when the session is cancelled while window 43's
        // capture starts; that capture answers only after the teardown, so
        // it is stopped and never listed, and its window never touched.
        @Test("a teardown while another share is still starting stops both and puts the first back")
        func teardownWhileStarting() async throws {
            let capture = FakeCapture(starts: .held)
            let safari = FakeResizer(window: Fit.original)
            let notes = FakeResizer(window: Self.notes.frame)
            let rig = Rig(
                [.show(Rig.pane), .show(Self.second)], then: .staysOpen,
                catalog: FakeCatalog([Fixtures.w42, Self.notes]),
                resizing: FakeWindowResizers([42: safari, 43: notes]), capture: capture)
            let running = Task { await rig.session.run() }
            await capture.waitForStartRequests(1)
            capture.releaseOneStart()
            await rig.log.wait(for: .sharing(windowID: 42))
            await safari.waitForSets(1)
            await capture.waitForStartRequests(2)
            #expect(try rig.firstStart().stream.stopCount == 0)

            running.cancel()
            await rig.connection.waitForClose()
            capture.releaseStarts()
            await running.value

            #expect(capture.started.map(\.windowID) == [42, 43])
            #expect(capture.started.map(\.stream.stopCount) == [1, 1])
            #expect(safari.sets == [Fit.fitted, Fit.original])
            #expect(safari.frame == Fit.original)
            #expect(notes.sets.isEmpty)
            #expect(await rig.registry.current().isEmpty)
            #expect(rig.connection.closeCount == 1)
            #expect(
                rig.log.events == [
                    .started, .sharing(windowID: 42), .stoppedSharing(windowID: 42),
                    .ended(.cancelled),
                ])
        }

        private static func isError(_ message: Message) -> Bool {
            guard case .error = message else {
                return false
            }

            return true
        }
    }
}
