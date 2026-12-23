import SashwireCore

/// One window as Accessibility reports it, read an attribute at a time so
/// that `PanelMatching` reads only what it needs. SashwireMac reads an
/// app's windows through it; tests use fakes.
public protocol AXWindowNode {
    /// Its frame, title and window server number; nil when its frame or
    /// title can't be read.
    func summary() -> WindowSummary?

    /// Its role (`kAXRoleAttribute`), such as `AXWindow` or `AXSheet`; nil
    /// when it can't be read.
    func role() -> String?

    /// Its identifier (`kAXIdentifierAttribute`), such as `open-panel`;
    /// nil when it has none or it can't be read.
    func identifier() -> String?

    /// Its parent (`kAXParentAttribute`): for a sheet, the window it is
    /// attached to. Nil when it can't be read.
    func parent() -> Self?
}

/// The reads that decide whether the shared window, or the panel or sheet
/// shown with it, has the focus (`PanelMatching`). Each is made only when
/// the decision needs it, so a check that finds the shared window focused
/// makes few.
public protocol FocusReads {
    /// A window of the app, as Accessibility reports it.
    associatedtype Window: AXWindowNode

    /// The frontmost app's process ID.
    func frontmost() -> AXRead<Int32>

    /// The shared window as the window server reports it.
    func shared() -> TargetWindow

    /// The shared window's app's focused window.
    func focusedWindow() -> AXRead<Window>

    /// The app's on-screen windows in the window server's list.
    func appWindows() -> [ScreenWindow]

    /// The frames of the displays, in global points.
    func displays() -> [Rect]
}

/// What has the shared app's focus and is shown with the shared window:
/// the app's Open or Save panel, or sheets of the shared window.
public struct PanelMatch: Equatable, Sendable {
    /// Which it is.
    public enum Kind: Equatable, Sendable {
        /// The app's Open or Save panel, with any sheet hanging from it:
        /// shown alone over the dimmed window.
        case panel

        /// A sheet of the shared window, with any sheet hanging from it:
        /// shown with the window.
        case sheet
    }

    /// Which process draws the controls of a panel or sheet, and takes
    /// their input.
    public enum Host: Equatable, Sendable {
        /// The app itself.
        case app

        /// The one macOS runs every app's Open and Save panels in.
        case panelService
    }

    /// Which it is.
    public let kind: Kind

    /// Which process takes the input of the window with the focus.
    public let host: Host

    /// Their frames in global points: the focused window first, then each
    /// window it hangs from, up to the panel, or up to but not including
    /// the shared window.
    public let frames: [Rect]

    /// The window server numbers of the windows at `frames`, in the same
    /// order; nil where Accessibility gave none.
    public let windowIDs: [UInt32?]

    /// `frames` of `kind`, numbered `windowIDs` in the same order; a
    /// number missing at the end is unknown, and one past the frames is
    /// ignored. A `.panel` is always the panel service's; a sheet is
    /// `host`'s.
    public init(kind: Kind, frames: [Rect], windowIDs: [UInt32?] = [], host: Host = .app) {
        self.kind = kind
        self.host = kind == .panel ? .panelService : host
        self.frames = frames
        self.windowIDs = frames.indices.map { windowIDs.indices.contains($0) ? windowIDs[$0] : nil }
    }
}

extension PanelMatch {
    /// Whether window `windowID` at `frame` is one of the matched windows:
    /// by number where Accessibility gave one, else by frame, within
    /// `WindowMatching.frameTolerance`.
    func contains(_ windowID: UInt32, at frame: Rect) -> Bool {
        zip(frames, windowIDs).contains { matched, number in
            Self.isSame(windowID, frame, as: number, matched)
        }
    }

    /// Whether each matched window is one of `windows`, as `contains`
    /// matches them.
    func isEachListed(in windows: [(windowID: UInt32, frame: Rect)]) -> Bool {
        zip(frames, windowIDs).allSatisfy { matched, number in
            windows.contains { Self.isSame($0.windowID, $0.frame, as: number, matched) }
        }
    }

