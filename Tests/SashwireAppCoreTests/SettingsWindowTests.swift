import SashwireAppCore
import SashwireCore
import Testing

@Suite("Settings window")
struct SettingsWindowTests {
    typealias Fixtures = AppCoreFixtures

    // System Settings' process, and windows in window-list space (top-left
    // origin, y down).
    private static let settingsPID: Int32 = 77
    private static let main = Fixtures.rect(200, 75, 715, 600)
    private static let menu = Fixtures.rect(300, 100, 200, 300)
    private static let other = Fixtures.rect(0, 0, 800, 600)

    @Test("System Settings is found by its bundle ID")
    func bundleID() {
        #expect(SettingsWindow.appBundleID == "com.apple.systempreferences")
    }

    @Test("with System Settings not running it has no window")
    func closedWithoutProcess() {
        let entries = [WindowListEntry(ownerPID: Self.settingsPID, layer: 0, bounds: Self.main)]

        #expect(SettingsWindow.from(entries, settingsPID: nil) == .closed)
    }

    // A menu on layer 3, another app's window and an entry without bounds
    // don't count.
    @Test("only System Settings' own layer-0 windows with bounds count")
    func from() {
        let entries = [
            WindowListEntry(ownerPID: Self.settingsPID, layer: 0, bounds: Self.main),
            WindowListEntry(ownerPID: Self.settingsPID, layer: 3, bounds: Self.menu),
            WindowListEntry(ownerPID: 78, layer: 0, bounds: Self.other),
            WindowListEntry(ownerPID: Self.settingsPID, layer: 0, bounds: nil),
        ]

        #expect(SettingsWindow.from(entries, settingsPID: Self.settingsPID) == .open([Self.main]))
    }

    @Test("System Settings running with no window on screen is open, with no windows")
    func openWithoutWindows() {
        #expect(SettingsWindow.from([], settingsPID: Self.settingsPID) == .open([]))
    }
}
