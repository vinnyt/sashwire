import SashwireCore
import Testing

@testable import SashwireAppCore

// macOS's own permission alert, found in the window list by its process.
@Suite("Permission alert")
struct PermissionAlertTests {
    private static let alertPID: Int32 = 3785
    private static let bounds = AppCoreFixtures.rect(797, 302, 461, 181)

    private static let entries = [
        WindowListEntry(ownerPID: 1, layer: 0, bounds: AppCoreFixtures.rect(0, 0, 10, 10)),
        WindowListEntry(ownerPID: alertPID, layer: 25, bounds: bounds),
        WindowListEntry(ownerPID: alertPID, layer: 0, bounds: nil),
        WindowListEntry(ownerPID: alertPID, layer: 0, bounds: bounds),
    ]

    @Test("the alerts are its process's ordinary windows")
    func ordinaryWindows() {
        #expect(PermissionAlert.frames(in: Self.entries, alertPID: Self.alertPID) == [Self.bounds])
    }

    @Test("with its process not running there is no alert")
    func notRunning() {
        #expect(PermissionAlert.frames(in: Self.entries, alertPID: nil) == [])
    }
}
