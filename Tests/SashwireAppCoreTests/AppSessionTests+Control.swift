import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension AppSessionTests {
    // Input while macOS lets Sashwire control only the apps the person
    // chose: window 42's app gets it if it is one of them, checked at each
    // event, and is view-only otherwise.
    @Suite("App session: chosen apps", .timeLimit(.minutes(1)))
    struct Control {
        private static let viewOnly = Message.error(
            SessionReplies.viewOnly(Fixtures.w42.appName).keyed(.window(42)))

        @Test("an app that isn't allowed is shown, and its input refused once")
        func otherAppViewOnly() async {
            let rig = Rig([.show(Rig.pane)], then: .staysOpen)
            rig.permissions.choose(["com.example.other"])
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))

            rig.connection.push(.input(Fixtures.keyDown(0, "a")))
            rig.connection.push(.input(Fixtures.keyDown(11, "b")))
            rig.connection.hangUp()
            await served

            #expect(rig.connection.sent == [.hello(.current), Self.viewOnly])
            #expect(rig.poster.posted.isEmpty)
            #expect(
                rig.log.events == [
                    .started, .sharing(windowID: 42), .stoppedSharing(windowID: 42),
                    .ended(.peerClosed),
                ])
        }

        @Test(
            "the list says whether each app takes input",
            arguments: [Permission.granted, .denied])
        func listSays(control: Permission) async {
            let rig = Rig([.listRequest(1)], then: .staysOpen)
            rig.permissions.choose(control == .granted ? [Fixtures.w42.bundleID] : [])

            await rig.serve(untilSent: 2)

            let apps = CatalogFilter.apps(
                from: [Fixtures.w42], excludingBundleID: Fixtures.ownBundleID)
            let safari = AppEntry(
                pid: apps[0].pid, bundleID: apps[0].bundleID, name: apps[0].name,
                windows: apps[0].windows, control: control)
            #expect(rig.connection.sent == [.hello(.current), .listReply(1, [safari])])
        }

        @Test("a chosen app takes input")
        func chosenAppTakesInput() async {
            let rig = Rig([
                .show(Rig.pane), .input(Fixtures.keyDown(0, "a")), .input(Fixtures.keyUp(0)),
            ])
            rig.permissions.choose([Fixtures.w42.bundleID])

            await rig.session.run()

            #expect(
                rig.poster.posted == [
                    Fixtures.postedKey(.down, 0, "a"), Fixtures.postedKey(.up, 0),
                ])
            #expect(rig.connection.sent == [.hello(.current)])
        }

        @Test("input for a chosen app's Open panel is refused once, saying why")
        func panelRefused() async {
            let panel = PanelMatch(kind: .panel, frames: [Fixtures.w42.frame])
            let rig = Rig(
                [
                    .show(Rig.pane), .input(Fixtures.keyDown(0, "a")),
                    .input(Fixtures.keyDown(11, "b")),
                ], focus: FakeFocus(states: [], match: panel))
            rig.permissions.choose([Fixtures.w42.bundleID])

            await rig.session.run()

            let refusal = Message.error(SessionReplies.panelViewOnly.keyed(.window(42)))
            #expect(rig.connection.sent == [.hello(.current), refusal])
            #expect(rig.poster.posted.isEmpty)
        }

        @Test("an app allowed during the share takes input from then on")
        func allowedMeanwhile() async {
            let rig = Rig([.show(Rig.pane)], then: .staysOpen)
            rig.permissions.choose([])
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))
            rig.connection.push(.input(Fixtures.keyDown(0, "a")))
            await rig.connection.waitForSent { $0.count == 2 }

            rig.permissions.choose([Fixtures.w42.bundleID])
            rig.connection.push(.input(Fixtures.keyDown(11, "b")))
            await rig.poster.waitForPosts(1)
            rig.connection.hangUp()
            await served

            #expect(rig.connection.sent == [.hello(.current), Self.viewOnly])
            #expect(rig.poster.posted.first == Fixtures.postedKey(.down, 11, "b"))
        }
    }
}
