import SashwireCore
import Testing

@testable import SashwireCLI

extension ShowFlowEntryTests {
    // The input modes the probe finds, turned on while the window is shown.
    @Suite("Show flow: input modes", .timeLimit(.minutes(1)))
    struct Modes {
        @Test("a terminal with Kitty keys and pixel mouse gets those modes while showing, then not")
        func kittyTerminalGetsKittyModes() async {
            let rig = ShowRig()
            async let outcome = rig.run()

            await rig.answerProbe(ShowRig.kittyOK)
            rig.terminal.type(ShowRig.quitKeys(.kitty))

            #expect(await outcome == ShowRig.quit)
            #expect(
                rig.writtenText.dropFirst().first
                    == TerminalControl.enterSession + TerminalControl.enableInput(ShowRig.kitty))
            #expect(rig.writtenText.last == ShowRig.leaveKitty)
        }

        @Test("a show that ends without quitting turns the Kitty modes off too")
        func kittyModesOffOnTerminate() async {
            let rig = ShowRig()
            async let outcome = rig.run()

            await rig.answerProbe(ShowRig.kittyOK)
            rig.terminal.raise(.terminate)

            #expect(await outcome == ShowRig.failure(""))
            #expect(rig.writtenText.last == ShowRig.leaveKitty)
            #expect(rig.terminal.restoreCount == 1)
        }
    }
}
