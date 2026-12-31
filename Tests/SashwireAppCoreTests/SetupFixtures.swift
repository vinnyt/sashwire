import SashwireCore

@testable import SashwireAppCore

extension ControlReach {
    // Every app or none, for tests in which nobody chooses single apps.
    init(_ permission: Permission) {
        self = permission == .granted ? .everyApp : .noApps
    }
}

extension PermissionSnapshot {
    // Both permissions, for tests in which nobody chooses single apps.
    init(screenRecording: Permission, accessibility: Permission) {
        self.init(screenRecording: screenRecording, reach: ControlReach(accessibility))
    }
}
