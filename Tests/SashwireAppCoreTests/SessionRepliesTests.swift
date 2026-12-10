import SashwireCore
import Testing

@testable import SashwireAppCore

// What the refusal for an unfinished setup says, and the launch
// refusals' codes.
@Suite("Session replies")
struct SessionRepliesTests {
    // The setup window may be closed by now; the menu item is always there.
    @Test("setupNeeded names the setup menu item")
    func setupNeededText() {
        let reply = SessionReplies.setupNeeded

        #expect(reply.code == .permissionMissing)
        #expect(reply.message.contains(MenuText.setUpTitle))
        #expect(
            reply.message
                == "Sashwire isn't set up on this Mac yet. Finish setup at the Mac first "
                + "(Sashwire menu \u{203A} Set Up Sashwire\u{2026}), then try again.")
    }

    @Test("a launch refusal has the code the CLI acts on")
    func launchRefusalCodes() {
        #expect(SessionReplies.noSuchApp.code == .noSuchApp)
        #expect(SessionReplies.launchBusy.code == .internal)
        #expect(SessionReplies.setupNeeded.code == .permissionMissing)
        #expect(SessionReplies.couldNotStart("Notes").code == .internal)
        #expect(SessionReplies.noWindowYet("Notes").code == .internal)
    }

    @Test("a launch refusal names the app, cut to fit the wire however long the name")
    func namedRefusalsFit() {
        let long = String(repeating: "N", count: WireLimits.maxStringBytes + 1)
        for reply in [SessionReplies.couldNotStart("Notes"), SessionReplies.noWindowYet("Notes")] {
            #expect(reply.message.contains("Notes"))
        }
        for reply in [SessionReplies.couldNotStart(long), SessionReplies.noWindowYet(long)] {
            #expect(reply.message.utf8.count == WireLimits.maxStringBytes)
        }
    }
}
