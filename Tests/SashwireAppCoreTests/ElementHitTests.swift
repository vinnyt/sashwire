import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

// What Accessibility's hit test finds at a press, walked up from the
// element there: the first menu, or the first window or sheet. A popover
// is walked past: its parent is the view it points from (probed on macOS
// 26: AXButton → AXPopover → AXButton → AXWindow). Only the shared app's
// elements count.
@Suite("Element hit")
struct ElementHitTests {
    typealias Fixtures = AppCoreFixtures

    static let shared = WindowSummary(frame: Fixtures.document, title: nil, windowID: 42)
    static let sheet = WindowSummary(
        frame: Fixtures.rect(190, 128, 700, 500), title: nil, windowID: 78)

    // An element of role `role`, with `parent`, reporting `summary`.
    static func node(
        _ role: String?, _ parent: FakeAXWindow? = nil, summary: WindowSummary? = nil,
        log: FocusReadLog = FocusReadLog()
    ) -> FakeAXWindow {
        FakeAXWindow(summary: summary, role: role, parent: parent, log: log)
    }

    static func found(_ element: FakeAXWindow, pid: Int32 = 100) -> ElementHit? {
        ElementHit.found(at: element, pid: pid, targetPID: 100)
    }

    @Test("an element of a window is the window's")
    func inWindow() {
        let window = Self.node("AXWindow", summary: Self.shared)
        let button = Self.node("AXButton", Self.node("AXGroup", window))

        #expect(Self.found(button) == .window(Self.shared))
        #expect(Self.found(window) == .window(Self.shared))
    }

    @Test("a popover's element is the window's the popover points from")
    func inPopover() {
        let window = Self.node("AXWindow", summary: Self.shared)
        let anchor = Self.node("AXButton", window)
        let button = Self.node("AXButton", Self.node("AXPopover", anchor))

        #expect(Self.found(button) == .window(Self.shared))
    }

    @Test("an element of a sheet is the sheet's")
    func inSheet() {
        let window = Self.node("AXWindow", summary: Self.shared)
        let button = Self.node("AXButton", Self.node("AXSheet", window, summary: Self.sheet))

        #expect(Self.found(button) == .window(Self.sheet))
    }

    @Test("a menu item, or a menu, is a menu, wherever the menu hangs from")
    func inMenu() {
        let window = Self.node("AXWindow", summary: Self.shared)
        let menu = Self.node("AXMenu", Self.node("AXPopUpButton", window))

        #expect(Self.found(Self.node("AXMenuItem", menu)) == .menu)
        #expect(Self.found(menu) == .menu)
    }

    @Test("another app's element is nothing, and nothing is read")
    func otherApp() {
        let log = FocusReadLog()
        let window = Self.node("AXWindow", summary: Self.shared, log: log)

        #expect(Self.found(window, pid: 200) == nil)
        #expect(log.recorded.isEmpty)
    }

    @Test("a role or parent that can't be read, or no window above, is nothing")
    func unreadable() {
        let window = Self.node("AXWindow", summary: Self.shared)

        #expect(Self.found(Self.node(nil, window)) == nil)
        #expect(Self.found(Self.node("AXButton")) == nil)
        #expect(Self.found(Self.node("AXMenuBarItem", Self.node("AXApplication"))) == nil)
    }

    @Test("a window whose frame or title can't be read is nothing")
    func unreadableWindow() {
        #expect(Self.found(Self.node("AXButton", Self.node("AXWindow"))) == nil)
    }

    @Test("a walk ends after 24 elements", arguments: [(23, true), (24, false)])
    func depth(groups: Int, reaches: Bool) {
        var element = Self.node("AXWindow", summary: Self.shared)
        for _ in 0..<groups {
            element = Self.node("AXGroup", element)
        }

        #expect((Self.found(element) == .window(Self.shared)) == reaches)
    }
}
