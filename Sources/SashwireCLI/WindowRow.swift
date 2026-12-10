import SashwireCore

/// What identifies a window-list row across refreshes.
enum WindowRowKey: Hashable, Sendable {
    /// A window, by its id.
    case window(UInt32)

    /// The Launch… row.
    case launch
}

/// A row of the picker's window list: a window of a running app, or the
/// Launch… row that opens the list of installed apps.
enum WindowRow: PickRow, Equatable {
    /// A window and the app it belongs to.
    case window(ResolvedWindow)

    /// The Launch… row.
    case launch

    /// The window's id, or `.launch`.
    var key: WindowRowKey {
        switch self {
        case .window(let resolved):
            return .window(resolved.window.id)

        case .launch:
            return .launch
        }
    }

    /// A window row matches its app name or its title. The Launch… row is
    /// listed whatever the filter, so it matches every query.
    func matches(_ query: String) -> Bool {
        switch self {
        case .window(let resolved):
            return PickerFilter.matches(query, in: [resolved.app.name, resolved.window.title])

        case .launch:
            return true
        }
    }

    /// One row per window of `apps`, in list order: the apps in the order
    /// given, each app's windows in catalog order.
    static func rows(_ apps: [AppEntry]) -> [WindowRow] {
        apps.flatMap { app in
            app.windows.map { .window(ResolvedWindow(app: app, window: $0)) }
        }
    }
}
