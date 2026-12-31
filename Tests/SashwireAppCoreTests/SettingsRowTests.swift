import SashwireCore
import Testing

@testable import SashwireAppCore

// System Settings as measured on macOS 27.3: a page 573 points tall that
// scrolls over 831.5, so by 258.5.
@Suite("Settings row")
struct SettingsRowTests {
    private static let page = AppCoreFixtures.rect(1199, 633, 508, 573)
    private static let contentHeight = 831.5

    private static func row(top: Double) -> SettingsRow {
        SettingsRow(
            frame: AppCoreFixtures.rect(1219, top, 468, 40), page: page, state: .turnedOff,
            windowID: 440)
    }

    // The middles are 1080.5 and 919.5: 161 points of the 258.5.
    @Test("a row below the middle scrolls up to it")
    func scrollsToMiddle() {
        let value = Self.row(top: 1060.5).centred(from: 0, contentHeight: Self.contentHeight)

        #expect(abs(value - 161 / 258.5) < 0.000_1)
    }

    @Test("it scrolls no further than the page does")
    func staysInRange() {
        #expect(Self.row(top: 1500).centred(from: 0.5, contentHeight: Self.contentHeight) == 1)
        #expect(Self.row(top: 200).centred(from: 0.5, contentHeight: Self.contentHeight) == 0)
    }

    @Test("a page that fits doesn't scroll")
    func fittingPage() {
        #expect(Self.row(top: 1060.5).centred(from: 0.25, contentHeight: 573) == 0.25)
    }
}
