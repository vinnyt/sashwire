import SashwireCore

/// Where the window list stands with Sashwire.app.
enum PickerStatus: Equatable, Sendable {
    /// No list has arrived yet.
    case reading

    /// A list arrived.
    case listed

    /// Sashwire.app refused the list, with this message.
    case refused(String)
}

/// What the session does after a picker command.
enum PickerOutcome: Equatable, Sendable {
    /// Draws the picker again.
    case redraw

    /// Ends the session: prefix `q`.
    case quit

    /// Leaves the pane: Esc with no window to go back to, or Ctrl-C. The
    /// session closes the pane, and in the last pane ends
    /// (`ShowFlow.closePane(_:)`).
    case leave

    /// Opens the key help.
    case help

    /// Shows the window.
    case show(ResolvedWindow)

    /// Shows the window the person agreed, in the ask, to bring onto the
    /// Mac's screen.
    case bringHere(ResolvedWindow)

    /// Opens the list of installed apps.
    case openLaunchList
}

/// The window picker's state: the windows listed, the filter and the
/// selection, what the header and banner say, and the window to go back
/// to. No terminal, no I/O.
///
/// The app names, titles, notice and refusal it puts on its page come from
/// other apps; `PickerText` fits them where it draws them.
struct WindowPicker {
    /// How often the CLI asks for the list while the picker is up.
    static let refreshInterval: Duration = .seconds(2)

    /// The header's title.
    static let title = "Sashwire — pick a window"

    /// The banner until the first list arrives.
    static let reading = "Reading windows…"

    /// The banner when the filter keeps no window.
    static let noMatch = "No windows match"

    /// The Launch… row's text.
    static let launchLabel = "Launch…"

    /// Marks a window that can be shown but takes no input.
    private static let viewOnly = "view only"

    /// What joins the mark to the title.
    private static let markJoin = " · "

    /// The footer when Esc quits.
    static let quitFooter = "↑↓ move · Enter show · Esc quit · Ctrl-] ? keys"

    /// The footer when Esc goes back to a window.
    static let backFooter = "↑↓ move · Enter show · Esc back · Ctrl-] ? keys"

    /// The notice when a chosen window has no room to show.
    static let tooSmall = "The terminal is too small to show a window."

    /// What follows the title in the notice when the shown window closed.
    static let closedSuffix = " closed"

    /// The windows and the filter, then the Launch… row, which every
    /// filter keeps.
    private(set) var list = PickList<WindowRow>(pinned: .launch)

    /// Whether the list arrived, or was refused.
    private(set) var status = PickerStatus.reading

    /// Shown in place of the header until the next command; a setup
    /// notice (`PickerNotice.Kind.setup`) also ends at the next list
    /// answer.
    private(set) var notice: PickerNotice?

    /// The window the picker was opened over, which Esc goes back to; nil
    /// once a list arrives without it.
    var returnWindow: ResolvedWindow?

    /// The tagged window the header asks about, shown by Enter; nil when
    /// no ask is open. While one is open its row is the one selected.
    private(set) var asking: ResolvedWindow?

    /// The header's counts, for example `1 app · 1 window`.
    static func counts(apps: Int, windows: Int) -> String {
        counted(apps, "app", "apps") + " · " + counted(windows, "window", "windows")
    }

    /// The notice when the shown window closed, for example
    /// `Safari — GitHub closed`. A long title is cut first, so `closed`
    /// shows whenever the header has room for it.
    static func closedNotice(_ title: String) -> PickerNotice {
        PickerNotice(text: title, suffix: closedSuffix)
    }

    /// Lists the windows of `apps`, in order. The window to go back to is
    /// taken as `apps` list it now, its app's windows and its title with
    /// it, so going back counts new windows from this list. When it isn't
    /// among them it has closed, so from then on Esc ends the run in one
    /// pane and closes the pane beside others. The ask stays on its row as
    /// listed now (`openAsk(_:)`), its text following the window's place, or
    /// closes when no row asks. A setup notice ends: setup is done.
    mutating func listed(_ apps: [AppEntry]) {
        status = .listed
        list.setItems(WindowRow.rows(apps))
        returnWindow = returnWindow.flatMap { Self.relisted($0, in: apps) }
        openAsk(asking)
        endSetupNotice()
    }

