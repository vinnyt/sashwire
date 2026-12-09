import SashwireCore

extension WindowLevel {
    /// `kCGHelpWindowLevel`: tooltips'.
    static let help = 200
}

/// Which of the shared app's windows are its open menus that count, which
/// widen the picture while they are open (`CaptureTracking`).
///
/// A menu is a window of the app at a level from `WindowLevel.popUpMenu`
/// up to, not including, `WindowLevel.help`. The SDK headers name no level
/// for a combo box's list or a completion list; the range takes one at the
/// pop-up menu level or the overlay level (102). Tooltips (help level),
/// drag images (500) and status items (25) aren't menus. A menu counts
/// when it overlaps, or lies within `touchDistance` of, the shared window
/// (with its sheets, or its Open panel) or a menu that counts: a context
/// menu, pop-up list or completion list opens over the view it serves,
/// and a submenu beside its menu. Another document's menu, or the app's
/// main menu, opened at the Mac away from the window, doesn't count.
enum OpenMenus {
    /// How far, in points, a menu may lie from what it touches.
    static let touchDistance = 4.0

    /// The menus among `windows`, the shared app's on-screen windows as
    /// the tracker reads them (`WindowSnapshot.appWindows`), that count
    /// with `anchors`, the frames of the window and what is shown with it;
    /// in the list's order.
    static func counted(in windows: [AppWindow], touching anchors: [Rect]) -> [AppWindow] {
        var uncounted = windows.filter { window in
            (WindowLevel.popUpMenu..<WindowLevel.help).contains(window.layer)
        }
        var reached = anchors
        var counted: Set<UInt32> = []

        // Each pass counts the menus touching what is counted so far.
        while let index = uncounted.firstIndex(where: { touches($0.frame, reached) }) {
            let menu = uncounted.remove(at: index)
            counted.insert(menu.windowID)
            reached.append(menu.frame)
        }
        return windows.filter { counted.contains($0.windowID) }
    }

    // Whether `frame` overlaps, or lies within `touchDistance` of, one of
    // `others`.
    private static func touches(_ frame: Rect, _ others: [Rect]) -> Bool {
        others.contains { other in
            frame.origin.x <= other.origin.x + other.size.width + touchDistance
                && other.origin.x <= frame.origin.x + frame.size.width + touchDistance
                && frame.origin.y <= other.origin.y + other.size.height + touchDistance
                && other.origin.y <= frame.origin.y + frame.size.height + touchDistance
        }
    }
}
