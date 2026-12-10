import SashwireAppCore
import SashwireCore
import SashwireTestSupport
import Testing

// The focus check: whether a press can go to the shared window now, from
// the frontmost app, the app's focused window and, only when that isn't
// the shared window, the panel or sheet it may be.
@Suite("Panel matching: focus check")
struct PanelMatchingFocusTests {
    typealias Base = PanelMatchingTests

    @Test("the shared window focused in the frontmost app is focused")
    func sharedFocused() {
        let report = Self.focus(.value(Base.sharedWindow()))

        #expect(report == FocusReport(state: .focused, match: nil))
    }

    @Test("an app with no focused window takes a press as the frontmost app")
    func noFocusedWindow() {
        #expect(Self.focus(.noValue).state == .focused)
    }

    @Test(
        "the shared window focused in an app that isn't frontmost isn't focused",
        arguments: [AXRead<Int32>.value(200), .noValue, .failed])
    func sharedBehind(frontmost: AXRead<Int32>) {
        let log = FocusReadLog()
        let focused = FakeAXWindow(summary: Base.sharedSummary, role: "AXWindow", log: log)

        let report = PanelMatching.focus(
            targetPID: 100, reads: Base.reads(.value(focused), frontmost: frontmost, log: log))

        #expect(report.state == .notFocused)
        #expect(report.match == nil)
        #expect(log.recorded == [.frontmost, .shared, .focusedWindow, .summary])
    }

    @Test("the Open panel focused in the frontmost app is focused, with the panel")
    func panelFocused() {
        let report = Self.focus(.value(Base.panel()))

        #expect(
            report
                == FocusReport(
                    state: .focused,
                    match: PanelMatch(kind: .panel, frames: [Base.openPanel], windowIDs: [77])))
    }

    @Test(
        "the Open panel focused in an app that isn't frontmost is behind",
        arguments: [AXRead<Int32>.value(200), .noValue, .failed])
    func panelBehind(frontmost: AXRead<Int32>) {
        let report = Self.focus(.value(Base.panel()), frontmost: frontmost)

        #expect(report.state == .panelBehind)
        #expect(report.match?.kind == .panel)
    }

    @Test("a sheet of the shared window focused in the frontmost app is focused")
    func sheetFocused() {
        let report = Self.focus(.value(Base.sheetWindow()))

        #expect(report.state == .focused)
        #expect(report.match == PanelMatch(kind: .sheet, frames: [Base.sheet], windowIDs: [78]))
    }

    // The check matches the windows itself: a fake that only answered
    // "not focused" couldn't tell this apart from a match.
    @Test("another window of the app focused isn't focused", arguments: Base.otherRows)
    func otherWindowNotFocused(row: OtherWindowRow) {
        let report = Self.focus(.value(row.window))

        #expect(report.state == .notFocused)
        #expect(report.match == nil)
    }

    @Test("a focused window that can't be read isn't focused")
    func unreadableNotFocused() {
        let report = Self.focus(.failed)

        #expect(report.state == .notFocused)
    }

    @Test("the focused window is read once")
    func focusedReadOnce() {
        let log = FocusReadLog()
        let focused = Base.panel(log: log)

        _ = PanelMatching.focus(targetPID: 100, reads: Base.reads(.value(focused), log: log))

        #expect(log.recorded.filter { $0 == .focusedWindow }.count == 1)
        #expect(log.recorded.filter { $0 == .summary }.count == 1)
    }

    // The focus check of app 100 with `focused` its focused window.
    static func focus(
        _ focused: AXRead<FakeAXWindow>, frontmost: AXRead<Int32> = .value(100)
    ) -> FocusReport {
        PanelMatching.focus(targetPID: 100, reads: Base.reads(focused, frontmost: frontmost))
    }
}
