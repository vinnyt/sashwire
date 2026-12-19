import SashwireAppCore
import SashwireCore
import SashwireTestSupport
import Testing

extension AppSessionTests {
    // How shares and sessions end: every exit path stops capture, removes
    // the share and closes the connection once.
    @Suite("App session: ending", .timeLimit(.minutes(1)))
    struct Ending {
        static let windowClosed = ErrorReply(code: .noSuchWindow, message: "The window was closed.")

        static let leftDisplay = ErrorReply(
            code: .internal, message: "The window moved to another display.")

        static let leftScreen = ErrorReply(
            code: .internal, message: "The window went to the Dock or another Space.")

        static let captureStopped = ErrorReply(
            code: .internal, message: "Capture stopped unexpectedly.")

        // MARK: - Capture ending on its own

        @Test(
            "a capture that ends tells the CLI why, ends the share and the session goes on",
            arguments: [
                (CaptureEnd.windowClosed, windowClosed),
                (.leftDisplay, leftDisplay),
                (.leftScreen, leftScreen),
                (.failed, captureStopped),
            ]
        )
        func captureEndEndsShare(end: CaptureEnd, reply: ErrorReply) async throws {
            let rig = Rig([.show(Rig.pane)], then: .staysOpen)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))

            try rig.firstStart().sink.end(end)
            await rig.connection.waitForSent { $0.contains(.error(reply.keyed(.window(42)))) }

