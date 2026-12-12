import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension AppSessionTests {
    // Listing the installed apps and launching one: the refusals, the wait
    // for the app's first window, and what ends that wait.
    @Suite("App session: launching", .timeLimit(.minutes(1)))
    struct Launch {
        // Notes, as the CLI asks for it.
        static let notes = LaunchTarget(
            bundleID: "com.apple.Notes", folder: .system, fileName: "Notes.app")

        // Notes' first window, on screen once Notes runs as process 77.
        static let notesWindow = Fixtures.window(
            id: 7, pid: 77, bundleID: "com.apple.Notes", appName: "Notes", title: "Shopping")

        // How the window list gives Notes once that window is open.
        static let notesEntry = AppEntry(
            pid: 77, bundleID: "com.apple.Notes", name: "Notes",
            windows: [WindowEntry(id: 7, title: "Shopping", width: 1440, height: 900)])

        // A bundle in /Applications.
        static func bundle(_ fileName: String, id: String, name: String) -> ScannedBundle {
            ScannedBundle(
                folder: .applications, fileName: fileName,
                url: URL(fileURLWithPath: "/Applications/" + fileName), bundleID: id,
                displayName: name, bundleName: nil)
        }

        // Runs `rig`'s session until `count` messages were sent, then hangs
        // up and waits for everything the session started to stop.
        static func serve(_ rig: Rig, untilSent count: Int) async {
            async let served: Void = rig.session.run()
            await rig.connection.waitForSent { $0.count == count }
            rig.connection.hangUp()
            await served
        }

        // A sleeper whose sleeps go as `mode` says, except the open's limit,
        // which ends only when the launch stops waiting for the open: the
        // window checks are then all it steps or counts.
        static func sleeper(_ mode: FakePollSleeper.Mode) -> FakePollSleeper {
            FakePollSleeper(mode, holding: LaunchRunner.openLimit)
        }

        // The error reply `message` is, if it is one.
        static func errorReply(in message: Message?) -> ErrorReply? {
            guard case .error(let reply) = message else {
                return nil
            }

            return reply
        }

        // MARK: - Listing

        @Test("appsRequest is answered with the installed apps in order")
        func appsAnswered() async {
            let bundles = [
                Fixtures.notesBundle,
                Self.bundle("Calculator.app", id: "com.apple.calculator", name: "Calculator"),
                Self.bundle("Sashwire.app", id: Fixtures.ownBundleID, name: "Sashwire"),
            ]
            let rig = Rig([.appsRequest(1)], scanner: FakeAppScanner(bundles))

            await rig.session.run()

            let apps = InstalledAppList.apps(from: bundles, excludingBundleID: Fixtures.ownBundleID)
            #expect(apps.count == 2)
            #expect(rig.connection.sent == [.hello(.current), .appsReply(1, apps)])
        }

        // MARK: - Launching

        @Test("launch opens the scanned URL and replies with the app's entry")
        func launchReplies() async {
            let rig = Rig(
                [.launch(9, Self.notes)], then: .staysOpen,
                catalog: FakeCatalog([Fixtures.w42, Self.notesWindow]),
                scanner: FakeAppScanner([Fixtures.notesBundle]),
                launcher: FakeLauncher(.started(pid: 77)))

            await Self.serve(rig, untilSent: 2)

            #expect(rig.connection.sent == [.hello(.current), .launchReply(9, Self.notesEntry)])
            #expect(rig.launcher.opened == [Fixtures.notesBundle.url])
            #expect(rig.scanner.callCount == 1)
        }

        @Test("a launch for a bundle not in the scan is noSuchApp, and nothing opens")
        func unknownBundle() async {
            let safari = LaunchTarget(
                bundleID: "com.apple.Safari", folder: .applications, fileName: "Safari.app")
            let rig = Rig(
                [.launch(1, safari)], then: .staysOpen,
                scanner: FakeAppScanner([Fixtures.notesBundle]),
                launcher: FakeLauncher(.started(pid: 77)))

            await Self.serve(rig, untilSent: 2)

            #expect(
                rig.connection.sent == [
                    .hello(.current), .error(SessionReplies.noSuchApp.keyed(.request(1))),
                ])
            #expect(rig.launcher.opened.isEmpty)
        }

        // The wire only checks the target's lengths, so a stale or hostile
        // target must never open a bundle it doesn't name exactly.
        @Test(
            "a launch opens only a bundle with its folder, file name and identifier",
            arguments: [
                // Notes' identifier, but the other Notes.app's folder.
                LaunchTarget(
                    bundleID: "com.apple.Notes", folder: .applications, fileName: "Notes.app"),
                // The other Notes.app's identifier, but Notes' folder.
                LaunchTarget(bundleID: "com.example.notes", folder: .system, fileName: "Notes.app"),
                // Notes' identifier and folder, but another file name.
                LaunchTarget(bundleID: "com.apple.Notes", folder: .system, fileName: "Notes 2.app"),
                // Sashwire.app itself.
                LaunchTarget(
                    bundleID: Fixtures.ownBundleID, folder: .applications, fileName: "Sashwire.app"),
            ]
        )
        func inexactTarget(target: LaunchTarget) async {
            let scan = [
                Fixtures.notesBundle,
                Self.bundle("Notes.app", id: "com.example.notes", name: "Notes"),
                Self.bundle("Sashwire.app", id: Fixtures.ownBundleID, name: "Sashwire"),
            ]
            let rig = Rig(
                [.launch(1, target)], then: .staysOpen, scanner: FakeAppScanner(scan),
                launcher: FakeLauncher(.started(pid: 77)))

            await Self.serve(rig, untilSent: 2)

            #expect(
                rig.connection.sent == [
                    .hello(.current), .error(SessionReplies.noSuchApp.keyed(.request(1))),
                ])
            #expect(rig.launcher.opened.isEmpty)
        }

        // Setup isn't done either: viewing is a switch in the menu, not
        // setup, so it is checked first, as for a show.
        @Test("remote viewing off still says so before setup")
        func viewingOffFirst() async {
            let rig = Rig(
                [.launch(1, Self.notes)], screenRecording: .denied, accessibility: .denied,
                remoteViewing: .disallowed, scanner: FakeAppScanner([Fixtures.notesBundle]),
                launcher: FakeLauncher(.started(pid: 77)))

            await rig.session.run()

            #expect(
                rig.connection.sent == [
                    .hello(.current), .error(SessionReplies.remoteViewingOff.keyed(.request(1))),
                ])
            #expect(rig.log.events == [.started, .ended(.peerClosed)])
            #expect(rig.scanner.callCount == 0)
            #expect(rig.launcher.opened.isEmpty)
        }

        @Test("a failed open says the app couldn't start")
        func openFails() async {
            let rig = Rig(
                [.launch(1, Self.notes)], then: .staysOpen,
                scanner: FakeAppScanner([Fixtures.notesBundle]), launcher: FakeLauncher(.fails))

            await Self.serve(rig, untilSent: 2)

            #expect(
                rig.connection.sent.last
                    == .error(SessionReplies.couldNotStart("Notes").keyed(.request(1))))
            #expect(rig.launcher.opened == [Fixtures.notesBundle.url])
        }

        // MARK: - The wait for a window

        @Test("the wait checks every 250 ms until a window appears")
        func waitsForWindow() async {
            let sleeper = Self.sleeper(.immediate)
            let rig = Rig(
                [.launch(1, Self.notes)], then: .staysOpen,
                catalog: FakeCatalog(sequence: [[], [Fixtures.w42], [Self.notesWindow]]),
                sleeper: sleeper, scanner: FakeAppScanner([Fixtures.notesBundle]),
                launcher: FakeLauncher(.started(pid: 77)))

            await Self.serve(rig, untilSent: 2)

            #expect(
                sleeper.recorded == [
                    LaunchRunner.openLimit, .milliseconds(250), .milliseconds(250),
                ])
            #expect(rig.connection.sent.last == .launchReply(1, Self.notesEntry))
        }

        // The first check comes at once; 40 more follow the 40 waits. A
        // catalog error counts as no window yet, and so does another app's
        // window.
        @Test(
            "the wait gives up after 40 checks",
            arguments: [
                FakeCatalog([Fixtures.w42]), FakeCatalog(failure: .failed),
                FakeCatalog(failure: .permissionMissing),
            ]
        )
        func givesUp(catalog: FakeCatalog) async {
            let sleeper = Self.sleeper(.immediate)
            let rig = Rig(
                [.launch(1, Self.notes)], then: .staysOpen, catalog: catalog, sleeper: sleeper,
                scanner: FakeAppScanner([Fixtures.notesBundle]),
                launcher: FakeLauncher(.started(pid: 77)))

            await Self.serve(rig, untilSent: 2)

            #expect(
                sleeper.recorded
                    == [LaunchRunner.openLimit] + Array(repeating: .milliseconds(250), count: 40))
            #expect(catalog.callCount == 41)
            #expect(
                rig.connection.sent.last
                    == .error(SessionReplies.noWindowYet("Notes").keyed(.request(1))))
            #expect(rig.log.events == [.started, .ended(.peerClosed)])
        }

        @Test("a second launch while one waits is refused")
        func secondLaunchBusy() async {
            let sleeper = Self.sleeper(.stepped)
            let rig = Rig(
                [.launch(1, Self.notes)], then: .staysOpen, catalog: FakeCatalog([Fixtures.w42]),
                sleeper: sleeper, scanner: FakeAppScanner([Fixtures.notesBundle]),
                launcher: FakeLauncher(.started(pid: 77)))
            async let served: Void = rig.session.run()
            await sleeper.waitForParks(1)

            rig.connection.push(.launch(2, Self.notes))
            await rig.connection.waitForSent { $0.count == 2 }
            rig.connection.hangUp()
            await served

            #expect(
                rig.connection.sent == [
                    .hello(.current), .error(SessionReplies.launchBusy.keyed(.request(2))),
                ])
            #expect(rig.launcher.opened == [Fixtures.notesBundle.url])
            #expect(rig.scanner.callCount == 1)
        }

        @Test("a listRequest is answered while a launch waits")
        func waitDoesNotBlock() async {
            let sleeper = Self.sleeper(.stepped)
            let rig = Rig(
                [.launch(1, Self.notes)], then: .staysOpen, catalog: FakeCatalog([Fixtures.w42]),
                sleeper: sleeper, scanner: FakeAppScanner([Fixtures.notesBundle]),
                launcher: FakeLauncher(.started(pid: 77)))
            async let served: Void = rig.session.run()
            await sleeper.waitForParks(1)

            rig.connection.push(.listRequest(2))
            await rig.connection.waitForSent { $0.count == 2 }
            rig.connection.hangUp()
            await served

            let apps = CatalogFilter.apps(
                from: [Fixtures.w42], excludingBundleID: Fixtures.ownBundleID)
            #expect(rig.connection.sent == [.hello(.current), .listReply(2, apps)])
        }

        // Notes' window would be there at the next check: only the
        // cancelled wait keeps the reply from going out.
        @Test("the session ending cancels the wait; no launchReply goes out")
        func endCancelsWait() async {
            let sleeper = Self.sleeper(.stepped)
            let catalog = FakeCatalog(sequence: [[], [Self.notesWindow]])
            let rig = Rig(
                [.launch(1, Self.notes)], then: .staysOpen, catalog: catalog, sleeper: sleeper,
                scanner: FakeAppScanner([Fixtures.notesBundle]),
                launcher: FakeLauncher(.started(pid: 77)))
            async let served: Void = rig.session.run()
            await sleeper.waitForParks(1)

            rig.connection.hangUp()
            await served

            #expect(rig.connection.attempted == [.hello(.current)])
            #expect(catalog.callCount == 1)
            #expect(rig.log.events == [.started, .ended(.peerClosed)])
        }

        @Test("a launch's answer that can't be sent ends the session as an I/O error")
        func answerSendFailure() async {
            let connection = FakeConnection(
                Rig.opening([.launch(1, Self.notes)]), then: .staysOpen, sending: .failsAfter(1))
            let rig = Rig(
                connection: connection, scanner: FakeAppScanner([Fixtures.notesBundle]),
                launcher: FakeLauncher(.fails))

            await rig.session.run()

            #expect(
                rig.connection.attempted == [
                    .hello(.current),
                    .error(SessionReplies.couldNotStart("Notes").keyed(.request(1))),
                ])
            #expect(rig.connection.sent == [.hello(.current)])
            #expect(rig.log.events == [.started, .ended(.ioError)])
            #expect(rig.connection.closeCount == 1)
        }

        @Test("a hostile app name can't make a refusal too long to send")
        func hostileNameClamped() async throws {
            let name = String(repeating: "N", count: 5000)
            let hostile = Self.bundle("Hostile.app", id: "com.example.hostile", name: name)
            let target = LaunchTarget(
                bundleID: "com.example.hostile", folder: .applications, fileName: "Hostile.app")
            let rig = Rig(
                [.launch(1, target)], then: .staysOpen, scanner: FakeAppScanner([hostile]),
                launcher: FakeLauncher(.fails))

            await Self.serve(rig, untilSent: 2)

            let reply = try #require(Self.errorReply(in: rig.connection.sent.last))
            #expect(
                reply
                    == SessionReplies.couldNotStart(InstalledAppList.name(of: hostile)).keyed(
                        .request(1)))
            #expect(reply.message.utf8.count <= WireLimits.maxStringBytes)
            _ = try WireEncoder.encode(.error(reply))
        }
    }
}
