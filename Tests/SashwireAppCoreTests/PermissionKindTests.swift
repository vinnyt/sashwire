import SashwireAppCore
import Testing

@Suite("Permission kinds and the input switch")
struct PermissionKindTests {
    // Slice 2's input pull request landed after the permission setup's
    // first, so it turned the switch on.
    @Test("input is available: slice 2 turned it on")
    func inputSwitchIsOn() {
        #expect(InputSupport.current == .available)
    }

    // The names appear in logs, so they must not change.
    @Test("each permission kind has a fixed name")
    func kindNamesAreFixed() {
        #expect(PermissionKind.allCases.map(\.rawValue) == ["screenRecording", "accessibility"])
    }
}
