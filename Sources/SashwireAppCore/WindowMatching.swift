import SashwireCore

/// One window of an app, as Accessibility reports it.
public struct WindowSummary: Equatable, Sendable {
    /// The window's frame, in global points.
    public let frame: Rect

    /// The window's title; `nil` when it has none or it couldn't be read.
    public let title: String?

    /// The window's window server number; `nil` when it couldn't be read.
    public let windowID: UInt32?

    /// Creates a summary from a window's frame, title and number.
    public init(frame: Rect, title: String?, windowID: UInt32? = nil) {
        self.frame = frame
        self.title = title
        self.windowID = windowID
    }
}

/// The shared window, as the window server reports it.
public struct TargetWindow: Equatable, Sendable {
    /// The window's window server number.
    public let windowID: UInt32

    /// The window's frame, in global points; `nil` when it couldn't be read.
    public let frame: Rect?

    /// The window's title; `nil` when it has none or it couldn't be read.
    public let title: String?

    /// Creates the shared window from its number, frame and title.
    public init(windowID: UInt32, frame: Rect?, title: String?) {
        self.windowID = windowID
        self.frame = frame
        self.title = title
    }
}

/// Whether the shared window can take a press now.
public enum FocusState: Equatable, Sendable {
    /// Its app is frontmost and the shared window, or the panel or sheet
    /// shown with it (`PanelMatching`), is its focused window.
    case focused

    /// The panel or sheet shown with the shared window is its app's
    /// focused window, but the app isn't frontmost. Making the app
    /// frontmost is enough; raising the shared window would cover the
    /// panel.
    case panelBehind

    /// Anything else, including an answer that couldn't be read.
    case notFocused
}

/// How raising the shared window went. A raise is never trusted: the
/// focus check that follows decides.
public enum RaiseResult: Equatable, Sendable {
    /// Its app was made frontmost and the window was raised.
    case raised

    /// None of its app's windows is the shared one.
    case notFound

    /// Accessibility failed or timed out.
    case failed
}

/// The outcome of one Accessibility attribute read.
public enum AXRead<Value> {
    /// The attribute's value.
    case value(Value)

    /// The app answered that there is none.
    case noValue

    /// An error or a timeout.
    case failed
}

extension AXRead: Equatable where Value: Equatable {}

extension AXRead: Sendable where Value: Sendable {}

/// The outcome of one Accessibility write or action.
public enum AXStep: Equatable, Sendable {
    /// The app accepted it.
    case succeeded

    /// An error or a timeout.
    case failed
}

/// Decides, from raw Accessibility outcomes, which window is the shared one
/// and whether it is focused. A window whose window server number
/// Accessibility gives is the shared one exactly when the numbers are
/// equal; one whose number is unknown is matched by frame and title. It
/// fails closed: an answer that couldn't be read never counts as focused.
/// Titles are compared with an empty title counting as none.
///
/// Known limit: windows whose numbers are unknown, with the same frame and
/// the same title, such as two native tabs showing the same document name,
/// can't be told apart.
public enum WindowMatching {
    /// The most, in points, each of a frame's origin and size may differ
    /// from the shared window's and still match. Accessibility and the
    /// window server can round a frame differently.
    public static let frameTolerance = 1.0

    /// The index of the shared window in `windows`, among those whose
    /// frame matches `frame`. A shared window with a title is only the
    /// first of them titled `title`: another, such as a sibling tab with
    /// its frame, is never raised, since the focus check needs the title
    /// too. An untitled shared window is the first untitled match, else
    /// the first match. `nil` when none qualifies.
    public static func index(of frame: Rect, title: String?, in windows: [WindowSummary]) -> Int? {
        let matches = windows.indices.filter { matching(windows[$0].frame, frame) }
        let sameTitled = matches.first { sameTitle(windows[$0].title, title) }
        guard known(title) == nil else {
            return sameTitled
        }
        return sameTitled ?? matches.first
    }

    /// Whether the shared window `target`, in the app `targetPID`, is
    /// focused: its app is frontmost and its focused window is the shared
    /// one, or the app answers that it has no focused window. A focused
    /// window with a known number is the shared one exactly when it has
    /// `target`'s number, whatever its frame and title. One whose number is
    /// unknown must have `target`'s frame (within `frameTolerance`) and
    /// title; the title check keeps a native tab, which shares its window's
    /// frame, from counting. A failed read is not focused; nor is an unknown
    /// target frame, unless a known number decides.
    public static func state(
        frontmost: AXRead<Int32>, targetPID: Int32, target: TargetWindow,
        focused: AXRead<WindowSummary>
    ) -> FocusState {
        guard frontmost == .value(targetPID) else {
            return .notFocused
        }

        // A known number decides alone: an Accessibility title can differ
        // from the window server's, such as by a subtitle (CAS-66).
        if case .value(let window) = focused, let number = window.windowID {
            return number == target.windowID ? .focused : .notFocused
        }
        guard let targetFrame = target.frame else {
            return .notFocused
        }

        switch focused {
        case .value(let window):
            let isShared =
                matching(window.frame, targetFrame) && sameTitle(window.title, target.title)
            return isShared ? .focused : .notFocused
        case .noValue:
            // An app with no focused window takes keys as its frontmost app.
            return .focused
        case .failed:
            return .notFocused
        }
    }

    /// The index in the app's `windows` of the shared window to raise: the
    /// first with `target`'s number, else the `index(of:title:in:)` match
    /// among those whose number is unknown. A window with another known
    /// number is never raised. `nil` when the windows couldn't be read or
    /// none qualifies, or when no number matches and `target`'s frame is
    /// unknown.
    public static func raiseTarget(target: TargetWindow, windows: AXRead<[WindowSummary]>)
        -> Int?
    {
        guard case .value(let list) = windows else {
            return nil
        }
        if let numbered = list.firstIndex(where: { $0.windowID == target.windowID }) {
            return numbered
        }
        guard let frame = target.frame else {
            return nil
        }

        // Matched among the unnumbered windows, then mapped back to `list`.
        let unnumbered = list.indices.filter { list[$0].windowID == nil }
        let found = index(of: frame, title: target.title, in: unnumbered.map { list[$0] })
        return found.map { unnumbered[$0] }
    }

    /// The result of a raise from its steps: making the app frontmost,
    /// raising the window and making it main. A failed main step is
    /// ignored, since the focus check that follows decides.
    public static func raiseResult(frontmost: AXStep, raise: AXStep, main _: AXStep)
        -> RaiseResult
    {
        guard frontmost == .succeeded, raise == .succeeded else {
            return .failed
        }
        return .raised
    }

    /// Whether two titles are the same, an empty title counting as none.
    private static func sameTitle(_ title: String?, _ other: String?) -> Bool {
        known(title) == known(other)
    }

    /// `title`, or `nil` when it is missing or empty.
    private static func known(_ title: String?) -> String? {
        guard let title, !title.isEmpty else {
            return nil
        }
        return title
    }

    /// Whether `frame`'s origin and size are each within `frameTolerance`
    /// of `target`'s. A coordinate that isn't finite never matches.
    private static func matching(_ frame: Rect, _ target: Rect) -> Bool {
        let differences = [
            frame.origin.x - target.origin.x, frame.origin.y - target.origin.y,
            frame.size.width - target.size.width, frame.size.height - target.size.height,
        ]
        // NaN compares false, so a frame that isn't finite fails here.
        return differences.allSatisfy { abs($0) <= frameTolerance }
    }
}
