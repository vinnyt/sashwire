import Testing

@testable import SashwireAppCore

// The helper says what to do on the page that is open, then, more
// quietly, what comes next or what to do if Sashwire is listed already.
@Suite("Helper text")
struct HelperTextTests {
    @Test(
        "before macOS 27.3 the helper says to drag the icon into the list",
        arguments: PermissionKind.allCases, [ControlPermission.accessibility, .deviceControl]
    )
    func dragIn(kind: PermissionKind, control: ControlPermission) {
        let text = HelperText(for: kind, control: control)

        #expect(text.action == "Drag this icon into the list, then turn Sashwire on.")
        #expect(text.hint == "Already listed? Just turn it on.")
        #expect(text.icon == .draggable(spokenName: "Sashwire.app, drag into the list"))
    }

    // System Settings takes no drag there, but asking lists Sashwire.
    @Test("from macOS 27.3 the helper only asks to turn Screen Recording on")
    func turnOnScreenRecording() {
        let text = HelperText(for: .screenRecording, control: .protectionOverride)

        #expect(text.action == "Turn on Sashwire in the list.")
        #expect(text.hint == "Then click Reopen Sashwire.")
        #expect(text.icon == .plain)
    }

    // Its page has no switches: + offers the apps that recently wanted
    // control. macOS then lists what full access covers, and keeps Allow
    // off until each item's OK was clicked.
    @Test("from macOS 27.3 the helper leads through macOS's own pages to full access")
    func addWithFullAccess() {
        let text = HelperText(for: .accessibility, control: .protectionOverride)

        #expect(
            text.action
                == "Click + and choose Sashwire. Click Override System Protections, then OK "
                + "beside each item, then Allow.")
        #expect(
            text.hint
                == "Already listed? Click ⓘ beside it. If you choose apps instead, set each to "
                + "Always.")
        #expect(text.icon == .plain)
    }
}
