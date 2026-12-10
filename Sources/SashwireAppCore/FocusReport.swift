import SashwireCore

/// One on-screen window, as the window server lists it.
public struct ScreenWindow: Equatable, Sendable {
    /// Its window server number.
    public let windowID: UInt32

    /// Its frame in global points.
    public let frame: Rect

    /// Its app's process ID.
    public let ownerPID: Int32

    /// Its window level (`kCGWindowLayer`): 0 for documents, 3 for
    /// floating panels, 24 and up for menus.
    public let layer: Int

    /// Window `windowID` at `frame`, of the app with process ID `ownerPID`,
    /// at level `layer`.
    public init(windowID: UInt32, frame: Rect, ownerPID: Int32, layer: Int) {
        self.windowID = windowID
        self.frame = frame
        self.ownerPID = ownerPID
        self.layer = layer
    }

    /// Whether it is one of the menus of the app with process ID `pid`: a
    /// window of it at the pop-up menu level or above.
    func isMenu(of pid: Int32) -> Bool {
        ownerPID == pid && layer >= WindowLevel.popUpMenu
    }
}

/// What one focus check found: whether a press can go to the shared window
/// now, and the panel or sheet shown with it.
public struct FocusReport: Equatable, Sendable {
    /// Whether the shared window, or the panel or sheet shown with it, has
    /// the focus.
    public let state: FocusState

    /// The panel or sheets with the app's focus shown with the window, if
    /// any (`PanelMatching`).
    public let match: PanelMatch?

    /// A check that found `state`, and `match` shown with the window.
    public init(state: FocusState, match: PanelMatch?) {
        self.state = state
        self.match = match
    }
}

/// Window levels (`CGWindowLevel`) the picture rules use.
enum WindowLevel {
    /// The main menu's. An app's window at it or above is taken to be one
    /// of its menus, pop-up lists or completion lists.
    static let menu = 24

    /// Pop-up menus' (`kCGPopUpMenuWindowLevel`), where AppKit draws menu
    /// bar, context and pop-up button menus.
    static let popUpMenu = 101
}

/// The window server's hit test at a press: the press's `point`, in
/// global points, and the `window` found there, nil when none.
struct WindowHit: Equatable, Sendable {
    let point: Point
    let window: ScreenWindow?
}

/// What Accessibility's hit test finds at a press, walked up from the
/// element there (`found(at:pid:targetPID:)`).
public enum ElementHit: Equatable, Sendable {
    /// A menu, or an item in one.
    case menu

    /// An element of this window or sheet, past any popover it is in.
    case window(WindowSummary)
}

extension ElementHit {
    // The most elements a walk looks at, the one hit included: deep
    // enough for a popover's anchor in a busy window, and it bounds the
    // messages a slow app is sent.
    private static let maxDepth = 24

    // Accessibility's values for the roles that end a walk
    // (AXRoleConstants.h).
    private static let menuRole = "AXMenu"
    private static let windowRole = "AXWindow"
    private static let sheetRole = "AXSheet"

    /// What the walk up from `element`, of the app with process ID `pid`,
    /// finds: the first menu (role `AXMenu`), or the first window or sheet
    /// (role `AXWindow` or `AXSheet`) with its summary. Every other role
    /// is walked past, a popover (`AXPopover`) included: its parent is the
    /// view it points from, so the walk reaches that view's window. Nil
    /// when `pid` isn't `targetPID` (nothing is read then), a role or
    /// parent can't be read, the walk reaches the top or passes
    /// `maxDepth` elements, or the window's summary can't be read.
    public static func found<Node: AXWindowNode>(
        at element: Node, pid: Int32, targetPID: Int32
    ) -> ElementHit? {
        guard pid == targetPID else {
            return nil
        }

        var node = element
        for _ in 0..<maxDepth {
            switch node.role() {
            case menuRole:
                return .menu
            case windowRole, sheetRole:
                return node.summary().map(ElementHit.window)
            case nil:
                return nil
            default:
                guard let parent = node.parent() else {
                    return nil
                }
                node = parent
            }
        }
        return nil
    }
}

/// A window's frame with its corners rounded to `cornerRadius` points: in
/// a corner, only the part within the arc counts. The radius is cut to
/// half of each side.
struct RoundedFrame: Equatable, Sendable {
    /// The frame, in global points.
    let frame: Rect

    /// The corners' radius, in points.
    let cornerRadius: Double

    /// Whether `point` lies on it: within the frame, its right and bottom
    /// edges outside, and within the arc in a corner.
    func contains(_ point: Point) -> Bool {
        guard point.x >= minX, point.x < maxX, point.y >= minY, point.y < maxY else {
            return false
        }
        guard let centre = arcCentre(near: point) else {
            return true
        }
        return distance(point, centre) <= radius
    }

