import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension SetupCoordinatorTests {
    // When setup points at Sashwire's row on Screen Recording's page. Only
    // an app that may control others can find the row.
    @MainActor
    @Suite("Setup coordinator: the ring", .timeLimit(.minutes(1)))
    struct Ring {
        private static let row = SettingsRow(
            frame: Rig.Fixtures.rect(420, 300, 460, 40),
            page: Rig.Fixtures.rect(400, 100, 500, 500), state: .turnedOff, windowID: 440)
        private static let place = FakeRowRing.Place(
            frame: Rig.Fixtures.rect(420, 560, 460, 40), windowID: 440)

        // Polls that find no alert before setup opens the page itself.
        private static let looks = 3

        // A rig on the Screen Recording step whose Open System Settings was
        // pressed, and whose page has opened.
        private static func pageOpen(
            accessibility: Permission = .granted, chosen: Set<String>? = nil,
            control: ControlPermission = .protectionOverride
        ) async -> Rig {
            let record = SetupRecord(deferred: [.accessibility], progress: .idle, awaiting: [])
            let rig = Rig(
                screenRecording: .denied, accessibility: accessibility, input: .available,
                record: record, control: control)
            rig.rows.set(row)
            if let chosen {
                rig.permissions.choose(chosen)
            }
            await rig.coordinator.launched()
            rig.window.send(.chose(.openSettings(.screenRecording)))
            for _ in 0..<looks {
                await tick(rig)
            }
            return rig
        }

        // Lets the poll's sleep end, then waits until it sleeps again. A
        // look for the row begun before it has been made by then.
        private static func tick(_ rig: Rig) async {
            rig.sleeper.advance()
            await rig.sleeper.waitForPark()
        }

        @Test("with control on, the ring goes around Sashwire's row once the page is open")
        func ringsRow() async {
            let rig = await Self.pageOpen()
            await rig.ringSleeper.waitForParks(1)

            #expect(rig.ring.place == Self.place)
        }

        @Test("without control, nothing looks for the row")
        func needsControl() async {
            let rig = await Self.pageOpen(accessibility: .denied)
            await Self.tick(rig)

            #expect(rig.helper.shown.count == 1)
            #expect(rig.rows.reads == 0)
        }

        // Reading System Settings needs control of it, as of any app.
        @Test("with only other apps chosen, nothing looks for the row")
        func needsSystemSettings() async {
            let rig = await Self.pageOpen(chosen: ["com.apple.TextEdit"])
            await Self.tick(rig)

            #expect(rig.helper.shown.count == 1)
            #expect(rig.rows.reads == 0)
        }

        @Test("before macOS 27.3, nothing looks for the row")
        func onlyWhereAsked() async {
            let rig = await Self.pageOpen(control: .accessibility)
            await Self.tick(rig)

            #expect(rig.helper.shown.count == 1)
            #expect(rig.rows.reads == 0)
        }

        @Test("the ring goes with the step")
        func goesWithStep() async {
            let rig = await Self.pageOpen()
            await rig.ringSleeper.waitForParks(1)
            rig.permissions.set(.screenRecording, .granted)

            await Self.tick(rig)

            #expect(rig.presentedStep == .reopen)
            #expect(rig.ring.place == nil)
        }
    }
}
