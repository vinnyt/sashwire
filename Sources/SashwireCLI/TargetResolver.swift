import SashwireCore

/// The window a `show` target names, with the app it belongs to.
public struct ResolvedWindow: Equatable, Sendable {
    /// The app that owns the window.
    public let app: AppEntry

    /// The window to show.
    public let window: WindowEntry

    private static let titleSeparator = " — "

    /// The pane title, for example `Safari — GitHub`, or just `Safari` when
    /// the window's title is blank (`TerminalText.isBlank(_:)`). Raw text
    /// from other apps: whoever prints it must pass it through
    /// `TerminalText.fitted(_:toCells:)`.
    public var title: String {
        if TerminalText.isBlank(window.title) {
            return app.name
        }

        return app.name + Self.titleSeparator + window.title
    }
}

/// Finds the window a `show` target names in a list from Sashwire.app.
public enum TargetResolver {
    /// Returns the window `target` names in `apps`.
    ///
    /// A window id must match exactly. An app name matches in any case; the
    /// first matching app, in list order, that has a window on screen wins,
    /// and its first window on screen is chosen. A window id of a window
    /// that isn't on screen fails with `.windowAway`. Fails with
    /// `.noSuchWindow` or `.noSuchApp` when nothing matches.
    public static func resolve(
        _ target: ShowTarget,
        in apps: [AppEntry]
    ) -> Result<ResolvedWindow, CLIFailure> {
        switch target {
        case .windowID(let windowID):
            return window(windowID, in: apps)

        case .appName(let name):
            return firstWindow(ofAppNamed: name, in: apps)
        }
    }

    private static func window(
        _ windowID: UInt32,
        in apps: [AppEntry]
    ) -> Result<ResolvedWindow, CLIFailure> {
        for app in apps {
            if let window = app.windows.first(where: { $0.id == windowID }) {
                // Only a window on screen can be shown by id.
                if window.place != nil {
                    return .failure(.windowAway(windowID))
                }

                return .success(ResolvedWindow(app: app, window: window))
            }
        }
        return .failure(.noSuchWindow(windowID))
    }

    private static func firstWindow(
        ofAppNamed name: String,
        in apps: [AppEntry]
    ) -> Result<ResolvedWindow, CLIFailure> {
        let wanted = name.lowercased()
        for app in apps where app.name.lowercased() == wanted {
            if let window = app.windows.first(where: { $0.place == nil }) {
                return .success(ResolvedWindow(app: app, window: window))
            }
        }
        return .failure(.noSuchApp(name))
    }
}
