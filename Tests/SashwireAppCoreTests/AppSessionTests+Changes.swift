import SashwireAppCore
import SashwireCore
import SashwireTestSupport
import Testing

extension AppSessionTests {
    // A running share: replaced by another show, resized and hidden.
    @Suite("App session: replace, resize and hide", .timeLimit(.minutes(1)))
    struct Changes {
        @Test("a second show stops the first share and starts the new one")
        func secondShowReplacesFirst() async throws {
            let notes = Fixtures.window(
                id: 43, pid: 200, bundleID: "com.apple.Notes", appName: "Notes", title: "Groceries")
            let second = PaneSize(windowID: 43, pixelWidth: 800, pixelHeight: 460)
            let rig = Rig(
                [.clientInfo(Rig.client), .show(Rig.pane), .show(second)], then: .staysOpen,
                catalog: FakeCatalog([Fixtures.w42, notes]))
            async let served: Void = rig.session.run()

            await rig.log.wait(for: .sharing(windowID: 43))

            let streams = rig.capture.started.map(\.stream)
            #expect(rig.capture.started.map(\.windowID) == [42, 43])
            #expect(streams.map(\.stopCount) == [1, 0])
            let share = Share(
                id: 0, appName: "Notes", windowTitle: "Groceries", sshClient: .reported("10.0.0.12")
            )
            #expect(await rig.shareLabels() == [share])
            #expect(
                rig.log.events == [
                    .started, .sharing(windowID: 42), .stoppedSharing(windowID: 42),
                    .sharing(windowID: 43),
                ])
            rig.connection.hangUp()
            await served
            #expect(streams.map(\.stopCount) == [1, 1])
        }

