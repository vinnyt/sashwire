import SashwireCore
import Testing

@testable import SashwireCLI

@Suite("Picker notice")
struct PickerNoticeTests {
    @Test(
        "a refusal for unfinished setup is a setup notice; any other refusal a standing one",
        arguments: [
            (ErrorCode.permissionMissing, PickerNotice.Kind.setup), (.notAllowed, .standing),
            (.internal, .standing), (.noSuchWindow, .standing),
        ] as [(ErrorCode, PickerNotice.Kind)]
    )
    func refusalKind(code: ErrorCode, kind: PickerNotice.Kind) {
        let notice = PickerNotice.refusal(ErrorReply(code: code, message: "No."))

        #expect(notice == PickerNotice(text: "No.", kind: kind))
    }

    @Test("a notice is a standing one unless made otherwise")
    func standingByDefault() {
        #expect(PickerNotice(text: "No.").kind == .standing)
        #expect(WindowPicker.closedNotice("Safari — GitHub").kind == .standing)
    }
}