    // `window` as `apps` list it, found by its id; nil when it isn't there.
    private static func relisted(_ window: ResolvedWindow, in apps: [AppEntry])
        -> ResolvedWindow?
    {
        for app in apps {
            if let entry = app.windows.first(where: { $0.id == window.window.id }) {
                return ResolvedWindow(app: app, window: entry)
            }
        }
        return nil
    }

    /// Replaces the window rows with Sashwire.app's `message` until a list
    /// comes; the Launch… row stays, with the message wrapped after it. A
    /// setup notice ends, so the refusal shows once, in place of the rows.
    /// The ask closes with its row.
    mutating func refused(_ message: String) {
        status = .refused(message)
        list.setItems([])
        asking = nil
        endSetupNotice()
    }

    // Ends the notice if it is a setup notice: a list answer says what is
    // true now.
    private mutating func endSetupNotice() {
        if notice?.kind == .setup {
            notice = nil
        }
    }

    /// Shows `notice` in place of the header until the next command; a
    /// setup notice also ends at the next list answer (`notice`). The ask
    /// closes: the notice takes its place.
    mutating func note(_ notice: PickerNotice) {
        self.notice = notice
        asking = nil
    }

    /// Carries out `command` on a terminal of `terminalRows` rows. Every
    /// command first clears the notice and closes the ask, then edits the
    /// list if it is a filter edit or a move; showing a tagged window asks
    /// first (`asked(_:of:open:)`).
    mutating func handle(_ command: PickerCommand, terminalRows: Int) -> PickerOutcome {
        let open = asking
        asking = nil
        notice = nil
        edit(command, terminalRows: terminalRows)
        return asked(outcome(command, terminalRows: terminalRows), of: command, open: open)
    }

    // `outcome`, what `command` did, with the ask. With an ask open
    // (`open`), Enter shows its window, agreed, and Esc closes it.
    // Otherwise a show of a tagged window asks about it (`openAsk(_:)`),
    // unless it is the window asked about, clicked: that shows it,
    // agreed. Only here is a show agreed, so Esc back to a window listed
    // on screen shows it without agreement, and the app decides; Esc back
    // to a tagged one no row shows changes nothing.
    private mutating func asked(
        _ outcome: PickerOutcome, of command: PickerCommand, open: ResolvedWindow?
    ) -> PickerOutcome {
        if let open, command == .choose {
            return .bringHere(open)
        }
        if open != nil, command == .back {
            return .redraw
        }
        guard case .show(let window) = outcome, window.window.place != nil else {
            return outcome
        }

        if window.window.id == open?.window.id {
            return .bringHere(window)
        }

        openAsk(window)
        return .redraw
    }

    // Opens the ask about `window` on its row as listed now, and selects
    // that row, so Enter shows the window highlighted. When no row shows
    // it, the filter hiding it or the list lacking it, or it is listed on
    // screen, no ask is open and the selection stays.
    private mutating func openAsk(_ window: ResolvedWindow?) {
        asking = nil
        let key = window.map { WindowRowKey.window($0.window.id) }
        guard let index = list.rows.firstIndex(where: { $0.key == key }),
            let listed = list.rows[index].window, listed.window.place != nil
        else {
            return
        }

        list.select(index)
        asking = listed
    }

    /// The page to draw on a terminal of `terminalRows` rows, scrolled to
    /// show the selection.
    mutating func page(terminalRows: Int) -> PickerPage {
        let banner = banner
        list.scroll(toShow: visibleRows(terminalRows, banner: banner))
        // An open ask takes the header, in its window's place as listed now.
        let header = asking.flatMap { $0.window.place.map(PlaceText.ask) } ?? notice
        return PickerPage(
            title: Self.title, counts: headerCounts, notice: header, query: list.query,
            banner: banner, refusal: refusal, lines: list.rows.map(Self.line),
            selected: list.selected == nil ? nil : list.selectedIndex, top: list.top,
            footer: returnWindow == nil ? Self.quitFooter : Self.backFooter)
    }

