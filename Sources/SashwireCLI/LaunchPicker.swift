import SashwireCore

/// Where the launch list stands with Sashwire.app.
enum LaunchStatus: Equatable, Sendable {
    /// No list of installed apps has arrived yet.
    case reading

    /// A list arrived.
    case listed

    /// Sashwire.app refused the list, with this message.
    case refused(String)

    /// The app was chosen and its launch waits for an answer.
    case starting(InstalledApp)
}

/// What the session does after a launch-list command.
enum LaunchOutcome: Equatable, Sendable {
    /// Draws the launch list again.
    case redraw

    /// Ends the session: prefix `q`.
    case quit

    /// Leaves the pane: Ctrl-C. The session closes the pane, and in the
    /// last pane ends (`ShowFlow.closePane(_:)`).
    case leave

    /// Opens the key help.
    case help

    /// Goes back to the window list.
    case back

    /// Starts the app.
    case start(InstalledApp)
}

/// A row of the launch list: an installed app, and whether another
/// installed app has its name.
struct AppRow: PickRow, Equatable {
    /// The app the row starts.
    let app: InstalledApp

    /// Whether another installed app has the same name, ignoring case. Such
    /// a row also shows its bundle's file name and folder.
    let isDuplicate: Bool

    /// The bundle the row starts.
    var key: LaunchTarget {
        app.target
    }

    /// A row matches its app's name or its bundle's file name.
    func matches(_ query: String) -> Bool {
        PickerFilter.matches(query, in: [app.name, app.fileName])
    }

    /// One row per app of `apps`, in the order given.
    static func rows(_ apps: [InstalledApp]) -> [AppRow] {
        let counts = apps.reduce(into: [String: Int]()) { counts, app in
            counts[app.name.lowercased(), default: 0] += 1
        }
        return apps.map { app in
            AppRow(app: app, isDuplicate: counts[app.name.lowercased(), default: 0] > 1)
        }
    }
}

/// The launch list's state: the installed apps, the filter and the
/// selection, what the header and banner say, and the app starting. No
/// terminal, no I/O.
///
/// The app names, file names, notice and refusal it puts on its page come
/// from other apps or bundles; `PickerText` fits them where it draws them.
struct LaunchPicker {
    /// The header's title.
    static let title = "Launch an app"

    /// The banner until the list of installed apps arrives.
    static let reading = "Reading apps…"

    /// The banner when the filter keeps no app.
    static let noMatch = "No apps match"

    /// The key hint.
    static let footer = "↑↓ move · Enter start · Esc back · Ctrl-] ? keys"

    /// The installed apps and the filter.
    private(set) var list = PickList<AppRow>()

    /// Whether the list arrived or was refused, or an app is starting.
    private(set) var status = LaunchStatus.reading

    /// Shown in place of the header until the next command.
    private(set) var notice: String?

    /// The bundle of the app starting, nil while none starts.
    var startingTarget: LaunchTarget? {
        guard case .starting(let app) = status else {
            return nil
        }

        return app.target
    }

    /// The header's counts, for example `1 app`.
    static func counts(_ apps: Int) -> String {
        "\(apps) \(apps == 1 ? "app" : "apps")"
    }

    /// The starting app's banner and row, for example `Starting Notes…`.
    static func starting(_ name: String) -> String {
        "Starting \(name)…"
    }

    /// The bundle of an app whose name another app shares, for example
    /// `Xcode-beta.app · /Applications`.
    static func detail(_ fileName: String, _ folder: AppFolder) -> String {
        "\(fileName) · \(folder.displayPath)"
    }

    /// Lists `apps`, in order.
    mutating func listed(_ apps: [InstalledApp]) {
        status = .listed
        list.setItems(AppRow.rows(apps))
    }

    /// Replaces the rows with Sashwire.app's `message`, wrapped.
    mutating func refused(_ message: String) {
        status = .refused(message)
        list.setItems([])
    }

    /// Shows the launch's failure `message` in place of the header until
    /// the next command; the app starting no longer is.
    mutating func failed(_ message: String) {
        notice = message
        guard case .starting = status else {
            return
        }

        status = .listed
    }

    /// Shows `message`, the CLI's own words, in place of the header until
    /// the next command; an app starting goes on starting.
    mutating func note(_ message: String) {
        notice = message
    }