    /// `point` kept on it: limited to the frame's last whole point on each
    /// side, then, in a corner beyond the arc, moved toward the arc's
    /// centre to a point inside it.
    ///
    /// ```
    ///  ╭──────────╮
    ///  │          │●  ← (2000, y) becomes (maxX − 1, y)
    ///  │          │
    ///  ╰──────────╯
    ///            ●   ← past the corner: onto the arc, one point inside
    /// ```
    func clamped(_ point: Point) -> Point {
        let boxed = Point(
            x: min(max(point.x, minX), max(maxX - 1, minX)),
            y: min(max(point.y, minY), max(maxY - 1, minY)))
        guard let centre = arcCentre(near: boxed) else {
            return boxed
        }

        let away = distance(boxed, centre)
        guard away > radius else {
            return boxed
        }

        let scale = max(radius - 1, 0) / away
        return Point(
            x: centre.x + (boxed.x - centre.x) * scale, y: centre.y + (boxed.y - centre.y) * scale)
    }

    private var minX: Double { frame.origin.x }
    private var minY: Double { frame.origin.y }
    private var maxX: Double { frame.origin.x + frame.size.width }
    private var maxY: Double { frame.origin.y + frame.size.height }

    // The corner radius, at most half of each side.
    private var radius: Double {
        min(cornerRadius, frame.size.width / 2, frame.size.height / 2)
    }

    // The centre of the arc of the corner `point` lies in; nil when it
    // lies in none, or the corners aren't rounded.
    private func arcCentre(near point: Point) -> Point? {
        let radius = radius
        guard radius > 0 else {
            return nil
        }

        let x: Double
        if point.x < minX + radius {
            x = minX + radius
        } else if point.x > maxX - radius {
            x = maxX - radius
        } else {
            return nil
        }

        let y: Double
        if point.y < minY + radius {
            y = minY + radius
        } else if point.y > maxY - radius {
            y = maxY - radius
        } else {
            return nil
        }
        return Point(x: x, y: y)
    }

    private func distance(_ point: Point, _ other: Point) -> Double {
        let across = point.x - other.x
        let down = point.y - other.y
        return (across * across + down * down).squareRoot()
    }
}

extension FocusReport {
    /// What a check found before any was made: nothing focused.
    static let unchecked = FocusReport(state: .notFocused, match: nil)

    /// How round, in points, a panel's or sheet's corners are taken to be
    /// when a drag is kept on it: about macOS 26's. Neither Accessibility
    /// nor the window server reports a window's corner radius.
    static let panelCornerRadius = 26.0

    /// Where a press may land, given `hit`, the window the window
    /// server's own hit test finds at the press's point
    /// (`WindowFocusing.window(at:)`), while the picture shows `content`
    /// and the capture leaves out the app's windows `leftOut`; nil when it
    /// may not. The part returned is where the button's drags and release
    /// are kept.
    ///
    /// The window server passes the press through windows that let it
    /// through, such as the Dock's and the pointer's, and through a
    /// fixed-size window's transparent corners, as it would the posted
    /// press. A resizable window's corners and a band about 4 pt outside
    /// its edges are its resize area: a press there goes to that window,
    /// and a drag from there resizes it. It may land on:
    /// - the shared window, unless the picture shows the Open or Save
    ///   panel, where the window is only a backdrop;
    /// - the panel or a sheet matched with the window (by number, or by
    ///   frame when Accessibility gave none), resize area included;
    /// - another window of the app the picture shows (not in `leftOut`),
    ///   within its frame, only where `element`, asking Accessibility what
    ///   lies there, finds a menu in a window at the pop-up menu level or
    ///   above, or an element whose window or sheet, past any popover, is
    ///   one of those by number. Web content reports an element with ARIA
    ///   role "menu" as a menu too, so a menu found lower is no menu.
    ///   Outside its frame the press would resize the window, whatever
    ///   Accessibility finds beneath.
    ///
    /// Another app's window, at any level, never takes it, nor does any
    /// other window of the app (another document, the Fonts panel, an
    /// always-on-top window). `element` is asked only for the app's other
    /// windows that hold the point, so a press on the shared window or a
    /// matched one sends the app no message.
    func pressArea(
        of hit: WindowHit, showing content: PictureContent, leftOut: [UInt32],
        target: FocusTarget, asking element: () async -> ElementHit?
    ) async -> RoundedFrame? {
        guard let window = hit.window, window.ownerPID == target.pid else {
            return nil
        }

        if window.windowID == target.windowID {
            return content == .window ? RoundedFrame(frame: window.frame, cornerRadius: 0) : nil
        }

        if isMatched(window.windowID, at: window.frame, showing: content) {
            return RoundedFrame(frame: window.frame, cornerRadius: Self.panelCornerRadius)
        }

        let frame = RoundedFrame(frame: window.frame, cornerRadius: 0)
        guard frame.contains(hit.point), !leftOut.contains(window.windowID) else {
            return nil
        }

        switch await element() {
        case .menu:
            return window.layer >= WindowLevel.popUpMenu ? frame : nil
        case .window(let found):
            guard let number = found.windowID,
                content == .window && number == target.windowID
                    || isMatched(number, at: found.frame, showing: content)
            else {
                return nil
            }
            return frame
        case nil:
            return nil
        }
    }

    // Whether window `windowID` at `frame` is the panel or a sheet matched
    // with the shared window: any match while the picture shows the
    // window, only a panel's while it shows the panel.
    private func isMatched(
        _ windowID: UInt32, at frame: Rect, showing content: PictureContent
    ) -> Bool {
        guard let match, content == .window || match.kind == .panel else {
            return false
        }
        return match.contains(windowID, at: frame)
    }
}