    /// `count` and the noun, singular for one.
    private static func counted(_ count: Int, _ singular: String, _ plural: String) -> String {
        "\(count) \(count == 1 ? singular : plural)"
    }

    /// The dim line above the rows: reading, or no match.
    private var banner: String? {
        switch status {
        case .reading:
            return Self.reading
        case .refused:
            return nil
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

    /// The windows and apps the filter keeps, apps told apart by pid;
    /// empty until a list arrives.
    private var headerCounts: String {
        guard status == .listed else {
            return ""
        }

        let windows = list.rows.compactMap(\.window)
        let apps = Set(windows.map(\.app.pid))
        return Self.counts(apps: apps.count, windows: windows.count)
    }

    /// Edits the filter or moves the selection; other commands leave the
    /// list alone.
    private mutating func edit(_ command: PickerCommand, terminalRows: Int) {
        switch command {
        case .type(let text):
            list.type(text)
        case .deleteBackward:
            list.deleteBackward()
        case .clearQuery:
            list.clearQuery()
        case .move, .pageUp, .pageDown, .first, .last:
            move(command, terminalRows: terminalRows)
        case .choose, .click, .back, .quit, .interrupt, .help, .pane:
            return
        }
    }

    /// What the session does after `command`; list edits redraw.
    private mutating func outcome(_ command: PickerCommand, terminalRows: Int) -> PickerOutcome {
        switch command {
        case .choose:
            return chosen
        case .click(let row):
            return clicked(row, terminalRows: terminalRows)
        case .back:
            return returnWindow.map(PickerOutcome.show) ?? .leave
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

    /// Enter: shows the selected window, or opens the launch list from the
    /// Launch… row.
    private var chosen: PickerOutcome {
        list.selected?.outcome ?? .redraw
    }

    /// Rows a page of the list shows, at least one.
    private func visibleRows(_ terminalRows: Int, banner: String?) -> Int {
        max(PickerText.listRows(terminalRows: terminalRows, banner: banner != nil), 1)
    }

    /// Selects the line on screen `row`, as drawn, and chooses it; a click
    /// off the lines chooses nothing.
    private mutating func clicked(_ row: Int, terminalRows: Int) -> PickerOutcome {
        let shown = page(terminalRows: terminalRows)
        guard let index = PickerText.lineIndex(atScreenRow: row, page: shown, rows: terminalRows)
        else {
            return .redraw
        }

        list.select(index)
        return chosen
    }

    /// Moves the selection; a page is the rows the list shows.
    private mutating func move(_ command: PickerCommand, terminalRows: Int) {
        let pageRows = visibleRows(terminalRows, banner: banner)
        switch command {
        case .move(let offset):
            list.move(by: offset)
        case .pageUp:
            list.move(by: -pageRows)
        case .pageDown:
            list.move(by: pageRows)
        case .first:
            list.moveToFirst()
        case .last:
            list.moveToLast()
        default:
            break
        }
    }

    /// A row's line: the app name, then the window's title, left empty
    /// when blank (`TerminalText.isBlank`) so the app name shows alone. An
    /// app Sashwire may not control has `view only` before the title,
    /// where a long title can't push it out.
    private static func line(_ row: WindowRow) -> PickerLine {
        switch row {
        case .window(let resolved):
            let title = resolved.window.title
            let shown = TerminalText.isBlank(title) ? [] : [title]
            let mark = resolved.app.control == .denied ? [viewOnly] : []
            let tag = resolved.window.place.map(PlaceText.tag) ?? ""
            return PickerLine(
                primary: resolved.app.name, secondary: (mark + shown).joined(separator: markJoin),
                style: .plain, tag: tag)
        case .launch:
            return PickerLine(primary: launchLabel, secondary: "", style: .plain)
        }
    }
}

extension WindowRow {
    /// The row's window; `nil` for the Launch… row.
    fileprivate var window: ResolvedWindow? {
        guard case .window(let resolved) = self else {
            return nil
        }

        return resolved
    }

    /// What choosing the row does.
    fileprivate var outcome: PickerOutcome {
        switch self {
        case .window(let resolved):
            return .show(resolved)

        case .launch:
            return .openLaunchList
        }
    }
}
