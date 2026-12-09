import SashwireCore

extension WindowLevel {
    /// `kCGHelpWindowLevel`: tooltips'.
    static let help = 200
}

/// Which of the shared app's windows are its open menus, which widen the
/// picture while they are open (`CaptureTracking`).
///
/// A menu is a window of the app at a level from `WindowLevel.popUpMenu`
/// up to, not including, `WindowLevel.help`. The SDK headers name no level
/// for a combo box's list or a completion list; the range takes one at the
/// pop-up menu level or the overlay level (102). Tooltips (help level),
/// drag images (500) and status items (25) aren't menus.
enum OpenMenus {
    /// The frames, in the list's order, of the menus among `windows`, the
    /// shared app's on-screen windows as the tracker reads them
    /// (`WindowSnapshot.appWindows`).
    static func frames(in windows: [AppWindow]) -> [Rect] {
        windows.filter { window in
            (WindowLevel.popUpMenu..<WindowLevel.help).contains(window.layer)
        }
        .map(\.frame)
    }
}
