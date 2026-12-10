import SashwireAppCore
import SashwireCore
import Testing

// Matching by window number (CAS-66): a window whose number Accessibility
// reports is the shown window exactly when the numbers are equal, whatever
// its title, for both the focus check and the raise. A window whose number
// is unknown falls back to frame and title (WindowMatchingTests).
@Suite("Window matching by number")
struct WindowMatchingNumberTests {
    // The shown window's frame and number, and its app's process.
    static let frame = WindowMatchingTests.target
    static let number = WindowMatchingTests.number
    static let pid = WindowMatchingTests.pid

    // Its title in the window server, and in Accessibility, which adds a
    // subtitle.
    static let serverTitle = "Activity Monitor"
    static let subtitled = "Activity Monitor – All Processes"

    @Test("a focused window with the shown number is focused even when its title differs")
    func shownNumberFocused() {
        let window = WindowSummary(frame: Self.frame, title: Self.subtitled, windowID: Self.number)

        #expect(Self.state(focused: window) == .focused)
    }

    @Test(
        "a focused window with a different number is not focused, even with the same frame and title"
    )
    func otherNumberNotFocused() {
        let window = WindowSummary(frame: Self.frame, title: Self.serverTitle, windowID: 43)

        #expect(Self.state(focused: window) == .notFocused)
    }

    // The frontmost check is what keeps keys from going to another app.
    @Test(
        "a focused window with the shown number is not focused unless its app is frontmost",
        arguments: [.value(7), .noValue, .failed] as [AXRead<Int32>]
    )
    func shownNumberNeedsFrontmost(frontmost: AXRead<Int32>) {
        let window = WindowSummary(frame: Self.frame, title: Self.subtitled, windowID: Self.number)

        #expect(Self.state(frontmost: frontmost, focused: window) == .notFocused)
    }

    @Test(
        "a focused window whose number is unknown falls back to frame and title",
        arguments: [(serverTitle, .focused), (subtitled, .notFocused)] as [(String, FocusState)]
    )
    func unknownNumberFallsBack(title: String, expected: FocusState) {
        let window = WindowSummary(frame: Self.frame, title: title)

        #expect(Self.state(focused: window) == expected)
    }

    @Test("the raise picks the window with the shown number")
    func raisePicksShownNumber() {
        let windows = [
            WindowSummary(frame: Self.frame, title: "x", windowID: 7),
            WindowSummary(frame: Self.frame, title: Self.subtitled, windowID: Self.number),
        ]

        #expect(Self.raiseTarget(title: Self.serverTitle, windows: windows) == 1)
    }

    // A native tab has its window's frame and can have its title too; only
    // a window whose number is unknown may still match by frame and title.
    @Test(
        "the raise never picks a same-frame window with another number",
        arguments: [
            ([WindowSummary(frame: frame, title: "Doc", windowID: 7)], nil),
            (
                [
                    WindowSummary(frame: frame, title: "Doc", windowID: 7),
                    WindowSummary(frame: frame, title: "Doc"),
                ],
                1
            ),
        ] as [([WindowSummary], Int?)]
    )
    func raiseSkipsOtherNumber(windows: [WindowSummary], expected: Int?) {
        #expect(Self.raiseTarget(title: "Doc", windows: windows) == expected)
    }

    // The number alone decides, so the window server's frame isn't needed.
    @Test("the shown number decides even when the window server's frame is unknown")
    func shownNumberWithoutFrame() {
        let window = WindowSummary(frame: Self.frame, title: Self.subtitled, windowID: Self.number)

        #expect(Self.state(focused: window, targetFrame: nil) == .focused)
        #expect(Self.raiseTarget(targetFrame: nil, title: Self.serverTitle, windows: [window]) == 0)
    }
}

extension WindowMatchingNumberTests {
    // The state of the shown window, numbered `number` and titled
    // `serverTitle` by the window server, with `focused` its app's focused
    // window.
    static func state(
        frontmost: AXRead<Int32> = .value(pid), focused: WindowSummary,
        targetFrame: Rect? = frame
    ) -> FocusState {
        let shown = TargetWindow(windowID: number, frame: targetFrame, title: serverTitle)
        return WindowMatching.state(
            frontmost: frontmost, targetPID: pid, target: shown, focused: .value(focused))
    }

    // The index in `windows` to raise for the shown window, numbered
    // `number` and titled `title` by the window server.
    static func raiseTarget(targetFrame: Rect? = frame, title: String, windows: [WindowSummary])
        -> Int?
    {
        let shown = TargetWindow(windowID: number, frame: targetFrame, title: title)
        return WindowMatching.raiseTarget(target: shown, windows: .value(windows))
    }
}
