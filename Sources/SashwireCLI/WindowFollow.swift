import SashwireCore

/// Following the shown app's new window when the shown window closes, as
/// an app's start-up window gives way to its real one: TextEdit's Open
/// panel, Xcode's welcome window, a sign-in window.
///
/// After the window's first frame, the app's `.noSuchWindow` starts a
/// wait of up to `limit`. The session asks for the list at once and every
/// `interval`, one request at a time, and shows the first window of the
/// same app (pid) that wasn't among its windows in the list the show
/// started from and that no other pane shows. A list without the app
/// counts as no new window yet: Sashwire.app lists only apps with a
/// listable window, so an app between two windows looks the same as one
/// that quit. Once `limit` has passed, the picker opens with
/// `WindowPicker.closedNotice(_:)`.
///
///     GitHub closed, showing Untitled
///
/// The followed window's title row reads `notice(closed:showing:)` until
/// the first hint tick at least `noticeTime` after its first frame.
enum WindowFollow {
    /// How long after the close the session waits for the new window.
    static let limit: Duration = .seconds(2)

    /// How often the session asks for the list while it waits.
    static let interval: Duration = .milliseconds(250)

    /// The shortest time the follow notice is the title row after the
    /// followed window's first frame.
    static let noticeTime: Duration = .seconds(3)

    /// What joins the closed window's part of the notice to the shown
    /// window's, after `WindowPicker.closedSuffix`.
    static let showingJoin = ", showing "

    /// The follow notice: `closed closed, showing showing`. Both parts come
    /// from other apps: the title row fits the whole.
    static func notice(closed: String, showing: String) -> String {
        closed + WindowPicker.closedSuffix + showingJoin + showing
    }

    /// The follow notice for `closed` giving way to `shown`, each named by
    /// its title or, when that is blank (`TerminalText.isBlank(_:)`), its
    /// app's name.
    static func notice(_ closed: ResolvedWindow, _ shown: ResolvedWindow) -> String {
        notice(closed: name(of: closed), showing: name(of: shown))
    }

    /// The window to follow `closed` to in `apps`: the first window on
    /// screen of its app, by pid, whose id wasn't among the app's windows
    /// when the show started, nor in `skipping`, the windows other panes
    /// show. Nil when there is none yet, the app missing from `apps`
    /// included.
    static func newWindow(
        after closed: ResolvedWindow, in apps: [AppEntry], skipping: Set<UInt32> = []
    ) -> ResolvedWindow? {
        guard let app = apps.first(where: { $0.pid == closed.app.pid }) else {
            return nil
        }

        let passed = Set(closed.app.windows.map(\.id)).union(skipping)
        return app.windows.first { $0.place == nil && !passed.contains($0.id) }.map {
            ResolvedWindow(app: app, window: $0)
        }
    }

    /// Whether the wait is over at the follow's `ticks`-th tick.
    static func waitEnds(atTick ticks: Int) -> Bool {
        interval * ticks >= limit
    }

    /// Whether the follow notice ends at the `ticks`-th hint tick after the
    /// followed window's first frame. The pane's hint ticks keep their own
    /// pace, so the first may come at once: by the n-th, at least n − 1
    /// hint intervals have passed.
    static func noticeEnds(atTick ticks: Int) -> Bool {
        ShownWindow.hintInterval * (ticks - 1) >= noticeTime
    }

    // `window`'s name in the notice: its title, or its app's name when
    // the title is blank.
    private static func name(of window: ResolvedWindow) -> String {
        TerminalText.isBlank(window.window.title) ? window.app.name : window.window.title
    }
}

/// Where one show stands with following the app's new window
/// (`WindowFollow`); a show with neither has none.
enum FollowStage: Equatable, Sendable {
    /// The window closed after its first frame, and the session waits for
    /// the app's new window. `ticks` counts the follow's ticks since
    /// the close.
    case waiting(ticks: Int)

    /// The window was followed to: its title row reads `notice` until it
    /// ends. `ticks` counts the hint's ticks since the window's first
    /// frame.
    case followed(notice: String, ticks: Int)
}
