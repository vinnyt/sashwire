import Foundation
import SashwireCore
import Testing

@testable import SashwireCLI

// The cells some terminal output touches, read the way a terminal would
// from the cursor at (0, 0), so a test can show that a pane's drawing
// stays inside the pane. Image deletes are listed too: they reach images
// wherever those are.
//
// It knows only what the CLI sends: cursor moves (`CSI r;c H`), erase
// line (`CSI 2 K`), clear screen (`CSI 2 J`), the alternate screen
// (`CSI ? 1049 h` and `l`, which touch every cell), SGR, Kitty graphics
// that place (`a=T`) or delete (`a=d,d=I` and `a=d,d=A`) images, and
// printable text; and, touching nothing, the queries, Kitty keyboard
// commands and private modes the session sends, each on an allow-list.
// Anything else is recorded as an issue, so no test passes because the
// reader skipped what it didn't know: an unknown mode, an image key the
// CLI doesn't send, or output between an image's chunks among them.
//
// Positions aren't clamped to the terminal: output aimed past its edge
// shows as cells outside it, which no pane holds.
struct DrawnCells {
    // One terminal cell, from (0, 0) at the top left.
    struct Cell: Hashable {
        let column: Int
        let row: Int
    }

    // Every cell the output wrote or erased.
    let cells: Set<Cell>

    // The ids of images deleted one by one (`a=d,d=I`), in order.
    let deletedIDs: [UInt32]

    // Whether the output deleted every image (`a=d,d=A`).
    let deletesEveryImage: Bool

    // Reads `output` on a terminal of `terminal`'s columns and rows.
    init(_ output: String, in terminal: TerminalSize) {
        var screen = Screen(terminal: terminal)
        screen.read(output)
        cells = screen.touched
        deletedIDs = screen.deletedIDs
        deletesEveryImage = screen.deletesEveryImage
    }

    // Reads `output` as UTF-8. Output that isn't is an issue, read as
    // nothing.
    init(_ output: Data, in terminal: TerminalSize) {
        guard let text = String(bytes: output, encoding: .utf8) else {
            Issue.record("the output isn't UTF-8")
            self.init("", in: terminal)
            return
        }
        self.init(text, in: terminal)
    }

    // Whether every touched cell is in `rect`; true when none is.
    func lie(in rect: CellRect) -> Bool {
        let columns = rect.column..<(rect.column + max(rect.columns, 0))
        let rows = rect.row..<(rect.row + max(rect.rows, 0))
        return cells.allSatisfy { columns.contains($0.column) && rows.contains($0.row) }
    }
}

// A terminal's cursor, and what output has done to its cells and images.
// Escape sequences are read by scalar, as a terminal reads them; only
// text between them is read by character, for its width.
private struct Screen {
    private typealias Scalars = Substring.UnicodeScalarView
    private typealias Keys = [Substring: Substring]

    private static let escape: Unicode.Scalar = "\u{1B}"

    // Final bytes of a control sequence (ECMA-48).
    private static let finalBytes: ClosedRange<UInt32> = 0x40...0x7E

    // How much of a sequence an issue shows.
    private static let shownLength = 40

    // Control sequences that draw nothing, which the session sends: the
    // status (DSR 5), cursor position (DSR 6) and device attributes (DA1)
    // queries, and the Kitty keyboard protocol's query and pop. Its push,
    // `CSI > flags u`, is read apart, for its number.
    private static let queries: Set<String> = ["5n", "6n", "c", "?u", "<u"]

    // The private modes the session sets and resets that draw nothing:
    // autowrap (7), the cursor (25), mouse reports (1000, 1002, 1006,
    // 1016), focus reports (1004), bracketed paste (2004) and synchronized
    // output (2026).
    private static let quietModes: Set<Int> = [7, 25, 1000, 1002, 1004, 1006, 1016, 2004, 2026]

    // xterm's alternate screen, which it clears as it enters it; leaving
    // it brings the main screen back. Either way every cell changes.
    private static let alternateScreen = 1049

    // The keys `KittyGraphics.transmitAndPlace` sends with an image's
    // first chunk.
    private static let placeKeys: Set<Substring> = [
        "a", "f", "o", "s", "v", "i", "p", "c", "r", "C", "q", "m",
    ]

    // What opens a Kitty graphics command: APC (`ESC _`), then `G`.
    private static let graphicsStart = "\u{1B}_G".unicodeScalars

    let terminal: TerminalSize
    private(set) var touched: Set<DrawnCells.Cell> = []
    private(set) var deletedIDs: [UInt32] = []
    private(set) var deletesEveryImage = false
    private var cursor = DrawnCells.Cell(column: 0, row: 0)

    // An image is being sent in chunks: its last command had `m=1`.
    private var chunksFollow = false

    init(terminal: TerminalSize) {
        self.terminal = terminal
    }

    mutating func read(_ output: String) {
        var rest = Substring(output).unicodeScalars
        while let first = rest.first {
            if chunksFollow, !Self.startsChunk(rest) {
                Issue.record("output between an image's chunks: \(Self.shown(rest))")
            }
            if first == Self.escape {
                rest = readEscape(rest.dropFirst())
                continue
            }
            let text = rest.prefix { $0 != Self.escape }
            write(Substring(text))
            rest = rest[text.endIndex...]
        }
        if chunksFollow {
            Issue.record("an image's chunks stop before its last one")
        }
    }

