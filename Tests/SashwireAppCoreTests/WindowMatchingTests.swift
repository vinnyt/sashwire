import SashwireAppCore
import SashwireCore
import Testing

// Which of an app's windows is the shared one (frame within a point, then
// title), whether it is focused (frame and title, failing closed on any
// read that failed) and how a raise went, from the raw Accessibility
// outcomes, for windows whose number is unknown. An empty title counts as
// none. WindowMatchingNumberTests covers windows whose number is known.
@Suite("Window matching")
struct WindowMatchingTests {
    typealias Fixtures = AppCoreFixtures

    // The shared window's frame, title and number, and its app's process.
    static let target = Fixtures.rect(100, 100, 1440, 900)
    static let title = "GitHub"
    static let number: UInt32 = 42
    static let pid: Int32 = 100

    // The shared window, and one elsewhere on screen.
    static let shared = WindowSummary(frame: target, title: title)
    static let elsewhere = WindowSummary(frame: Fixtures.rect(300, 200, 800, 600), title: "Other")

    @Test("a window with exactly the shared frame matches")
    func exactFrameMatches() {
        let windows = [Self.elsewhere, Self.shared]

        #expect(WindowMatching.index(of: Self.target, title: Self.title, in: windows) == 1)
    }

    @Test(
        "a frame up to a point off on every side still matches",
        arguments: [0.5, -0.5, WindowMatching.frameTolerance, -WindowMatching.frameTolerance]
    )
    func halfPointOffMatches(offset: Double) {
        let frame = Fixtures.rect(100 + offset, 100 + offset, 1440 + offset, 900 + offset)
        let windows = [WindowSummary(frame: frame, title: Self.title)]

        #expect(WindowMatching.index(of: Self.target, title: Self.title, in: windows) == 0)
    }

    @Test(
        "a frame two points off on any one side doesn't match",
        arguments: [
            Fixtures.rect(102, 100, 1440, 900), Fixtures.rect(100, 98, 1440, 900),
            Fixtures.rect(100, 100, 1442, 900), Fixtures.rect(100, 100, 1440, 898),
        ]
    )
    func twoPointsOffDoesNot(frame: Rect) {
        let windows = [WindowSummary(frame: frame, title: Self.title)]

        #expect(WindowMatching.index(of: Self.target, title: Self.title, in: windows) == nil)
    }

    @Test("a frame that isn't finite never matches, not even itself")
    func nonFiniteFrameDoesNot() {
        let frame = Fixtures.rect(.infinity, 100, 1440, .nan)
        let windows = [WindowSummary(frame: frame, title: Self.title)]

        #expect(WindowMatching.index(of: Self.target, title: Self.title, in: windows) == nil)
        #expect(WindowMatching.index(of: frame, title: Self.title, in: windows) == nil)
    }

    @Test("of windows with the same frame, the one with the shared title wins")
    func titleBreaksTies() {
        let windows = [WindowSummary(frame: Self.target, title: "Downloads"), Self.shared]

        #expect(WindowMatching.index(of: Self.target, title: Self.title, in: windows) == 1)
    }

    // Raising a sibling, such as another tab with the window's frame,
    // would switch tabs for nothing: the focus check needs the title too.
    @Test("a titled shared window matches only a window with its title", arguments: indexRows)
    func indexRules(row: IndexRow) {
        let index = WindowMatching.index(of: Self.target, title: row.targetTitle, in: row.windows)

        #expect(index == row.expected)
    }

    @Test(
        "of windows with the same frame, an untitled one matches an untitled target",
        arguments: [(nil, nil), (nil, ""), ("", nil)] as [(String?, String?)]
    )
    func untitledBreaksTies(targetTitle: String?, windowTitle: String?) {
        let windows = [
            WindowSummary(frame: Self.target, title: "Downloads"),
            WindowSummary(frame: Self.target, title: windowTitle),
        ]

        #expect(WindowMatching.index(of: Self.target, title: targetTitle, in: windows) == 1)
    }

    @Test("no window with the shared frame is no match")
    func noneMatch() {
        let windows = [Self.elsewhere]

        #expect(WindowMatching.index(of: Self.target, title: Self.title, in: windows) == nil)
        #expect(WindowMatching.index(of: Self.target, title: Self.title, in: []) == nil)
    }