        @Test("a resized pane reconfigures the capture for it")
        func resizeReconfigures() async throws {
            let resized = PaneSize(windowID: 42, pixelWidth: 1000, pixelHeight: 580)
            let rig = Rig([.show(Rig.pane), .resize(resized)], then: .staysOpen)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))
            let stream = try rig.firstStart().stream

            await stream.waitForApplies(1)

            #expect(stream.applied == [try Rig.config(PixelSize(width: 1000, height: 580))])
            rig.connection.hangUp()
            await served
        }

        // One copy of the capture's configuration: the tracker applies the
        // resize, so its next poll finds nothing to change.
        @Test("a resize is applied once; the next poll doesn't apply it again")
        func resizeAppliedOnce() async throws {
            let sleeper = FakePollSleeper(.stepped)
            let resized = PaneSize(windowID: 42, pixelWidth: 1000, pixelHeight: 580)
            let rig = Rig([.show(Rig.pane)], then: .staysOpen, sleeper: sleeper)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))
            await sleeper.waitForPark()
            let stream = try rig.firstStart().stream

            rig.connection.push(.resize(resized))
            await stream.waitForApplies(1)
            sleeper.advance()
            await sleeper.waitForPark()

            #expect(stream.applied == [try Rig.config(PixelSize(width: 1000, height: 580))])
            rig.connection.hangUp()
            await served
        }

        @Test(
            "a resize that changes nothing, or is for another window, is ignored",
            arguments: [
                PaneSize(windowID: 42, pixelWidth: 800, pixelHeight: 460),
                PaneSize(windowID: 99, pixelWidth: 1000, pixelHeight: 580),
            ]
        )
        func resizeIgnored(pane: PaneSize) async throws {
            let rig = Rig([.show(Rig.pane), .resize(pane), .listRequest(1)], then: .staysOpen)
            async let served: Void = rig.session.run()

            await rig.connection.waitForSent { $0.count == 2 }

            #expect(try rig.firstStart().stream.applied.isEmpty)
            let apps = CatalogFilter.apps(
                from: [Fixtures.w42], excludingBundleID: Fixtures.ownBundleID)
            #expect(rig.connection.sent == [.hello(.current), .listReply(1, apps)])
            rig.connection.hangUp()
            await served
        }

        @Test("a resize without a share is ignored")
        func resizeWithoutShare() async {
            let resized = PaneSize(windowID: 42, pixelWidth: 1000, pixelHeight: 580)
            let rig = Rig([.resize(resized), .listRequest(1)])

            await rig.session.run()

            let apps = CatalogFilter.apps(
                from: [Fixtures.w42], excludingBundleID: Fixtures.ownBundleID)
            #expect(rig.connection.sent == [.hello(.current), .listReply(1, apps)])
            #expect(rig.capture.started.isEmpty)
        }

        @Test("a resize to a pane with no pixels is refused and the capture keeps its size")
        func resizeZeroPane() async throws {
            let empty = PaneSize(windowID: 42, pixelWidth: 1000, pixelHeight: 0)
            let rig = Rig([.show(Rig.pane), .resize(empty)], then: .staysOpen)
            async let served: Void = rig.session.run()

            await rig.connection.waitForSent {
                $0.contains(.error(Show.emptyPane.keyed(.window(42))))
            }

            let stream = try rig.firstStart().stream
            #expect(stream.applied.isEmpty)
            #expect(stream.stopCount == 0)
            #expect(await rig.registry.current().count == 1)
            rig.connection.hangUp()
            await served
        }

        @Test(
            "a resize that finds the window gone or moved ends the share",
            arguments: [
                (FakeReader.Answer.window(nil), AppSessionTests.Ending.windowClosed),
                (
                    .window(
                        WindowSnapshot(
                            frame: Fixtures.rect(1500, 100, 1440, 900),
                            displays: [Fixtures.main, Fixtures.right])),
                    AppSessionTests.Ending.leftDisplay
                ),
                (.failure(.failed), AppSessionTests.Ending.captureStopped),
            ]
        )
        func resizeEndsShare(answer: FakeReader.Answer, reply: ErrorReply) async throws {
            let resized = PaneSize(windowID: 42, pixelWidth: 1000, pixelHeight: 580)
            let rig = Rig(
                [.show(Rig.pane), .resize(resized)], then: .staysOpen,
                reader: [.window(Rig.start), answer])
            async let served: Void = rig.session.run()

            await rig.connection.waitForSent { $0.contains(.error(reply.keyed(.window(42)))) }

            #expect(try rig.firstStart().stream.applied.isEmpty)
            #expect(await rig.registry.current().isEmpty)
            rig.connection.hangUp()
            await served
        }

        @Test("a configuration that can't be applied ends the share")
        func applyFailureEndsShare() async throws {
            let resized = PaneSize(windowID: 42, pixelWidth: 1000, pixelHeight: 580)
            let rig = Rig(
                [.show(Rig.pane), .resize(resized)], then: .staysOpen,
                capture: FakeCapture(applyFailure: .failed))
            async let served: Void = rig.session.run()

            await rig.connection.waitForSent {
                $0.contains(.error(AppSessionTests.Ending.captureStopped.keyed(.window(42))))
            }

            #expect(try rig.firstStart().stream.stopCount == 1)
            #expect(await rig.registry.current().isEmpty)
            rig.connection.hangUp()
            await served
        }

        @Test("hide stops the share without a reply")
        func hideStops() async throws {
            let rig = Rig([.show(Rig.pane), .hide(windowID: 42)], then: .staysOpen)
            async let served: Void = rig.session.run()

            await rig.log.wait(for: .stoppedSharing(windowID: 42))

            #expect(try rig.firstStart().stream.stopCount == 1)
            #expect(await rig.registry.current().isEmpty)
            rig.connection.hangUp()
            await served
            #expect(try rig.firstStart().stream.stopCount == 1)
            #expect(rig.connection.sent == [.hello(.current)])
        }

        @Test("hide of a window that isn't shared is ignored")
        func hideOtherWindowIgnored() async throws {
            let rig = Rig(
                [.show(Rig.pane), .hide(windowID: 99), .listRequest(1)], then: .staysOpen)
            async let served: Void = rig.session.run()

            await rig.connection.waitForSent { $0.count == 2 }

            #expect(try rig.firstStart().stream.stopCount == 0)
            #expect(await rig.registry.current().count == 1)
            rig.connection.hangUp()
            await served
        }

        @Test("frames still waiting when the share stops are dropped")
        func waitingFramesDroppedAtStop() async throws {
            let connection = FakeConnection(
                Rig.opening([.show(Rig.pane)]), then: .staysOpen, frames: .held)
            let rig = Rig(connection: connection)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))
            let sink = try rig.firstStart().sink

            sink.deliver(Rig.frame(1))
            await connection.waitForAttempted { $0.contains(.frame(Rig.frame(1))) }
            sink.deliver(Rig.frame(2))
            connection.push(.hide(windowID: 42))
            await rig.log.wait(for: .stoppedSharing(windowID: 42))
            connection.hangUp()
            await served

            #expect(Rig.sequences(connection.attempted) == [1])
        }

        @Test("a capture that ends after its share stopped sends nothing")
        func endAfterStopIsSilent() async throws {
            let connection = FakeConnection(
                Rig.opening([.show(Rig.pane)]), then: .staysOpen, frames: .held)
            let rig = Rig(connection: connection)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))
            let sink = try rig.firstStart().sink

            sink.deliver(Rig.frame(1))
            await connection.waitForAttempted { $0.contains(.frame(Rig.frame(1))) }
            sink.end(.windowClosed)
            connection.push(.hide(windowID: 42))
            await rig.log.wait(for: .stoppedSharing(windowID: 42))
            connection.hangUp()
            await served

            #expect(
                !connection.attempted.contains(
                    .error(AppSessionTests.Ending.windowClosed.keyed(.window(42)))))
            #expect(rig.log.events.filter { $0 == .stoppedSharing(windowID: 42) }.count == 1)
            #expect(try rig.firstStart().stream.stopCount == 1)
        }

        @Test("a window that moves on the Mac is captured where it is now")
        func trackerFollowsWindow() async throws {
            let moved = WindowSnapshot(
                frame: Fixtures.rect(200, 100, 1440, 900), displays: [Fixtures.main])
            let rig = Rig(
                [.show(Rig.pane)], then: .staysOpen, reader: [.window(Rig.start), .window(moved)],
                sleeper: FakePollSleeper(.immediate, limit: 1))
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))
            let stream = try rig.firstStart().stream

            await stream.waitForApplies(1)

            let expected = try #require(
                CaptureGeometry.configuration(
                    window: moved.frame, displays: [Fixtures.main],
                    pane: PixelSize(width: 800, height: 460)))
            #expect(stream.applied == [expected])
            rig.connection.hangUp()
            await served
        }
    }
}
