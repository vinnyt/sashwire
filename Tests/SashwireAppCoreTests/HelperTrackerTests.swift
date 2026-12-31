import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

// The setup window is at (480, 300, 480, 300) in AppKit space; System
// Settings' window is at (200, 75, 715, 600) in window-list space, which
// is (200, 225, 715, 600) in AppKit space on the 900-point main screen.
@MainActor
@Suite("Helper tracker")
struct HelperTrackerTests {
    typealias Fixtures = AppCoreFixtures

    private static let setupFrame = Fixtures.rect(480, 300, 480, 300)
    private static let settings = SettingsWindow.open([Fixtures.rect(200, 75, 715, 600)])

    // Right of the setup window, top-aligned.
    private static let besideSetup = Point(x: 972, y: 440)

    // Right of System Settings, top-aligned.
    private static let besideSettings = Point(x: 927, y: 665)

    private static let text = HelperText(for: .screenRecording, control: .accessibility)

    private let helper: FakeDragHelper
    private let finder: FakeSettingsWindows
    private let tracker: HelperTracker

    init() {
        helper = FakeDragHelper(layout: Fixtures.layout)
        finder = FakeSettingsWindows()
        tracker = HelperTracker(helper: helper, finder: finder)
    }

    private func showForScreenRecording() {
        tracker.show(
            for: .screenRecording, text: Self.text, setupFrame: Self.setupFrame)
    }

    private func track(_ current: SetupStep = .screenRecording) {
        tracker.track(current: current, setupFrame: Self.setupFrame)
    }

    // MARK: - Where it goes

    @Test("before System Settings opens, the helper shows beside the setup window")
    func showsBesideSetupWindowFirst() {
        showForScreenRecording()

        #expect(helper.shown == [Self.besideSetup])
    }

    @Test("the helper shows beside System Settings when it is already open")
    func showsBesideOpenSettings() {
        finder.set(Self.settings)

        showForScreenRecording()

        #expect(helper.shown == [Self.besideSettings])
    }

    @Test("the helper moves beside System Settings once it opens, and only once")
    func movesBesideSettingsWhenItOpens() {
        showForScreenRecording()
        finder.set(Self.settings)

        track()
        track()

        #expect(helper.moves == [Self.besideSettings])
    }

    // The text sets the panel's height, so it comes first: here it makes
    // the panel 40 points taller, and its top still meets the setup
    // window's.
    @Test("the helper is placed at the size its text gives it")
    func placedAtTextSize() {
        helper.explainedSize = Size(width: 240, height: 200)

        showForScreenRecording()

        #expect(helper.texts == [Self.text])
        #expect(helper.shown == [Point(x: 972, y: 400)])
    }

    // MARK: - When it closes

    // System Settings is slow to open after "Open System Settings".
    @Test("the helper waits for System Settings to open")
    func waitsForSettingsToOpen() {
        showForScreenRecording()

        track()
        track()
        track()

        #expect(helper.closeCount == 0)
        #expect(helper.moves == [])
    }

    @Test("the helper closes when System Settings closes")
    func closesWhenSettingsCloses() {
        showForScreenRecording()
        finder.set(Self.settings)
        track()

        finder.set(.closed)
        track()

        #expect(helper.closeCount == 1)
    }

    // System Settings open at `show` counts as seen.
    @Test("the helper closes when System Settings, open when it showed, closes")
    func closesWhenSettingsOpenAtShowCloses() {
        finder.set(Self.settings)
        showForScreenRecording()

        finder.set(.closed)
        track()

        #expect(helper.closeCount == 1)
    }

    @Test("the helper closes when its step is no longer current")
    func closesWhenStepChanges() {
        showForScreenRecording()

        track(.reopen)

        #expect(helper.closeCount == 1)
    }

    @Test("once the person closes the helper, it is forgotten")
    func closeButtonForgetsHelper() {
        showForScreenRecording()

        helper.pressClose()
        finder.set(Self.settings)
        track()

        #expect(helper.moves == [])
        #expect(helper.closeCount == 0)
    }

    @Test("showing the helper again shows it anew, and its close button still forgets it")
    func showAgainReplacesHelper() {
        showForScreenRecording()
        showForScreenRecording()

        #expect(helper.shown == [Self.besideSetup, Self.besideSetup])
        #expect(helper.closeCount == 0)

        helper.pressClose()
        finder.set(Self.settings)
        track()

        #expect(helper.moves == [])
        #expect(helper.closeCount == 0)
    }

    @Test("hiding closes the helper once")
    func hideClosesOnce() {
        showForScreenRecording()

        tracker.hide()
        tracker.hide()

        #expect(helper.closeCount == 1)
    }
}
