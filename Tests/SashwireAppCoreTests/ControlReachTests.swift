import SashwireAppCore
import SashwireCore
import Testing

@Suite("Control reach")
struct ControlReachTests {
    @Test(
        "macOS's two checks say which apps Sashwire may control",
        arguments: [
            (true, AllAppsTrust.unavailable, ControlReach.everyApp),
            (false, .unavailable, .noApps),
            (true, .trusted, .everyApp),
            (false, .trusted, .everyApp),
            (true, .untrusted, .chosenApps),
            (false, .untrusted, .noApps),
        ])
    func fromChecks(trusted: Bool, allApps: AllAppsTrust, expected: ControlReach) {
        #expect(ControlReach(trusted: trusted, allApps: allApps) == expected)
    }

    @Test(
        "even one app counts as having the permission",
        arguments: [
            (ControlReach.everyApp, Permission.granted), (.chosenApps, .granted),
            (.noApps, .denied),
        ])
    func permission(reach: ControlReach, expected: Permission) {
        #expect(reach.permission == expected)
    }
}
