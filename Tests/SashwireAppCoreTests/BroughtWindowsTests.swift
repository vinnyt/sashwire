import Testing

@testable import SashwireAppCore

// The record of what showing windows changed on the Mac: each window's
// shares, and what to send back once no share stands in the way. Windows
// 42 and 43 are both of the app with process ID 100.
@Suite("Brought windows")
struct BroughtWindowsTests {
    let windows = BroughtWindows()
    let t42 = FocusTarget(pid: 100, windowID: 42)
    let t43 = FocusTarget(pid: 100, windowID: 43)

    @Test("a window's last share gets back what bringing it changed")
    func lastShareGetsChange() {
        windows.join(t42, change: .unminimised)
        windows.join(t42, change: [])

        #expect(windows.leave(t42) == [])
        #expect(windows.leave(t42) == .unminimised)
    }

    @Test("an app is hidden again only when no share of any of its windows remains")
    func appHiddenAfterLastShare() {
        windows.join(t42, change: [.unhidApp])
        windows.join(t43, change: [])

        #expect(windows.leave(t42) == [])
        #expect(windows.leave(t43) == .unhidApp)
    }

    @Test("a window that was on screen gives nothing back")
    func onScreenGivesNothing() {
        windows.join(t42, change: [])

        #expect(windows.leave(t42) == [])
    }

    @Test("leaving a window that never joined gives nothing back")
    func neverJoinedGivesNothing() {
        #expect(windows.leave(t42) == [])
    }

    @Test("a share that joins while sending back stands in the way, and keeps the change")
    func joinStandsInTheWay() {
        windows.join(t42, change: .unminimised)
        let back = windows.leave(t42)
        windows.join(t42, change: [])

        #expect(windows.sendable(back, of: t42) == [])
        windows.forget(back, of: t42)
        #expect(windows.leave(t42) == .unminimised)
    }

    @Test("what was sent back is forgotten")
    func sentBackForgotten() {
        windows.join(t42, change: [.unminimised, .unhidApp])
        let back = windows.leave(t42)
        windows.forget(back, of: t42)
        windows.join(t42, change: [])

        #expect(windows.leave(t42) == [])
    }
}