    // Whether window `windowID` at `frame` is the matched window numbered
    // `number` (nil: unknown) at `matched`.
    private static func isSame(
        _ windowID: UInt32, _ frame: Rect, as number: UInt32?, _ matched: Rect
    ) -> Bool {
        guard let number else {
            return PanelMatching.sameFrame(matched, frame)
        }
        return number == windowID
    }
}

/// Decides which window of the shared app joins the shared window's
/// picture and takes its input: only the app's focused window, when it is
/// the app's Open or Save panel or a sheet of the shared window, or a
/// sheet hanging from one of those, such as a "Replace?" alert on a Save
/// sheet. Every other window of the app, such as another document, an
/// inspector, an About panel or an alert for another document, stays out.
///
/// An Open or Save panel is a window (role `AXWindow`) whose identifier is
/// `open-panel` or `save-panel`: the `accessibilityIdentifier` AppKit
/// gives every `NSOpenPanel` and `NSSavePanel`, which AppKit answers
/// `kAXIdentifierAttribute` with (NSAccessibilityProtocols.h). A sheet is
/// role `AXSheet`, and its parent is the window it is attached to. Each
/// window must also be one of the app's on-screen windows in the window
/// server's list, by number where Accessibility gives one, else by frame
/// within `WindowMatching.frameTolerance`, so the app's capture has its
/// pixels (a panel another process draws isn't), and on the display
/// showing most of the shared window.
public enum PanelMatching {
    // The most windows that hang together: a sheet on a sheet of the
    // shared window, or on a sheet of a panel.
    private static let maxChain = 3

    // Accessibility's values for the attributes read (AXRoleConstants.h).
    private static let windowRole = "AXWindow"
    private static let sheetRole = "AXSheet"

    // The identifiers of AppKit's Open and Save panels.
    private static let panelIdentifiers: Set = ["open-panel", "save-panel"]

    /// The panel or sheets shown with the shared window, read through
    /// `reads` without the frontmost app; nil when none is, as when the
    /// focused window is the shared one or couldn't be read, or the shared
    /// window's frame is unknown.
    public static func match<Reads: FocusReads>(_ reads: Reads) -> PanelMatch? {
        let shared = reads.shared()
        guard case .value(let window) = reads.focusedWindow(), let summary = window.summary(),
            !isShared(summary, shared)
        else {
            return nil
        }
        return match(window, summary, shared: shared, reads: reads)
    }

    /// Whether a press can go to the shared window of app `targetPID` now,
    /// as `reads` find it. The focused window is read once. When it is the
    /// shared window, or there is none, `WindowMatching.state` decides and
    /// nothing more is read. Otherwise a matched panel or sheet
    /// (`match(_:)`) is `.focused` when the app is frontmost and
    /// `.panelBehind` otherwise, even when the frontmost app couldn't be
    /// read; with none, `.notFocused`.
    public static func focus<Reads: FocusReads>(targetPID: Int32, reads: Reads) -> FocusReport {
        let frontmost = reads.frontmost()
        let shared = reads.shared()
        let (window, summary) = summarised(reads.focusedWindow())
        let state = WindowMatching.state(
            frontmost: frontmost, targetPID: targetPID, target: shared, focused: summary)
        guard state != .focused, let window, case .value(let own) = summary,
            !isShared(own, shared), let match = match(window, own, shared: shared, reads: reads)
        else {
            return FocusReport(state: state, match: nil)
        }

        let panelState: FocusState = frontmost == .value(targetPID) ? .focused : .panelBehind
        return FocusReport(state: panelState, match: match)
    }

    // The focused window and its summary, read once; a window whose
    // summary can't be read is a failed read.
    private static func summarised<Window: AXWindowNode>(_ focused: AXRead<Window>)
        -> (Window?, AXRead<WindowSummary>)
    {
        switch focused {
        case .value(let window):
            return (window, window.summary().map { .value($0) } ?? .failed)
        case .noValue:
            return (nil, .noValue)
        case .failed:
            return (nil, .failed)
        }
    }

