import SashwireCore
import Testing

@testable import SashwireAppCore

@Suite("Control permission")
struct ControlPermissionTests {
    // MARK: - What each macOS calls it

    @Test(
        "each macOS version has its own form of the permission",
        arguments: [
            (26, 0, ControlPermission.accessibility),
            (26, 6, .accessibility),
            (27, 0, .deviceControl),
            (27, 2, .deviceControl),
            (27, 3, .protectionOverride),
            (27, 4, .protectionOverride),
            (28, 0, .protectionOverride),
        ]
    )
    func form(major: Int, minor: Int, permission: ControlPermission) {
        #expect(ControlPermission(major: major, minor: minor) == permission)
    }

    // The words System Settings uses, so the person can find the page.
    @Test(
        "each form is named as System Settings names it",
        arguments: [
            (ControlPermission.accessibility, "Accessibility"),
            (.deviceControl, "Device Control and Data Access"),
            (.protectionOverride, "System & App Protection Override"),
        ]
    )
    func settingsName(permission: ControlPermission, name: String) {
        #expect(permission.settingsName == name)
    }
}