    @Test(
        "the window is focused only when its app is frontmost and the focused window is it",
        arguments: focusRows
    )
    func stateRules(row: FocusRow) {
        let shown = TargetWindow(
            windowID: Self.number, frame: row.targetFrame, title: row.targetTitle)
        let state = WindowMatching.state(
            frontmost: row.frontmost, targetPID: Self.pid, target: shown, focused: row.focused)

        #expect(state == row.expected)
    }

    // Every window in these rows has an unknown number.
    @Test(
        "the raise falls back to frame and title when no window has a number",
        arguments: raiseTargetRows
    )
    func raiseTargetRules(row: RaiseTargetRow) {
        let shown = TargetWindow(windowID: Self.number, frame: row.frame, title: Self.title)
        let index = WindowMatching.raiseTarget(target: shown, windows: row.windows)

        #expect(index == row.expected)
    }

    @Test(
        "a raise fails when the app can't be made frontmost or the window can't be raised",
        arguments: raiseResultRows
    )
    func raiseResultRules(row: RaiseResultRow) {
        let result = WindowMatching.raiseResult(
            frontmost: row.frontmost, raise: row.raise, main: row.main)

        #expect(result == row.expected)
    }
}

// What Accessibility answered about the frontmost app and its focused
// window, and the state that means for the shared window.
struct FocusRow: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let frontmost: AXRead<Int32>
    let targetFrame: Rect?
    var targetTitle: String? = WindowMatchingTests.title
    let focused: AXRead<WindowSummary>
    let expected: FocusState
}

// The shared window's title, the app's windows, and the index found.
struct IndexRow: Sendable, CustomTestStringConvertible {
    let testDescription: String
    var targetTitle: String? = WindowMatchingTests.title
    let windows: [WindowSummary]
    let expected: Int?
}

// The shared window's frame, the app's windows read, and the index to raise.
struct RaiseTargetRow: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let frame: Rect?
    let windows: AXRead<[WindowSummary]>
    let expected: Int?
}

// How each step of a raise went, and the result.
struct RaiseResultRow: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let frontmost: AXStep
    let raise: AXStep
    let main: AXStep
    let expected: RaiseResult
}

extension WindowMatchingTests {
    static let focusRows = [
        FocusRow(
            testDescription: "another app frontmost", frontmost: .value(7), targetFrame: target,
            focused: .value(shared), expected: .notFocused),
        FocusRow(
            testDescription: "no app frontmost", frontmost: .noValue, targetFrame: target,
            focused: .value(shared), expected: .notFocused),
        FocusRow(
            testDescription: "frontmost read failed", frontmost: .failed, targetFrame: target,
            focused: .value(shared), expected: .notFocused),
        FocusRow(
            testDescription: "the shared window focused", frontmost: .value(pid),
            targetFrame: target, focused: .value(shared), expected: .focused),
        FocusRow(
            testDescription: "the shared window focused, its frame within a point",
            frontmost: .value(pid), targetFrame: target,
            focused: .value(
                WindowSummary(frame: Fixtures.rect(100.5, 99, 1441, 900), title: title)),
            expected: .focused),
        FocusRow(
            testDescription: "a window with the same frame and another title focused (a tab)",
            frontmost: .value(pid), targetFrame: target,
            focused: .value(WindowSummary(frame: target, title: "Downloads")),
            expected: .notFocused),
        FocusRow(
            testDescription: "a window with the same frame and no title focused",
            frontmost: .value(pid), targetFrame: target,
            focused: .value(WindowSummary(frame: target, title: nil)), expected: .notFocused),
        FocusRow(
            testDescription: "an untitled target, an untitled window focused",
            frontmost: .value(pid), targetFrame: target, targetTitle: nil,
            focused: .value(WindowSummary(frame: target, title: nil)), expected: .focused),
        FocusRow(
            testDescription: "an empty target title, an untitled window focused",
            frontmost: .value(pid), targetFrame: target, targetTitle: "",
            focused: .value(WindowSummary(frame: target, title: nil)), expected: .focused),
        FocusRow(
            testDescription: "an untitled target, a window with an empty title focused",
            frontmost: .value(pid), targetFrame: target, targetTitle: nil,
            focused: .value(WindowSummary(frame: target, title: "")), expected: .focused),
        FocusRow(
            testDescription: "another window focused", frontmost: .value(pid),
            targetFrame: target, focused: .value(elsewhere), expected: .notFocused),
        FocusRow(
            testDescription: "a window with the shared title at another frame focused",
            frontmost: .value(pid), targetFrame: target,
            focused: .value(WindowSummary(frame: elsewhere.frame, title: title)),
            expected: .notFocused),
        FocusRow(
            testDescription: "an untitled target, a titled window with the same frame focused",
            frontmost: .value(pid), targetFrame: target, targetTitle: nil,
            focused: .value(WindowSummary(frame: target, title: "Downloads")),
            expected: .notFocused),
        FocusRow(
            testDescription: "no focused window", frontmost: .value(pid), targetFrame: target,
            focused: .noValue, expected: .focused),
        FocusRow(
            testDescription: "focused read failed", frontmost: .value(pid), targetFrame: target,
            focused: .failed, expected: .notFocused),
        FocusRow(
            testDescription: "target frame unknown", frontmost: .value(pid), targetFrame: nil,
            focused: .value(shared), expected: .notFocused),
        FocusRow(
            testDescription: "target frame unknown, no focused window", frontmost: .value(pid),
            targetFrame: nil, focused: .noValue, expected: .notFocused),
    ]

