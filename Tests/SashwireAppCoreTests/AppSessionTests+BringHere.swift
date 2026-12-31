import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension AppSessionTests {
    // Showing a window that isn't on the Mac's screen: Notes' window 7, in
    // the Dock. It is brought here only once every check of the show has
    // passed, and only when the show says the person agreed. It is sent
    // back when the show fails after that, and once its share ends.
    @Suite("App session: bringing a window here", .timeLimit(.minutes(1)))
    struct BringHere {
        static let docked = Fixtures.window(
            id: 7, pid: 200, bundleID: "com.apple.Notes", appName: "Notes", title: "Groceries",
            place: .otherSpace)

        // Every show of window 7 here says the person agreed, except in
        // `unagreedShowRefused`.
        static let pane7 = PaneSize(
            windowID: 7, pixelWidth: 800, pixelHeight: 460, bringHere: .agreed)

        static let notBroughtHere = ErrorReply(
            code: .internal, message: "The window didn't come onto the Mac's screen.")

        @Test("showing a window in the Dock takes it out, then shares it")
        func dockedShown() async {
            let rig = Self.rig(then: .staysOpen)
            async let served: Void = rig.session.run()

            await rig.log.wait(for: .sharing(windowID: 7))

            // Staying open keeps the share, so no `.minimise(7)` can land
            // before these checks.
            #expect(rig.bringing.calls == [.unminimise(7)])
            #expect(rig.capture.started.map(\.windowID) == [7])
            #expect(
                await rig.shareLabels() == [
                    Share(
                        id: 0, appName: "Notes", windowTitle: "Groceries",
                        sshClient: .reported(nil), origin: .dock)
                ])
            rig.connection.hangUp()
            await served
        }

        // The spec's "Checks first".
        @Test(
            "a show refused by a check changes nothing at the Mac", arguments: RefusedShow.allCases)
        private func refusedCheckChangesNothing(show: RefusedShow) async {
            let rig =
                switch show {
                case .remoteViewingOff: Self.rig(remoteViewing: .disallowed)
                case .setupNotFinished: Self.rig(screenRecording: .denied)
                case .emptyPane:
                    Self.rig([.show(PaneSize(windowID: 7, pixelWidth: 0, pixelHeight: 460))])
                }

            await rig.session.run()

            #expect(rig.connection.sent.contains(.error(show.reply.keyed(.window(7)))))
            #expect(rig.bringing.calls == [])
            #expect(rig.places.minimisedReads == [])
        }

        // Review Focus 1. The spec's "Asking", enforced by the app.
        @Test(
            "a show of a window off screen without the person's agreement is refused and changes nothing"
        )
        func unagreedShowRefused() async {
            let rig = Self.rig([.show(PaneSize(windowID: 7, pixelWidth: 800, pixelHeight: 460))])

            await rig.session.run()

            let refusal = ErrorReply(
                code: .internal,
                message: "The window isn't on the Mac's screen. Pick it again to bring it here.")
            #expect(rig.connection.sent.contains(.error(refusal.keyed(.window(7)))))
            #expect(rig.bringing.calls == [])
            #expect(rig.capture.started.isEmpty)
            #expect(await rig.shareLabels() == [])
        }

        // Part 1 shows no window on another Space: it isn't listed, so a
        // show of it is refused as one of an unknown window, not asked
        // about.
        @Test("a show of a window on another Space is refused as not on screen and changes nothing")
        func otherSpaceRefused() async {
            let rig = Self.rig(
                [.show(PaneSize(windowID: 7, pixelWidth: 800, pixelHeight: 460))],
                places: FakePlaces())

            await rig.session.run()

            let noSuchWindow = ErrorReply(
                code: .noSuchWindow, message: "No window with id 7 is on screen.")
            #expect(rig.connection.sent.contains(.error(noSuchWindow.keyed(.window(7)))))
            #expect(rig.bringing.calls == [])
        }

        @Test("a window that doesn't come on screen is sent back and the show refused")
        func notComing() async {
            let rig = Self.rig(reader: [.window(nil)], sleeper: FakePollSleeper(.immediate))

            await rig.session.run()

            #expect(rig.connection.sent.contains(.error(Self.notBroughtHere.keyed(.window(7)))))
            #expect(rig.bringing.calls == [.unminimise(7), .minimise(7)])
            #expect(rig.capture.started.isEmpty)
        }

        @Test("a window brought here that can't be placed is sent back")
        func unplaceable() async {
            let rig = Self.rig(
                reader: [.window(WindowSnapshot(frame: Self.docked.frame, displays: []))])

            await rig.session.run()

            let noSuchWindow = ErrorReply(
                code: .noSuchWindow, message: "No window with id 7 is on screen.")
            #expect(rig.connection.sent.contains(.error(noSuchWindow.keyed(.window(7)))))
            #expect(rig.bringing.calls == [.unminimise(7), .minimise(7)])
        }

        @Test("a capture that can't start sends the window back")
        func captureFails() async {
            let rig = Self.rig(capture: FakeCapture(startFailure: .failed))

            await rig.session.run()

            #expect(rig.bringing.calls == [.unminimise(7), .minimise(7)])
        }

        // Quitting cancels the session while window 7 is waited for. That
        // wait doesn't watch for cancellation, as a sleep that was already
        // ending, so the window comes for a session that is ending: the
        // show still sends it back, and nothing is shared.
        @Test("a window that comes once the session was cancelled is sent back, and not shared")
        func comesAfterCancel() async {
            let wait = Gate(.held, onCancel: .keepsWaiting)
            let rig = Self.rig(
                then: .staysOpen, reader: [.window(nil), .window(Rig.start)],
                sleeper: FakePollSleeper(.held(wait)))
            let running = Task { await rig.session.run() }
            await wait.waitForArrivals(1)

            running.cancel()
            await rig.log.wait(for: .ended(.cancelled))
            wait.release()
            await running.value

            #expect(rig.bringing.calls == [.unminimise(7), .minimise(7)])
            #expect(rig.capture.started.map(\.stream.stopCount) == [1])
            #expect(await rig.shareLabels() == [])
        }

        @Test("ending the share puts its frame back, then sends it to the Dock")
        func frameThenDock() async {
            let resizer = FakeResizer(window: Fit.original)
            let seen = WaitableList<Rect?>()
            let bringing = FakeBringing(noting: { call in
                if call == .minimise(42) {
                    seen.append(resizer.frame)
                }
            })
            let show = PaneSize(
                windowID: 42, pixelWidth: Rig.pane.pixelWidth, pixelHeight: Rig.pane.pixelHeight,
                bringHere: .agreed)
            let rig = Rig(
                [.show(show)], then: .staysOpen,
                catalog: FakeCatalog([Fixtures.window(id: 42, place: .otherSpace)]),
                reader: Fit.following(resizer), resizer: resizer,
                places: FakePlaces(minimised: [42: .minimised]), bringing: bringing)
            async let served: Void = rig.session.run()
            await resizer.waitForSets(1)

            rig.connection.hangUp()
            await served

            #expect(bringing.calls == [.unminimise(42), .minimise(42)])
            #expect(seen.elements == [Fit.original])
        }

        @Test(
            "a window already on screen is shown as before, without agreement: nothing is brought or sent back"
        )
        func onScreenAsBefore() async {
            let rig = Rig([.show(Rig.pane)])

            await rig.session.run()

            #expect(rig.capture.started.map(\.windowID) == [42])
            #expect(rig.bringing.calls == [])
            #expect(rig.places.minimisedReads == [])
            #expect(rig.places.hiddenReads == [])
        }

        // Its app was chosen when the list was read, say, and isn't now.
        @Test("an agreed show of a window whose app isn't chosen is refused and changes nothing")
        func otherAppsWindowNotBrought() async {
            let rig = Self.rig()
            rig.permissions.choose([Fixtures.w42.bundleID])

            await rig.session.run()

            let refusal = SessionReplies.noSuchWindow(7).keyed(.window(7))
            #expect(rig.connection.sent.contains(.error(refusal)))
            #expect(rig.bringing.calls == [])
            #expect(rig.places.hiddenReads == [])
            #expect(rig.places.minimisedReads == [])
        }

        // A session whose CLI sends `messages`, then `ending`; window 7,
        // the catalog's only window, is in the Dock unless `places` says.
        static func rig(
            _ messages: [Message] = [.show(pane7)],
            then ending: FakeConnection.Ending = .hangsUp,
            reader: [FakeReader.Answer] = [.window(Rig.start)],
            capture: FakeCapture = FakeCapture(),
            screenRecording: Permission = .granted,
            remoteViewing: RemoteViewing = .allowed,
            sleeper: FakePollSleeper = FakePollSleeper(.never),
            places: FakePlaces = FakePlaces(minimised: [7: .minimised])
        ) -> Rig {
            Rig(
                messages, then: ending, catalog: FakeCatalog([docked]), reader: reader,
                capture: capture, screenRecording: screenRecording, remoteViewing: remoteViewing,
                sleeper: sleeper, places: places)
        }
    }
}

// A check of a show that fails before anything is read
// (`AppSessionTests.BringHere.refusedCheckChangesNothing`).
private enum RefusedShow: CaseIterable, Sendable {
    case remoteViewingOff
    case setupNotFinished
    case emptyPane

    // The show's refusal.
    var reply: ErrorReply {
        switch self {
        case .remoteViewingOff: SessionReplies.remoteViewingOff
        case .setupNotFinished: SessionReplies.setupNeeded
        case .emptyPane: SessionReplies.emptyPane
        }
    }
}
