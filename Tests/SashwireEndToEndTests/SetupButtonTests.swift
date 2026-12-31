import AppKit
import Testing

@testable import SashwireAppCore
@testable import SashwireMac

@Suite("Setup buttons")
@MainActor
struct SetupButtonTests {
    // The setup window is translucent. With vibrancy, AppKit blends a view
    // into what is behind the window: in dark mode the teal turned pale
    // blue, too light for its white title.
    @Test("the main button keeps its own colour in the translucent setup window")
    func prominentKeepsColour() {
        let button = ChoiceButton.make(
            SetupButton(
                title: "Open System Settings", action: .openSettings(.accessibility),
                emphasis: .prominent),
            target: NSObject(), action: #selector(NSObject.doesNotRecognizeSelector(_:)))
        let backdrop = SetupViews.backdrop()
        backdrop.addSubview(button)

        #expect(button.allowsVibrancy == false)
    }
}