    static let indexRows = [
        IndexRow(
            testDescription: "one frame match with the shared title",
            windows: [elsewhere, shared], expected: 1),
        IndexRow(
            testDescription: "one frame match with another title (a tab)",
            windows: [WindowSummary(frame: target, title: "Downloads")], expected: nil),
        IndexRow(
            testDescription: "one frame match with no title",
            windows: [WindowSummary(frame: target, title: nil)], expected: nil),
        IndexRow(
            testDescription: "one frame match with an empty title",
            windows: [WindowSummary(frame: target, title: "")], expected: nil),
        IndexRow(
            testDescription: "several frame matches, none with the shared title",
            windows: [
                WindowSummary(frame: target, title: "Downloads"),
                WindowSummary(frame: target, title: "History"), elsewhere,
            ],
            expected: nil),
        IndexRow(
            testDescription: "several frame matches, one with the shared title",
            windows: [WindowSummary(frame: target, title: "Downloads"), shared], expected: 1),
        IndexRow(
            testDescription: "an untitled target, one titled frame match", targetTitle: nil,
            windows: [WindowSummary(frame: target, title: "Downloads")], expected: 0),
        IndexRow(
            testDescription: "an empty target title, one titled frame match", targetTitle: "",
            windows: [WindowSummary(frame: target, title: "Downloads")], expected: 0),
    ]

    static let raiseTargetRows = [
        RaiseTargetRow(
            testDescription: "target frame unknown", frame: nil, windows: .value([shared]),
            expected: nil),
        RaiseTargetRow(
            testDescription: "windows read failed", frame: target, windows: .failed,
            expected: nil),
        RaiseTargetRow(
            testDescription: "no windows", frame: target, windows: .noValue, expected: nil),
        RaiseTargetRow(
            testDescription: "no match", frame: target, windows: .value([elsewhere]),
            expected: nil),
        RaiseTargetRow(
            testDescription: "a match", frame: target, windows: .value([elsewhere, shared]),
            expected: 1),
    ]

    static let raiseResultRows = [
        RaiseResultRow(
            testDescription: "all succeeded", frontmost: .succeeded, raise: .succeeded,
            main: .succeeded, expected: .raised),
        RaiseResultRow(
            testDescription: "frontmost failed", frontmost: .failed, raise: .succeeded,
            main: .succeeded, expected: .failed),
        RaiseResultRow(
            testDescription: "raise failed", frontmost: .succeeded, raise: .failed,
            main: .succeeded, expected: .failed),
        RaiseResultRow(
            testDescription: "only main failed", frontmost: .succeeded, raise: .succeeded,
            main: .failed, expected: .raised),
    ]
}