            #expect(try rig.firstStart().stream.stopCount == 1)
            #expect(await rig.registry.current().isEmpty)
            #expect(rig.log.events.last == .stoppedSharing(windowID: 42))
            rig.connection.push(.listRequest(1))
            await rig.connection.waitForSent { $0.count == 3 }
            rig.connection.hangUp()
            await served
            #expect(try rig.firstStart().stream.stopCount == 1)
            #expect(rig.connection.closeCount == 1)
        }

        @Test("the window was closed: the share ends with that reply")
        func windowClosedEndsShare() async throws {
            let rig = Rig([.show(Rig.pane)], then: .staysOpen)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))

            try rig.firstStart().sink.end(.windowClosed)
            await rig.connection.waitForSent {
                $0.contains(.error(Self.windowClosed.keyed(.window(42))))
            }

            #expect(await rig.registry.current().isEmpty)
            rig.connection.hangUp()
            await served
        }

        @Test("a frame delivered after capture ended is never sent after the error")
        func endThenDeliverStillEnds() async throws {
            let rig = Rig([.show(Rig.pane)], then: .staysOpen)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))
            let sink = try rig.firstStart().sink

            sink.end(.windowClosed)
            sink.deliver(Rig.frame(1))
            await rig.connection.waitForSent {
                $0.contains(.error(Self.windowClosed.keyed(.window(42))))
            }
            rig.connection.hangUp()
            await served

            #expect(
                rig.connection.sent == [
                    .hello(.current), .error(Self.windowClosed.keyed(.window(42))),
                ])
            #expect(await rig.registry.current().isEmpty)
        }

        @Test("a window closed on the Mac ends the share at the next poll")
        func trackerEndsClosedWindow() async throws {
            let rig = Rig(
                [.show(Rig.pane)], then: .staysOpen, reader: [.window(Rig.start), .window(nil)],
                sleeper: FakePollSleeper(.immediate, limit: 1))
            async let served: Void = rig.session.run()

            await rig.connection.waitForSent {
                $0.contains(.error(Self.windowClosed.keyed(.window(42))))
            }

            #expect(await rig.registry.current().isEmpty)
            #expect(try rig.firstStart().stream.stopCount == 1)
            rig.connection.hangUp()
            await served
        }

        @Test("a shared window that goes to the Dock ends its share as gone away, not closed")
        func trackerEndsAwayWindow() async throws {
            let rig = Rig(
                [.show(Rig.pane)], then: .staysOpen,
                catalog: FakeCatalog(sequence: [
                    [Fixtures.w42], [Fixtures.window(id: 42, place: .otherSpace)],
                ]),
                reader: [.window(Rig.start), .window(nil)],
                sleeper: FakePollSleeper(.immediate))
            async let served: Void = rig.session.run()

            await rig.connection.waitForSent {
                $0.contains(.error(Self.leftScreen.keyed(.window(42))))
            }

            #expect(try rig.firstStart().stream.stopCount == 1)
            rig.connection.hangUp()
            await served
        }

        @Test("an error reply that can't be sent ends the session as an I/O error")
        func endReplySendFailure() async throws {
            let connection = FakeConnection(
                Rig.opening([.show(Rig.pane)]), then: .staysOpen, sending: .failsAfter(1))
            let rig = Rig(connection: connection)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))

            try rig.firstStart().sink.end(.failed)
            await served

            #expect(rig.log.events.last == .ended(.ioError))
            #expect(rig.connection.closeCount == 1)
            #expect(try rig.firstStart().stream.stopCount == 1)
        }

        // MARK: - The session ending

        @Test("the CLI disconnecting stops capture and removes the share")
        func disconnectStopsCapture() async throws {
            let rig = Rig([.show(Rig.pane)], then: .staysOpen)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))

            rig.connection.hangUp()
            await served

            #expect(try rig.firstStart().stream.stopCount == 1)
            #expect(await rig.registry.current().isEmpty)
            #expect(rig.connection.closeCount == 1)
            #expect(
                rig.log.events == [
                    .started, .sharing(windowID: 42), .stoppedSharing(windowID: 42),
                    .ended(.peerClosed),
                ])
        }

        @Test("a protocol error while sharing stops capture and closes once")
        func protocolErrorStopsCapture() async throws {
            let rig = Rig([
                .show(Rig.pane),
                .status(
                    Status(
                        remoteViewing: .allowed, screenRecording: .granted, accessibility: .granted)
                ),
            ])

            await rig.session.run()

            #expect(try rig.firstStart().stream.stopCount == 1)
            #expect(await rig.registry.current().isEmpty)
            #expect(rig.connection.closeCount == 1)
            #expect(rig.log.events.last == .ended(.protocolError))
        }

        @Test("a frame that can't be sent ends that session only")
        func sendFailureEndsOnlyThatSession() async throws {
            let registry = ShareRegistry { _ in }
            let script = Rig.opening([.show(Rig.pane)])
            let failing = Rig(
                connection: FakeConnection(script, then: .staysOpen, sending: .failsFrames),
                registry: registry)
            let healthy = Rig([.show(Rig.pane)], then: .staysOpen, registry: registry)
            async let first: Void = failing.session.run()
            async let second: Void = healthy.session.run()
            await failing.log.wait(for: .sharing(windowID: 42))
            await healthy.log.wait(for: .sharing(windowID: 42))

            try failing.firstStart().sink.deliver(Rig.frame(1))
            await first

            #expect(failing.log.events.last == .ended(.ioError))
            #expect(failing.connection.closeCount == 1)
            #expect(try failing.firstStart().stream.stopCount == 1)
            #expect(await registry.current().count == 1)
            #expect(try healthy.firstStart().stream.stopCount == 0)
            healthy.connection.push(.listRequest(1))
            await healthy.connection.waitForSent { $0.count == 2 }
            healthy.connection.hangUp()
            await second
        }

        @Test(
            "cancelling the session stops capture and closes the connection once",
            arguments: [FakeConnection.Waiting.cancellable, .ignoresCancellation]
        )
        func cancellationTearsDown(waiting: FakeConnection.Waiting) async throws {
            let connection = FakeConnection(
                Rig.opening([.show(Rig.pane)]), then: .staysOpen, waiting: waiting)
            let rig = Rig(connection: connection)
            let running = Task { await rig.session.run() }
            await rig.log.wait(for: .sharing(windowID: 42))

            running.cancel()
            await connection.waitForClose()
            // Frees a read the session failed to end, so a regression fails
            // here rather than hanging.
            connection.hangUp()
            await running.value

            #expect(try rig.firstStart().stream.stopCount == 1)
            #expect(await rig.registry.current().isEmpty)
            #expect(connection.closeCount == 1)
            #expect(
                rig.log.events == [
                    .started, .sharing(windowID: 42), .stoppedSharing(windowID: 42),
                    .ended(.cancelled),
                ])
        }

        // A blocked socket write doesn't watch for cancellation; only
        // closing the connection ends it, so the teardown must close before
        // it waits for the share's tasks.
        @Test("cancelling the session ends a frame send that ignores cancellation")
        func cancelEndsBlockedSend() async throws {
            let connection = FakeConnection(
                Rig.opening([.show(Rig.pane)]), then: .staysOpen, waiting: .ignoresCancellation,
                frames: .held, heldFrames: .keepsWaiting)
            let rig = Rig(connection: connection)
            let running = Task { await rig.session.run() }
            await rig.log.wait(for: .sharing(windowID: 42))
            try rig.firstStart().sink.deliver(Rig.frame(1))
            await connection.waitForAttempted { $0.contains(.frame(Rig.frame(1))) }

            running.cancel()
            await running.value

            #expect(connection.closeCount == 1)
            #expect(connection.sent == [.hello(.current)])
            #expect(try rig.firstStart().stream.stopCount == 1)
            #expect(rig.log.events.last == .ended(.cancelled))
        }

        // The capture starts only after the teardown: it is stopped without
        // ever being listed or logged as shared.
        @Test("a capture that starts after the session was cancelled is stopped, never listed")
        func cancelDuringStart() async throws {
            let capture = FakeCapture(starts: .held)
            let changes = WaitableList<[Share]>()
            let rig = Rig(
                [.show(Rig.pane)], then: .staysOpen, capture: capture,
                registry: ShareRegistry { changes.append($0) })
            let running = Task { await rig.session.run() }
            await capture.waitForStartRequests(1)

            running.cancel()
            await rig.connection.waitForClose()
            capture.releaseStarts()
            await running.value

            #expect(try rig.firstStart().stream.stopCount == 1)
            #expect(changes.elements.isEmpty)
            #expect(rig.connection.closeCount == 1)
            #expect(rig.log.events == [.started, .ended(.cancelled)])
        }

        @Test("a capture ending as the CLI hangs up is stopped once and closed once")
        func endAndHangUpTogether() async throws {
            let rig = Rig([.show(Rig.pane)], then: .staysOpen)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))

            try rig.firstStart().sink.end(.failed)
            rig.connection.hangUp()
            await served

            #expect(try rig.firstStart().stream.stopCount == 1)
            #expect(await rig.registry.current().isEmpty)
            #expect(rig.connection.closeCount == 1)
            #expect(rig.log.events.filter { $0 == .stoppedSharing(windowID: 42) }.count == 1)
        }

        @Test("a frame failing to send as the CLI hangs up is stopped once and closed once")
        func sendFailureAndHangUpTogether() async throws {
            let connection = FakeConnection(
                Rig.opening([.show(Rig.pane)]), then: .staysOpen, sending: .failsFrames)
            let rig = Rig(connection: connection)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))

            try rig.firstStart().sink.deliver(Rig.frame(1))
            connection.hangUp()
            await served

            #expect(try rig.firstStart().stream.stopCount == 1)
            #expect(await rig.registry.current().isEmpty)
            #expect(connection.closeCount == 1)
            #expect(rig.log.events.filter { $0 == .stoppedSharing(windowID: 42) }.count == 1)
        }
    }
}

extension AppSessionTests.Ending {
    // The list leaves out an untitled window off screen, but it is still
    // there: only the window's own checks decide that it went away.
    @Test("a shared untitled window that goes to the Dock ends as gone away, not closed")
    func trackerEndsAwayUntitled() async {
        let untitled = AppCoreFixtures.window(id: 42, title: nil)
        let rig = SessionRig(
            [.show(SessionRig.pane)], then: .staysOpen,
            catalog: FakeCatalog(sequence: [
                [untitled], [AppCoreFixtures.window(id: 42, title: nil, place: .dock)],
            ]),
            reader: [.window(SessionRig.start), .window(nil)],
            sleeper: FakePollSleeper(.immediate))
        async let served: Void = rig.session.run()

        await rig.connection.waitForSent { $0.count == 2 }

        #expect(rig.connection.sent.last == .error(Self.leftScreen.keyed(.window(42))))
        rig.connection.hangUp()
        await served
    }
}
