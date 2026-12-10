import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

@Suite("Remote viewing switch")
struct SharingSwitchTests {
    // A share's stop: the reply its CLI gets, and the switch as sessions
    // read it when the stop ran.
    private struct Stop: Equatable, Sendable {
        let reply: ErrorReply
        let viewing: RemoteViewing
    }

    // Lists a share in `registry` whose stopper records each stop in
    // `stops`, with what `sharing` reads then.
    private static func addShare(
        to registry: ShareRegistry, sharing: SharingSwitch, recordingIn stops: WaitableList<Stop>
    ) async {
        _ = await registry.add(
            appName: "Safari", windowTitle: "GitHub", sshClient: .reported(nil),
            onStop: { reply in
                stops.append(Stop(reply: reply, viewing: sharing.remoteViewing()))
            })
    }

    // Each stop reads the switch off: it was set before the stops ran, so
    // a show installed while they run fails its own check and stops too.
    @Test(
        "turning remote viewing off stores it and stops every share with the remote viewing reply"
    )
    func turnOff() async {
        let store = FakeSettings()
        let registry = ShareRegistry { _ in }
        let sharing = SharingSwitch(store: store, registry: registry)
        let stops = WaitableList<Stop>()
        await Self.addShare(to: registry, sharing: sharing, recordingIn: stops)
        await Self.addShare(to: registry, sharing: sharing, recordingIn: stops)

        await sharing.set(.disallowed)

        let stop = Stop(reply: SessionReplies.remoteViewingOff, viewing: .disallowed)
        #expect(store.stored == [.disallowed])
        #expect(stops.elements == [stop, stop])
    }

    @Test("turning it on stores it and stops nothing")
    func turnOn() async {
        let store = FakeSettings(remoteViewing: .disallowed)
        let registry = ShareRegistry { _ in }
        let sharing = SharingSwitch(store: store, registry: registry)
        let stops = WaitableList<Stop>()
        await Self.addShare(to: registry, sharing: sharing, recordingIn: stops)

        await sharing.set(.allowed)

        #expect(store.stored == [.allowed])
        #expect(store.remoteViewing() == .allowed)
        #expect(stops.elements.isEmpty)
        #expect(await registry.current().count == 1)
    }

    // A new switch, as after a relaunch, reads what the last one stored.
    @Test("a new switch reads the stored value")
    func readsStoreAtLaunch() async {
        let store = FakeSettings()
        await SharingSwitch(store: store, registry: ShareRegistry { _ in }).set(.disallowed)

        let relaunched = SharingSwitch(store: store, registry: ShareRegistry { _ in })

        #expect(relaunched.remoteViewing() == .disallowed)
    }

    // Only `set(_:)` changes the switch. The store flipping back behind
    // it, as `defaults delete` from an SSH shell would, waits for a
    // relaunch.
    @Test("turned off, the switch stays off when the store flips back")
    func ignoresStoreChanges() async {
        let store = FakeSettings()
        let sharing = SharingSwitch(store: store, registry: ShareRegistry { _ in })
        await sharing.set(.disallowed)

        store.set(.allowed)

        #expect(sharing.remoteViewing() == .disallowed)
    }

    // The defaults store passes what it holds for the switch as is: a
    // Bool comes back as an `NSNumber`. Swift reads the numbers 0 and 1,
    // as `defaults write … -int` stores them, as Bools too.
    @Test("a stored Bool, or 0 or 1, reads as the switch: true or 1 on, false or 0 off")
    func storedBool() {
        #expect(RemoteViewing(stored: true) == .allowed)
        #expect(RemoteViewing(stored: false) == .disallowed)
        #expect(RemoteViewing(stored: NSNumber(value: true)) == .allowed)
        #expect(RemoteViewing(stored: NSNumber(value: false)) == .disallowed)
        #expect(RemoteViewing(stored: NSNumber(value: 1)) == .allowed)
        #expect(RemoteViewing(stored: NSNumber(value: 0)) == .disallowed)
    }

    // On by default (the spec): a fresh install has nothing stored.
    @Test("nothing stored reads as on")
    func storedNothing() {
        #expect(RemoteViewing(stored: nil) == .allowed)
    }

    // The menu always stores a Bool. Anything else was written behind its
    // back, as by `defaults write … -string x` from an SSH shell.
    @Test("a stored value that isn't a Bool, 0 or 1 reads as off")
    func storedNotBool() {
        #expect(RemoteViewing(stored: "x") == .disallowed)
        #expect(RemoteViewing(stored: "YES") == .disallowed)
        #expect(RemoteViewing(stored: [true]) == .disallowed)
        #expect(RemoteViewing(stored: NSNumber(value: 2)) == .disallowed)
    }
}