    /// Carries out `command` on a terminal of `terminalRows` rows. Every
    /// command first clears the notice, then edits the list if it is a
    /// filter edit or a move.
    mutating func handle(_ command: PickerCommand, terminalRows: Int) -> LaunchOutcome {
        notice = nil
        edit(command, terminalRows: terminalRows)
        return outcome(command, terminalRows: terminalRows)
    }

    /// The page to draw on a terminal of `terminalRows` rows, scrolled to
    /// show the selection. The notice is plain text, with no suffix.
    mutating func page(terminalRows: Int) -> PickerPage {
        let banner = banner
        list.scroll(toShow: visibleRows(terminalRows, banner: banner))
        return PickerPage(
            title: Self.title, counts: headerCounts, notice: notice.map { PickerNotice(text: $0) },
            query: list.query, banner: banner, refusal: refusal, lines: list.rows.map(line),
            selected: list.selected == nil ? nil : list.selectedIndex, top: list.top,
            footer: Self.footer)
    }

    /// The dim line above the rows: reading, the app starting, or no
    /// match. The app starting shows there too, so a filter that hides its
    /// row never hides the start.
    private var banner: String? {
        switch status {
        case .reading:
            return Self.reading
        case .refused:
            return nil
        case .starting(let app):
            return Self.starting(app.name)
        case .listed:
            return list.matchCount == 0 ? Self.noMatch : nil
        }
    }

    /// Sashwire.app's refusal of the list, drawn wrapped after the rows;
    /// nil while it isn't refused.
    private var refusal: String? {
        guard case .refused(let message) = status else {
            return nil
        }

        return message
    }

    /// The apps the filter keeps; empty until a list arrives.
    private var headerCounts: String {
        switch status {
        case .reading, .refused:
            return ""
        case .listed, .starting:
            return Self.counts(list.matchCount)
        }
    }

    /// Edits the filter or moves the selection; other commands leave the
    /// list alone. A page is the rows the list shows.
    private mutating func edit(_ command: PickerCommand, terminalRows: Int) {
        switch command {
        case .type(let text):
            list.type(text)
        case .deleteBackward:
            list.deleteBackward()
        case .clearQuery:
            list.clearQuery()
        case .move(let offset):
            list.move(by: offset)
        case .pageUp:
            list.move(by: -visibleRows(terminalRows, banner: banner))
        case .pageDown:
            list.move(by: visibleRows(terminalRows, banner: banner))
        case .first:
            list.moveToFirst()
        case .last:
            list.moveToLast()
        case .choose, .click, .back, .quit, .interrupt, .help, .pane:
            return
        }
    }

    /// What the session does after `command`; list edits redraw.
    private mutating func outcome(_ command: PickerCommand, terminalRows: Int) -> LaunchOutcome {
        switch command {
        case .choose:
            return startSelected()
        case .click(let row):
            return clicked(row, terminalRows: terminalRows)
        case .back:
            return .back
        case .quit:
            return .quit
        case .interrupt:
            return .leave
        case .help:
            return .help
        case .type, .deleteBackward, .clearQuery, .move, .pageUp, .pageDown, .first, .last,
            .pane:
            return .redraw
        }
    }

    /// Enter: starts the selected app; nothing while one is starting or
    /// when no row is selected.
    private mutating func startSelected() -> LaunchOutcome {
        guard status == .listed, let app = list.selected?.app else {
            return .redraw
        }

        status = .starting(app)
        return .start(app)
    }

    /// Selects the line on screen `row`, as drawn, and chooses it; a click
    /// off the lines chooses nothing.
    private mutating func clicked(_ row: Int, terminalRows: Int) -> LaunchOutcome {
        let shown = page(terminalRows: terminalRows)
        guard let index = PickerText.lineIndex(atScreenRow: row, page: shown, rows: terminalRows)
        else {
            return .redraw
        }

        list.select(index)
        return startSelected()
    }

    /// Rows a page of the list shows, at least one.
    private func visibleRows(_ terminalRows: Int, banner: String?) -> Int {
        max(PickerText.listRows(terminalRows: terminalRows, banner: banner != nil), 1)
    }

    /// A row's line: the app name, or `starting(name)` for the app
    /// starting; a duplicate also shows its bundle, dim.
    private func line(_ row: AppRow) -> PickerLine {
        let app = row.app
        let primary = status == .starting(app) ? Self.starting(app.name) : app.name
        guard row.isDuplicate else {
            return PickerLine(primary: primary, secondary: "", style: .plain)
        }

        let secondary = Self.detail(app.fileName, app.folder)
        return PickerLine(primary: primary, secondary: secondary, style: .dimDetail)
    }
}