    // The match for focused `window`, whose summary is `summary` and which
    // isn't the shared window: its chain, once each window of it is
    // listed and on the shared window's display. The list and the displays
    // are read only for a chain.
    private static func match<Reads: FocusReads>(
        _ window: Reads.Window, _ summary: WindowSummary, shared: TargetWindow, reads: Reads
    ) -> PanelMatch? {
        guard let sharedFrame = shared.frame, let found = chain(from: window, summary, shared)
        else {
            return nil
        }

        let listed = reads.appWindows().map { ($0.windowID, $0.frame) }
        guard found.isEachListed(in: listed) else {
            return nil
        }

        let displays = reads.displays()
        guard let display = displayShowingMost(of: sharedFrame, among: displays),
            found.frames.allSatisfy({ displayShowingMost(of: $0, among: displays) == display })
        else {
            return nil
        }
        return found
    }

    // `window` and each window it hangs from, while each is a sheet, up to
    // an Open or Save panel (included) or the shared window (left out);
    // nil when it ends anywhere else, or runs past `maxChain` windows.
    private static func chain<Window: AXWindowNode>(
        from window: Window, _ summary: WindowSummary, _ shared: TargetWindow
    ) -> PanelMatch? {
        var windows = [summary]
        var node = window
        var host = PanelMatch.Host.app
        while windows.count <= maxChain {
            switch node.role() {
            case windowRole:
                return isSystemPanel(node) ? matched(.panel, windows, host: .panelService) : nil
            case sheetRole:
                // A Save sheet, or an alert hanging from one.
                if isSystemPanel(node) {
                    host = .panelService
                }
                guard let parent = node.parent(), let attached = parent.summary() else {
                    return nil
                }

                if isShared(attached, shared) {
                    return matched(.sheet, windows, host: host)
                }
                windows.append(attached)
                node = parent
            default:
                return nil
            }
        }
        return nil
    }

    // Whether `window` is one of AppKit's Open and Save panels.
    private static func isSystemPanel(_ window: some AXWindowNode) -> Bool {
        window.identifier().map(panelIdentifiers.contains) ?? false
    }

    // Whether `window` is the shared window, by `WindowMatching`'s raise
    // rule: the same number when known, else frame and title.
    private static func isShared(_ window: WindowSummary, _ shared: TargetWindow) -> Bool {
        WindowMatching.raiseTarget(target: shared, windows: .value([window])) != nil
    }

    // The match of `kind` for `windows`, with their frames and numbers,
    // whose input `host` takes.
    private static func matched(
        _ kind: PanelMatch.Kind, _ windows: [WindowSummary], host: PanelMatch.Host
    ) -> PanelMatch {
        PanelMatch(
            kind: kind, frames: windows.map(\.frame), windowIDs: windows.map(\.windowID),
            host: host)
    }

    // Whether `frame` and `other` are the same within
    // `WindowMatching.frameTolerance`: `WindowMatching.index`'s frame rule,
    // with no titles to compare.
    fileprivate static func sameFrame(_ frame: Rect, _ other: Rect) -> Bool {
        WindowMatching.index(of: frame, title: nil, in: [WindowSummary(frame: other, title: nil)])
            != nil
    }

    // The index of the display showing the largest part of `frame`, the
    // first on a tie; nil when none shows any of it.
    private static func displayShowingMost(of frame: Rect, among displays: [Rect]) -> Int? {
        var best: (index: Int, area: Double)?
        for (index, display) in displays.enumerated() {
            let area = overlapArea(frame, display)
            guard area > 0, area > best?.area ?? 0 else {
                continue
            }
            best = (index, area)
        }
        return best?.index
    }

    // The area `first` and `second` share; 0 when they don't overlap or
    // either isn't finite (NaN compares false).
    private static func overlapArea(_ first: Rect, _ second: Rect) -> Double {
        let width =
            min(first.origin.x + first.size.width, second.origin.x + second.size.width)
            - max(first.origin.x, second.origin.x)
        let height =
            min(first.origin.y + first.size.height, second.origin.y + second.size.height)
            - max(first.origin.y, second.origin.y)
        guard width > 0, height > 0 else {
            return 0
        }
        return width * height
    }
}