    // `rest` follows an ESC; returns what follows its sequence.
    private mutating func readEscape(_ rest: Scalars) -> Scalars {
        switch rest.first {
        case "["?:
            return readControl(rest.dropFirst())
        case "_"?:
            return readCommand(rest.dropFirst())
        default:
            Issue.record("an escape sequence the reader doesn't know: ESC \(Self.shown(rest))")
            return rest.dropFirst()
        }
    }

    // `rest` follows a CSI: parameters, then a final byte.
    private mutating func readControl(_ rest: Scalars) -> Scalars {
        guard let end = rest.firstIndex(where: { Self.finalBytes.contains($0.value) }) else {
            Issue.record("an unfinished control sequence: CSI \(Self.shown(rest))")
            return rest[rest.endIndex...]
        }
        control(Substring(rest[..<end]), final: rest[end])
        return rest[rest.index(after: end)...]
    }

    // `rest` follows an APC (`ESC _`): a command, then ST (`ESC \`).
    private mutating func readCommand(_ rest: Scalars) -> Scalars {
        guard let end = rest.firstIndex(of: Self.escape),
            rest[rest.index(after: end)...].first == "\\"
        else {
            Issue.record("an unfinished command: ESC _ \(Self.shown(rest))")
            return rest[rest.endIndex...]
        }
        graphics(Substring(rest[..<end]))
        return rest[rest.index(end, offsetBy: 2)...]
    }

    private mutating func control(_ parameters: Substring, final: Unicode.Scalar) {
        switch final {
        case "H":
            moveCursor(parameters)
        case "K" where parameters == "2":
            touch(columns: 0..<max(terminal.columns, 0), rows: cursor.row..<(cursor.row + 1))
        case "J" where parameters == "2":
            touchEveryCell()
        case "m" where Self.isNumbers(parameters):
            return  // SGR: colours and styles
        case "h", "l":
            mode(parameters, final: final)
        default:
            if !Self.drawsNothing(parameters, final: final) {
                Issue.record(
                    "a control sequence the reader doesn't know: CSI \(parameters)\(final)")
            }
        }
    }

    // `CSI ? n h` sets private mode n, and `CSI ? n l` resets it. Only
    // the alternate screen and `quietModes` are known, one at a time;
    // switching the screen touches every cell. Where the cursor goes then
    // doesn't matter: nothing drawn after it can touch a cell that wasn't.
    private mutating func mode(_ parameters: Substring, final: Unicode.Scalar) {
        guard Self.isPrivateMode(parameters), let mode = Int(parameters.dropFirst()),
            mode == Self.alternateScreen || Self.quietModes.contains(mode)
        else {
            Issue.record("a mode the reader doesn't know: CSI \(parameters)\(final)")
            return
        }
        if mode == Self.alternateScreen {
            touchEveryCell()
        }
    }

    // `CSI row ; column H`, counted from 1; a missing number or 0 is 1.
    private mutating func moveCursor(_ parameters: Substring) {
        let numbers = parameters.split(separator: ";", omittingEmptySubsequences: false)
            .map { $0.isEmpty ? 0 : Int($0) ?? -1 }
        guard numbers.count <= 2, numbers.allSatisfy({ $0 >= 0 }) else {
            Issue.record("a cursor move the reader doesn't know: CSI \(parameters)H")
            return
        }
        let row = numbers[0]
        let column = numbers.count > 1 ? numbers[1] : 0
        cursor = DrawnCells.Cell(column: max(column, 1) - 1, row: max(row, 1) - 1)
    }

    // A Kitty graphics command (`G`, keys, and a payload after `;`).
    private mutating func graphics(_ command: Substring) {
        guard command.first == "G" else {
            Issue.record("a command the reader doesn't know: \(command.prefix(Self.shownLength))")
            return
        }
        let control = command.dropFirst().prefix { $0 != ";" }
        let keys = Self.keys(control)
        switch keys["a"] {
        case "T"?:
            place(keys)
        case "d"?:
            delete(keys)
        case nil:
            continueImage(keys)
        default:
            Issue.record("a graphics command the reader doesn't know: \(control)")
        }
    }

    // `a=T`: an image over `c` × `r` cells from the cursor, which stays
    // where it is (`C=1`). It carries only `placeKeys`: any other, such as
    // an offset or a parent placement, would put it elsewhere.
    private mutating func place(_ keys: Keys) {
        guard Set(keys.keys).isSubset(of: Self.placeKeys) else {
            Issue.record("an image with a key the CLI doesn't send: \(keys)")
            return
        }
        let columns = keys["c"].flatMap { Int($0) } ?? 0
        let rows = keys["r"].flatMap { Int($0) } ?? 0
        guard columns > 0, rows > 0, keys["C"] == "1" else {
            Issue.record("an image whose cells the reader can't tell: \(keys)")
            return
        }
        touch(
            columns: cursor.column..<(cursor.column + columns),
            rows: cursor.row..<(cursor.row + rows))
        chunksFollow = keys["m"] == "1"
    }

