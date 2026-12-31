import SashwireCore

// 4,096 windows with 4,096-byte titles can't fit one control message
// (1 MiB), all the less as JSON writes a control character in 6 bytes
// (`\u001b`), so a hostile app could make listing fail. When the list is
// too large, strings are cut, never windows:
//
//     bytes = skeleton (every string empty) + each string's JSON bytes
//
// The skeleton always fits: 4,096 windows, each in its own app and with
// a place, take about 0.5 MiB. Titles are cut first, all to the same cap,
// so titles already shorter keep their length. Only if titles alone can't
// make room, which takes dozens of apps with huge names, are app names
// and bundle IDs cut the same way; `sashwire show` matches app names, and
// a normal name is far below the cap. Every cut keeps each window's place.
//
// The string sizes are estimated, so the guarantee doesn't rest on the
// estimate: each result is encoded with the real `WireEncoder` first. If
// it is still too large, titles are dropped and names cut evenly; if that
// is too large too, every string is dropped, leaving the skeleton.
extension CatalogFilter {
    // Bytes one scalar takes inside a JSON string, by some estimate.
    typealias ScalarCost = (Unicode.Scalar) -> Int

    // Bytes a JSON escape with one backslash takes, such as `\"`.
    private static let shortEscapeBytes = 2

    // Most bytes a C0 control character takes in JSON, as in `\u001b`.
    private static let controlEscapeBytes = 6

    // A cap that cuts nothing.
    private static let noCap = Int.max

    // `apps` with strings cut, if needed, so their `.listReply` fits one
    // control message, header and the largest request id included, as
    // the real encoder says.
    // `estimate` only chooses the cuts; tests pass one that undercounts.
    static func fittedToControlMessage(_ apps: [AppEntry], estimate: ScalarCost = jsonBytes)
        -> [AppEntry]
    {
        let skeleton = apps.map(emptied)
        let budget =
            WireLimits.maxControlBytes - (encodedBytes(skeleton) ?? WireLimits.maxControlBytes)

        let evenCut = evenlyCut(apps, budget: budget, estimate: estimate)
        if fitsControlMessage(evenCut) {
            return evenCut
        }

        // The estimate fell short: drop titles, then cut names evenly.
        let untitled = evenlyCut(apps.map(withoutTitles), budget: budget, estimate: estimate)
        if fitsControlMessage(untitled) {
            return untitled
        }

        return skeleton
    }

    // The largest `cap` such that `costs`, each cut to at most `cap`, sum
    // to at most `budget` (≥ 0); `noCap` when they fit whole. For example,
    // costs 10, 50 and 100 in a budget of 100 give 45: 10 + 45 + 45.
    static func cap(_ costs: [Int], budget: Int) -> Int {
        let sorted = costs.sorted()
        var remaining = budget
        for (index, cost) in sorted.enumerated() {
            let share = remaining / (sorted.count - index)
            if cost > share {
                return share
            }
            remaining -= cost
        }
        return noCap
    }

    // Bytes `scalar` takes inside a JSON string as `JSONEncoder` writes
    // it: `"`, `\` and `/` take 2; a C0 control character at most 6 (some
    // take 2, such as `\n`); anything else its UTF-8 bytes. Never less than
    // the encoder writes, which CatalogFilterTests checks against
    // `JSONEncoder` itself.
    static func jsonBytes(_ scalar: Unicode.Scalar) -> Int {
        switch scalar {
        case "\"", "\\", "/":
            shortEscapeBytes
        case "\u{00}"..."\u{1F}":
            controlEscapeBytes
        default:
            UTF8.width(scalar)
        }
    }

    // `apps` with strings cut so that, by `estimate`, they fit `budget`
    // bytes beyond the skeleton: titles evenly first; names and bundle IDs
    // evenly only when titles alone can't make room.
    private static func evenlyCut(_ apps: [AppEntry], budget: Int, estimate: ScalarCost)
        -> [AppEntry]
    {
        let names = apps.flatMap { [$0.name, $0.bundleID] }.map { bytes($0, estimate) }
        let titles = apps.flatMap(\.windows).map { bytes($0.title, estimate) }
        let nameBytes = names.reduce(0, +)
        guard nameBytes + titles.reduce(0, +) > budget else {
            return apps
        }

        let titleBudget = budget - nameBytes
        let titleCap = cap(titles, budget: max(titleBudget, 0))
        let nameCap = titleBudget >= 0 ? noCap : cap(names, budget: budget)
        return apps.map { cut($0, names: nameCap, titles: titleCap, estimate: estimate) }
    }

    // Whether `.listReply` of `apps` takes at most `maxControlBytes` bytes
    // on the wire, whatever request it answers.
    private static func fitsControlMessage(_ apps: [AppEntry]) -> Bool {
        guard let bytes = encodedBytes(apps) else {
            return false
        }

        return bytes <= WireLimits.maxControlBytes
    }

    // The bytes `.listReply` of `apps` takes on the wire, header included,
    // or nil when the encoder refuses it as too large. It names the
    // largest id, the longest one, so the list fits any reply.
    private static func encodedBytes(_ apps: [AppEntry]) -> Int? {
        guard let segments = try? WireEncoder.encode(.listReply(.largest, apps)) else {
            return nil
        }

        return segments.reduce(0) { $0 + $1.count }
    }

    // `app` with every title empty; each window keeps its place.
    private static func withoutTitles(_ app: AppEntry) -> AppEntry {
        let windows = app.windows.map { window in
            WindowEntry(
                id: window.id, title: "", width: window.width, height: window.height,
                place: window.place)
        }
        return AppEntry(
            pid: app.pid, bundleID: app.bundleID, name: app.name, windows: windows,
            control: app.control)
    }

    // `app` with every string empty; each window keeps its place.
    private static func emptied(_ app: AppEntry) -> AppEntry {
        AppEntry(
            pid: app.pid, bundleID: "", name: "", windows: withoutTitles(app).windows,
            control: app.control)
    }

    // `app` with its name and bundle ID cut to `nameCap` bytes, and its
    // titles to `titleCap`, by `estimate`; each window keeps its place.
    private static func cut(
        _ app: AppEntry,
        names nameCap: Int,
        titles titleCap: Int,
        estimate: ScalarCost
    ) -> AppEntry {
        let windows = app.windows.map { window in
            WindowEntry(
                id: window.id,
                title: prefix(of: window.title, costing: titleCap, estimate),
                width: window.width,
                height: window.height,
                place: window.place
            )
        }
        return AppEntry(
            pid: app.pid,
            bundleID: prefix(of: app.bundleID, costing: nameCap, estimate),
            name: prefix(of: app.name, costing: nameCap, estimate),
            windows: windows,
            control: app.control
        )
    }

    // The longest prefix of whole characters of `text` that takes at most
    // `cap` bytes by `estimate`, like `WireLimits.clampedForWire(_:)`.
    private static func prefix(of text: String, costing cap: Int, _ estimate: ScalarCost)
        -> String
    {
        guard bytes(text, estimate) > cap else {
            return text
        }

        var used = 0
        let kept = text.prefix { character in
            used += character.unicodeScalars.reduce(0) { $0 + estimate($1) }
            return used <= cap
        }
        return String(kept)
    }

    // The bytes `text` takes by `estimate`.
    private static func bytes(_ text: String, _ estimate: ScalarCost) -> Int {
        text.unicodeScalars.reduce(0) { $0 + estimate($1) }
    }
}
