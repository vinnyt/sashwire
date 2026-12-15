import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension AppSessionTests {
    // Input for the shared window: mapped and posted one event at a time,
    // refused once per run while viewing is off, dropped for any other
    // window and never logged. Window 42 is captured from
    // (100, 100, 1340, 800) on the main display into 770 × 460 frames.
    // Releasing what input holds is in AppSessionTests+InputRelease.swift;
    // input while setup is unfinished, in AppSessionTests+Setup.swift.
    @Suite("App session: input", .timeLimit(.minutes(1)))
    struct Input {
        // The middle of window 42's capture on screen, and that pixel in a
        // 770 × 460 frame.
        static let middle = Point(x: 770, y: 500)
        static let middlePixel = Point(x: 385, y: 230)

        // A 16 × 10 frame of window 42.
        static let smallFrame = Frame(
            windowID: 42, sequence: 1, width: 16, height: 10, bytesPerRow: 64, dirtyRects: [],
            pixels: Data(count: 640))

        // Key 0 going down in window `windowID`.
        static func keyDown(inWindow windowID: UInt32) -> Message {
            .input(
                .key(
                    KeyEvent(
                        windowID: windowID, keyCode: 0, text: "a", modifiers: [], phase: .down)))
        }

        // A left press at `pixel` of window 42's frame.
        static func press(at pixel: Point = middlePixel) -> Message {
            .input(Fixtures.mouse(.down, .left, at: pixel))
        }

        // MARK: - Posting

        @Test("keys for the shared window reach the poster, with no reply")
        func keysReachThePoster() async {
            let rig = Rig([
                .show(Rig.pane), .input(Fixtures.keyDown(0, "a")), .input(Fixtures.keyUp(0)),
            ])

            await rig.session.run()

            #expect(
                rig.poster.posted == [
                    Fixtures.postedKey(.down, 0, "a"), Fixtures.postedKey(.up, 0),
                ])
            #expect(rig.connection.sent == [.hello(.current)])
        }

        @Test("a click is mapped from the frame to the screen")
        func clickMapsToScreen() async {
            let rig = Rig([.show(Rig.pane), Self.press()], then: .staysOpen)
            async let served: Void = rig.session.run()

            await rig.poster.waitForPosts(2)

            #expect(
                rig.poster.posted == [
                    Fixtures.postedMove(to: Self.middle),
                    Fixtures.postedMouse(.down, .left, at: Self.middle, clickCount: 1),
                ])
            rig.connection.hangUp()
            await served
        }

        @Test("clicks are mapped into the size of the last frame sent")
        func frameSizeUsedForClicks() async throws {
            let rig = Rig([.show(Rig.pane)], then: .staysOpen)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))

            try rig.firstStart().sink.deliver(Self.smallFrame)
            await rig.connection.waitForSent { $0.contains(.frame(Self.smallFrame)) }
            rig.connection.push(Self.press(at: Point(x: 8, y: 5)))
            await rig.poster.waitForPosts(2)

            #expect(
                rig.poster.posted.last
                    == Fixtures.postedMouse(.down, .left, at: Self.middle, clickCount: 1))
            rig.connection.hangUp()
            await served
        }

        // A menu opens on a button's press; a click on Open, Cancel or a
        // file opens or closes a panel or sheet on its release. The app acts
        // a few milliseconds after the event is posted, so the tracker reads
        // about 30, 100 and 250 ms later rather than up to a second later.
        @Test("a posted press or release has the tracker read about 30, 100 and 250 ms later")
        func pressOrReleaseWakesTracker() async throws {
            let sleeper = FakePollSleeper(.stepped)
            let rig = Rig([.show(Rig.pane)], then: .staysOpen, sleeper: sleeper)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))
            await sleeper.waitForPark()
            let reads = rig.reader.requested.count

            rig.connection.push(Self.press())
            await rig.poster.waitForPosts(2)
            await sleeper.waitForParks(2)
            let afterPress = rig.reader.requested.count
            for _ in 1...3 {
                sleeper.advance()
                await sleeper.waitForPark()
            }
            rig.connection.push(.input(Fixtures.mouse(.up, .left, at: Self.middlePixel)))
            await rig.poster.waitForPosts(3)
            await sleeper.waitForParks(6)

            let follow: [Duration] = [.milliseconds(30), .milliseconds(70), .milliseconds(150)]
            #expect(afterPress == reads)
            #expect(rig.reader.requested.count == reads + 3)
            #expect(sleeper.recorded == [.seconds(1)] + follow + [.seconds(1), .milliseconds(30)])
            rig.connection.hangUp()
            await served
        }

        // ⌘O, Esc and Return open and close panels and sheets; apps act on
        // the key's down, so its up finds the change made.
        @Test("a posted key's up wakes the tracker")
        func keyUpWakesTracker() async throws {
            let sleeper = FakePollSleeper(.stepped)
            let rig = Rig([.show(Rig.pane)], then: .staysOpen, sleeper: sleeper)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))
            await sleeper.waitForPark()
            let reads = rig.reader.requested.count

            rig.connection.push(Self.keyDown(inWindow: 42))
            rig.connection.push(.input(Fixtures.keyUp(0)))
            await rig.poster.waitForPosts(2)
            await sleeper.waitForParks(2)

            #expect(rig.reader.requested.count == reads + 1)
            rig.connection.hangUp()
            await served
        }

        // The tracker applies the resize; the mapping follows the new
        // capture once its first frame is sent, which the terminal shows.
        @Test("a capture reconfigured for a resized pane moves the mapping with its first frame")
        func resizeMovesMapping() async throws {
            let sleeper = FakePollSleeper(.stepped)
            let size = PixelSize(width: 1000, height: 580)
            let resized = PaneSize(windowID: 42, pixelWidth: 1000, pixelHeight: 580)
            let rig = Rig([.show(Rig.pane)], then: .staysOpen, sleeper: sleeper)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))
            await sleeper.waitForPark()

            rig.connection.push(.resize(resized))
            try await rig.firstStart().stream.waitForApplies(1)
            sleeper.advance()
            await sleeper.waitForPark()
            let output = try Rig.config(size).outputSize
            try rig.firstStart().sink.deliver(AppSessionTests.Panel.frame(1, output))
            await rig.connection.waitForSent { Rig.sequences($0) == [1] }
            let center = Point(x: Double(output.width) / 2, y: Double(output.height) / 2)
            rig.connection.push(Self.press(at: center))
            await rig.poster.waitForPosts(2)

            #expect(
                rig.poster.posted.last
                    == Fixtures.postedMouse(.down, .left, at: Self.middle, clickCount: 1))
            rig.connection.hangUp()
            await served
        }

        // Injection is awaited in the session's read loop: the up isn't
        // even read while the down waits for the window's raise.
        @Test("a release waits for its press while the press waits for focus")
        func upWaitsForDown() async {
            let focus = FakeFocus(states: [.notFocused], raises: .held)
            let rig = Rig(
                [.show(Rig.pane), .input(Fixtures.keyDown(0, "a")), .input(Fixtures.keyUp(0))],
                then: .staysOpen, focus: focus)
            async let served: Void = rig.session.run()
            await focus.raiseGate.waitForArrivals(1)

            #expect(rig.poster.posted.isEmpty)
            #expect(rig.connection.receiveCount == 3)
            focus.raiseGate.release()
            await rig.poster.waitForPosts(2)

            #expect(
                rig.poster.posted == [
                    Fixtures.postedKey(.down, 0, "a"), Fixtures.postedKey(.up, 0),
                ])
            rig.connection.hangUp()
            await served
        }

        // MARK: - Dropping and refusing

        // Even while setup is unfinished: there is no share of it to stop.
        @Test(
            "input for a window that isn't shared is dropped without a reply",
            arguments: [Permission.granted, .denied])
        func otherWindowDropped(accessibility: Permission) async {
            let rig = Rig([.show(Rig.pane)], then: .staysOpen)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))

            rig.permissions.set(.accessibility, accessibility)
            rig.connection.push(Self.keyDown(inWindow: 7))
            rig.connection.hangUp()
            await served

            #expect(rig.poster.posted.isEmpty)
            #expect(rig.focus.calls.isEmpty)
            #expect(rig.connection.sent == [.hello(.current)])
            #expect(!rig.log.events.contains(.permissionMissing(.accessibility)))
        }

        @Test(
            "input before any show is dropped without a reply",
            arguments: [Permission.granted, .denied])
        func noShareDropped(accessibility: Permission) async {
            let rig = Rig([Self.keyDown(inWindow: 42)], accessibility: accessibility)

            await rig.session.run()

            #expect(rig.poster.posted.isEmpty)
            #expect(rig.connection.sent == [.hello(.current)])
            #expect(rig.log.events == [.started, .ended(.peerClosed)])
        }

        @Test("while remote viewing is off, input is refused once")
        func viewingOffRefusesInput() async {
            let rig = Rig([.show(Rig.pane)], then: .staysOpen)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))

            rig.settings.set(.disallowed)
            rig.connection.push(.input(Fixtures.keyDown(0, "a")))
            rig.connection.push(.input(Fixtures.keyDown(11, "b")))
            rig.connection.hangUp()
            await served

            #expect(
                rig.connection.sent == [
                    .hello(.current), .error(SessionReplies.remoteViewingOff.keyed(.window(42))),
                ])
            #expect(rig.poster.posted.isEmpty)
            #expect(
                rig.log.events == [
                    .started, .sharing(windowID: 42), .stoppedSharing(windowID: 42),
                    .ended(.peerClosed),
                ])
        }

        // Remote viewing off leaves the share; an unfinished setup stops it.
        @Test(
            "an input refusal that can't be sent ends the session as an I/O error",
            arguments: [
                (
                    RemoteViewing.disallowed, Permission.granted,
                    [SessionEvent.stoppedSharing(windowID: 42)]
                ),
                (
                    .allowed, .denied,
                    [.stoppedSharing(windowID: 42), .permissionMissing(.accessibility)]
                ),
            ]
        )
        func refusalSendFailureEnds(
            viewing: RemoteViewing, accessibility: Permission, ending: [SessionEvent]
        ) async {
            let script = Rig.opening([.show(Rig.pane)])
            let connection = FakeConnection(script, then: .staysOpen, sending: .failsAfter(1))
            let rig = Rig(connection: connection)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))

            rig.settings.set(viewing)
            rig.permissions.set(.accessibility, accessibility)
            rig.connection.push(.input(Fixtures.keyDown(0, "a")))
            await served

            #expect(rig.connection.sent == [.hello(.current)])
            #expect(rig.poster.posted.isEmpty)
            #expect(
                rig.log.events
                    == [.started, .sharing(windowID: 42)] + ending + [.ended(.ioError)])
        }

        // MARK: - Logs

        @Test("the log never holds keys, typed text or pointer positions")
        func neverLogsInput() async {
            let rig = Rig([
                .show(Rig.pane), .input(Fixtures.keyDown(nil, "hunter2")),
                .input(Fixtures.keyDown(4, "h")), .input(Fixtures.keyUp(4)), Self.press(),
                .input(Fixtures.mouse(.up, .left, at: Self.middlePixel)),
                .input(Fixtures.mouse(.scroll, .noButton, at: Self.middlePixel, scrollY: -3)),
            ])

            await rig.session.run()

            #expect(!rig.poster.posted.isEmpty)
            #expect(
                rig.log.events == [
                    .started, .sharing(windowID: 42), .stoppedSharing(windowID: 42),
                    .ended(.peerClosed),
                ])
        }
    }
}