    // A later chunk of the image being sent, which carries only `m` and
    // `q`.
    private mutating func continueImage(_ keys: Keys) {
        let isChunk = keys["m"] != nil && Set(keys.keys).isSubset(of: ["m", "q"])
        guard chunksFollow, isChunk else {
            Issue.record("a graphics command with no action: \(keys)")
            return
        }
        chunksFollow = keys["m"] == "1"
    }

    // `a=d`: by id (`d=I,i=n`), or every image (`d=A`).
    private mutating func delete(_ keys: Keys) {
        switch (keys["d"], keys["i"].flatMap { UInt32($0) }) {
        case ("A"?, _):
            deletesEveryImage = true
        case ("I"?, let id?):
            deletedIDs.append(id)
        default:
            Issue.record("a delete the reader doesn't know: \(keys)")
        }
    }

    // Printable text, each character over its cells from the cursor,
    // which moves past them. A joining character changes a cell before
    // the cursor instead (`join()`).
    private mutating func write(_ text: Substring) {
        for character in text {
            guard !character.unicodeScalars.contains(where: Self.isControl) else {
                Issue.record("a control character: \(String(character).debugDescription)")
                continue
            }
            guard !Self.joins(character) else {
                join()
                continue
            }
            let width = CellWidth.of(character)
            touch(
                columns: cursor.column..<(cursor.column + width),
                rows: cursor.row..<(cursor.row + 1))
            cursor = DrawnCells.Cell(column: cursor.column + width, row: cursor.row)
        }
    }

    // A joining character, such as a lone combining mark, VS16, an emoji
    // modifier or a spacing mark: xterm, Ghostty and kitty join it to the
    // cell left of the cursor, and kitty may join one at the first column
    // to the last cell of the row above. The cursor stays. At the
    // terminal's first cell there is none, so it touches nothing.
    private mutating func join() {
        if cursor.column > 0 {
            touched.insert(DrawnCells.Cell(column: cursor.column - 1, row: cursor.row))
            return
        }
        guard cursor.row > 0 else {
            return
        }
        touched.insert(DrawnCells.Cell(column: terminal.columns - 1, row: cursor.row - 1))
    }

    // Whether `character` joins the character before it: it extends a
    // grapheme cluster (a mark, VS16, an emoji modifier, ZWJ), so after
    // "a" the two are one character; or it takes no cells, as a zero-width
    // space does, which extends nothing. `CellWidth` counts some
    // extenders, such as VS16, as taking cells. A joiner is a character of
    // its own only at the start of the text between escape sequences.
    private static func joins(_ character: Character) -> Bool {
        ("a" + String(character)).count == 1 || CellWidth.of(character) == 0
    }

    private mutating func touchEveryCell() {
        touch(columns: 0..<max(terminal.columns, 0), rows: 0..<max(terminal.rows, 0))
    }

    private mutating func touch(columns: Range<Int>, rows: Range<Int>) {
        for row in rows {
            for column in columns {
                touched.insert(DrawnCells.Cell(column: column, row: row))
            }
        }
    }

    // The keys of a graphics command's control data, `key=value,…`.
    private static func keys(_ control: Substring) -> Keys {
        control.split(separator: ",").reduce(into: Keys()) { keys, pair in
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            keys[parts[0]] = parts.count > 1 ? parts[1] : ""
        }
    }

    // Whether `rest` starts with a graphics command that carries no
    // action, as an image's later chunks do.
    private static func startsChunk(_ rest: Scalars) -> Bool {
        guard rest.starts(with: graphicsStart) else {
            return false
        }
        let control = rest.dropFirst(graphicsStart.count).prefix { $0 != ";" && $0 != escape }
        return keys(Substring(control))["a"] == nil
    }

    // Whether `CSI parameters final` is one the session sends that draws
    // nothing: one of `queries`, or the Kitty keyboard protocol's push,
    // `CSI > flags u`.
    private static func drawsNothing(_ parameters: Substring, final: Unicode.Scalar) -> Bool {
        let pushesFlags =
            final == "u" && parameters.first == ">" && isDigits(parameters.dropFirst())
        return pushesFlags || queries.contains(String(parameters) + String(final))
    }

    private static func isNumbers(_ parameters: Substring) -> Bool {
        parameters.allSatisfy { $0 == ";" || ("0"..."9").contains($0) }
    }

    // Digits, at least one, and nothing else.
    private static func isDigits(_ parameters: Substring) -> Bool {
        !parameters.isEmpty && parameters.allSatisfy { ("0"..."9").contains($0) }
    }

    // `?` and one mode number.
    private static func isPrivateMode(_ parameters: Substring) -> Bool {
        parameters.first == "?" && isDigits(parameters.dropFirst())
    }

    private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.generalCategory == .control
    }

    // The start of `scalars`, with control characters escaped.
    private static func shown(_ scalars: Scalars) -> String {
        String(Substring(scalars.prefix(shownLength))).debugDescription
    }
}
