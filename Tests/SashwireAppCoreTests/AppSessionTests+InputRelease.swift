import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension AppSessionTests {
    // What the window's input holds is released: when a refusal starts,
    // since the refused events can't release it, and whenever the share
    // stops. Uses `Input`'s points and presses. Input while setup is
    // unfinished stops the share: see AppSessionTests+Setup.swift.
    @Suite("App session: releasing input", .timeLimit(.minutes(1)))
    struct InputRelease {
        // MARK: - Refusing

        @Test("turning remote viewing off releases the key held in the window")
        func viewingOffReleasesHeld() async {
            let rig = Rig([.show(Rig.pane), .input(Fixtures.keyDown(0, "a"))], then: .staysOpen)
            async let served: Void = rig.session.run()
            await rig.poster.waitForPosts(1)

            rig.settings.set(.disallowed)
            rig.connection.push(.input(Fixtures.keyUp(0)))
            await rig.connection.waitForSent { $0.count == 2 }

            #expect(
                rig.poster.posted == [
                    Fixtures.postedKey(.down, 0, "a"), Fixtures.postedKey(.up, 0),
                ])
            #expect(
                rig.connection.sent == [
                    .hello(.current), .error(SessionReplies.remoteViewingOff.keyed(.window(42))),
                ])
            rig.connection.hangUp()
            await served
        }

        // The refused up can't leave the key held: the next down is a new
        // press, so it waits for focus and isn't an autorepeat.
        @Test("a key held when remote viewing goes off is released; its next down checks focus")
        func reallowedKeyChecksFocus() async {
            let rig = Rig([.show(Rig.pane), .input(Fixtures.keyDown(0, "a"))], then: .staysOpen)
            async let served: Void = rig.session.run()
            await rig.poster.waitForPosts(1)

            rig.settings.set(.disallowed)
            rig.connection.push(.input(Fixtures.keyUp(0)))
            await rig.connection.waitForSent { $0.count == 2 }
            rig.settings.set(.allowed)
            rig.connection.push(.input(Fixtures.keyDown(0, "a")))
            await rig.poster.waitForPosts(3)

            #expect(
                rig.poster.posted == [
                    Fixtures.postedKey(.down, 0, "a"), Fixtures.postedKey(.up, 0),
                    Fixtures.postedKey(.down, 0, "a"),
                ])
            #expect(rig.focus.calls == [.state, .state])
            rig.connection.hangUp()
            await served
        }

        @Test("a button held when remote viewing goes off is released; the next click goes down")
        func reallowedButtonClicks() async {
            let rig = Rig([.show(Rig.pane), Input.press()], then: .staysOpen)
            async let served: Void = rig.session.run()
            await rig.poster.waitForPosts(2)

            rig.settings.set(.disallowed)
            rig.connection.push(.input(Fixtures.mouse(.up, .left, at: Input.middlePixel)))
            await rig.connection.waitForSent { $0.count == 2 }
            rig.settings.set(.allowed)
            rig.connection.push(Input.press())
            await rig.poster.waitForPosts(4)

            #expect(
                rig.poster.posted == [
                    Fixtures.postedMove(to: Input.middle),
                    Fixtures.postedMouse(.down, .left, at: Input.middle, clickCount: 1),
                    Fixtures.postedMouse(.up, .left, at: Input.middle, clickCount: 1),
                    Fixtures.postedMouse(.down, .left, at: Input.middle, clickCount: 2),
                ])
            #expect(rig.focus.calls == [.state, .state])
            rig.connection.hangUp()
            await served
        }

        // MARK: - Stopping

        @Test("hiding the window releases the key held in it")
        func hideReleasesInput() async throws {
            let rig = Rig(
                [.show(Rig.pane), .input(Fixtures.keyDown(0, "a")), .hide(windowID: 42)],
                then: .staysOpen)
            async let served: Void = rig.session.run()

            await rig.log.wait(for: .stoppedSharing(windowID: 42))

            #expect(
                rig.poster.posted == [
                    Fixtures.postedKey(.down, 0, "a"), Fixtures.postedKey(.up, 0),
                ])
            rig.connection.hangUp()
            await served
            #expect(try rig.firstStart().stream.stopCount == 1)
        }

        // The first share goes on, so its key stays held until the session
        // ends.
        @Test("showing another window leaves the key held in the first held")
        func switchKeepsHeld() async {
            let notes = Fixtures.window(
                id: 43, pid: 200, bundleID: "com.apple.Notes", appName: "Notes", title: "Groceries")
            let second = PaneSize(windowID: 43, pixelWidth: 800, pixelHeight: 460)
            let rig = Rig(
                [.show(Rig.pane), .input(Fixtures.keyDown(0, "a")), .show(second)],
                then: .staysOpen, catalog: FakeCatalog([Fixtures.w42, notes]))
            async let served: Void = rig.session.run()

            await rig.log.wait(for: .sharing(windowID: 43))
            let atSecond = rig.poster.posted
            rig.connection.hangUp()
            await served

            #expect(atSecond == [Fixtures.postedKey(.down, 0, "a")])
            #expect(
                rig.poster.posted == [
                    Fixtures.postedKey(.down, 0, "a"), Fixtures.postedKey(.up, 0),
                ])
        }

        @Test("a window that closes releases the key held in it, once")
        func captureEndReleasesInput() async throws {
            let rig = Rig([.show(Rig.pane), .input(Fixtures.keyDown(0, "a"))], then: .staysOpen)
            async let served: Void = rig.session.run()
            await rig.poster.waitForPosts(1)

            try rig.firstStart().sink.end(.windowClosed)
            await rig.log.wait(for: .stoppedSharing(windowID: 42))
            let released = rig.poster.posted
            rig.connection.hangUp()
            await served

            let held = [Fixtures.postedKey(.down, 0, "a"), Fixtures.postedKey(.up, 0)]
            #expect(released == held)
            #expect(rig.poster.posted == held)
        }

        @Test("the CLI hanging up releases the key held in the window")
        func sessionEndReleasesInput() async {
            let rig = Rig([.show(Rig.pane), .input(Fixtures.keyDown(0, "a"))])

            await rig.session.run()

            #expect(
                rig.poster.posted == [
                    Fixtures.postedKey(.down, 0, "a"), Fixtures.postedKey(.up, 0),
                ])
        }
    }
}
