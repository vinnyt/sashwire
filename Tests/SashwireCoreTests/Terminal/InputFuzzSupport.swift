import Foundation
import Testing

@testable import SashwireCore

// Feeding fuzz input to the parser, and checking what comes out against
// the parser's documented bounds with code of the tests' own.

/// What a parser made of input fed in bursts, each followed by a pause.
struct ParseRun: Equatable {
    /// Every event, with adjacent paste text merged: a paste's text comes
    /// out at the end of each read, so pieces split it differently.
    var events: [TerminalInput] = []

    /// `flushDelay` at the end of each burst, before any flush.
    var delays: [Duration?] = []
}

extension ParseRun {
    /// Feeds each of `bursts` to one new parser in its `pieces`. After
    /// each burst the person pauses: as ShowFlow does, the parser is
    /// flushed only if `flushDelay` is set. Expects, after every read, at
    /// most `maxSequenceBytes` held, and bytes held only while the parser
    /// waits; after each burst, nothing held and only valid events.
    init(feeding bursts: [[UInt8]], in pieces: [[Range<Int>]], note: String) {
        var parser = TerminalInputParser()
        var events: [TerminalInput] = []
        var delays: [Duration?] = []
        for (burst, cuts) in zip(bursts, pieces) {
            var burstEvents: [TerminalInput] = []
            for cut in cuts {
                burstEvents += parser.feed(Data(burst[cut]))
                Self.expectHeldWaits(parser, note: note)
            }
            delays.append(parser.flushDelay)
            if parser.flushDelay != nil {
                burstEvents += parser.flush()
            }
            #expect(parser.flushDelay == nil && parser.pendingByteCount == 0, "\(note)")

            let problems = burstEvents.flatMap(problems(in:)) + pasteProblems(burstEvents)
            #expect(problems.isEmpty, "\(note): \(problems)")
            events += burstEvents
        }
        self.init(events: Self.merged(events), delays: delays)
    }

    /// `events` with each run of adjacent paste texts joined into one.
    static func merged(_ events: [TerminalInput]) -> [TerminalInput] {
        events.reduce(into: []) { merged, event in
            if case .paste(.text(let next)) = event,
                case .paste(.text(let previous))? = merged.last
            {
                merged[merged.count - 1] = .paste(.text(previous + next))
            } else {
                merged.append(event)
            }
        }
    }

    /// The kinds of event the run holds.
    var kinds: Set<String> {
        Set(events.flatMap(eventKinds))
    }

    /// Every kind `kinds` can hold.
    static let allKinds: Set = [
        "key character", "key named", "key function", "key modifier", "key unmapped",
        "key press", "key repeated", "key release", "key tap",
        "mouse press", "mouse release", "mouse drag", "mouse move", "mouse wheel",
        "focus gained", "focus lost", "paste start", "paste text", "paste end",
        "graphics reply", "device attributes", "status report", "cell size", "keyboard flags",
        "mode report",
    ]

    /// After a read, at most `maxSequenceBytes` are held, and any only
    /// while `flushDelay` is set: the app flushes only then, so bytes held
    /// without it, such as a lone ESC, would never come out.
    private static func expectHeldWaits(_ parser: TerminalInputParser, note: String) {
        let held = parser.pendingByteCount
        guard held > TerminalInputParser.maxSequenceBytes || (held > 0 && parser.flushDelay == nil)
        else {
            return
        }

        Issue.record(
            "\(note): \(held) bytes held, flushDelay \(String(describing: parser.flushDelay))")
    }
}

/// The kinds `input` is: each key is a kind of key and an action.
private func eventKinds(_ input: TerminalInput) -> [String] {
    switch input {
    case .key(let press):
        ["key " + keyKind(press.key), "key \(press.action)"]
    case .mouse(let report):
        ["mouse " + mouseKind(report.action)]
    case .focus(let change):
        ["focus \(change)"]
    case .paste(let event):
        ["paste " + pasteKind(event)]
    case .graphicsReply:
        ["graphics reply"]
    case .deviceAttributes:
        ["device attributes"]
    case .statusReport:
        ["status report"]
    case .cellSize:
        ["cell size"]
    case .keyboardFlags:
        ["keyboard flags"]
    case .modeReport:
        ["mode report"]
    }
}

private func keyKind(_ key: TerminalKey) -> String {
    switch key {
    case .character:
        "character"
    case .named:
        "named"
    case .function:
        "function"
    case .modifier:
        "modifier"
    case .unmapped:
        "unmapped"
    }
}

private func mouseKind(_ action: MouseReportAction) -> String {
    switch action {
    case .press:
        "press"
    case .release:
        "release"
    case .motion(let button):
        button == nil ? "move" : "drag"
    case .wheel:
        "wheel"
    }
}

private func pasteKind(_ event: PasteEvent) -> String {
    switch event {
    case .started:
        "start"
    case .text:
        "text"
    case .ended:
        "end"
    }
}

// MARK: - Validity

/// The largest number of 9 digits, the parser's limit for every number.
private let maxNumber = 999_999_999

/// The largest position of 6 digits, the limit in a mouse report.
private let maxPosition = 999_999

/// The modifiers a mouse report can carry.
private let mouseModifiers: KeyModifiers = [.shift, .alt, .control]

/// Private-use code points: where Kitty keys Sashwire doesn't map live.
private let privateUse: [ClosedRange<UInt32>] = [
    0xE000...0xF8FF, 0xF_0000...0xF_FFFD, 0x10_0000...0x10_FFFD,
]

/// How `input` breaks the parser's documented bounds, if it does.
private func problems(in input: TerminalInput) -> [String] {
    switch input {
    case .key(let press):
        keyProblems(press)
    case .mouse(let report):
        breach(report.x, 0...maxPosition, "mouse x") + breach(report.y, 0...maxPosition, "mouse y")
            + (report.modifiers.isSubset(of: mouseModifiers) ? [] : ["mouse modifiers \(report)"])
    // Text may hold anything but the end marker, which `pasteProblems`
    // checks across a paste's pieces.
    case .paste(.text(let text)):
        text.isEmpty ? ["empty paste text"] : []
    case .graphicsReply(let id, let message):
        breach(Int(id), 1...maxNumber, "image id")
            + (message.unicodeScalars.allSatisfy(isPrintableASCII) ? [] : ["message \(message)"])
    case .cellSize(let width, let height):
        breach(width, 1...1_024, "cell width") + breach(height, 1...1_024, "cell height")
    case .keyboardFlags(let flags):
        breach(flags, 0...maxNumber, "keyboard flags")
    case .modeReport(let mode, _):
        breach(mode, 0...maxNumber, "mode")
    case .focus, .paste, .deviceAttributes, .statusReport:
        []
    }
}

/// A key's character and text have no controls; a function key is F1 to
/// F35; a modifier key is one modifier, not a lock; an unmapped code is
/// private use.
private func keyProblems(_ press: KeyPress) -> [String] {
    let text = press.text.unicodeScalars.contains(where: isControl) ? ["key text \(press)"] : []
    switch press.key {
    case .character(let scalar):
        return text + (isControl(scalar) ? ["key character \(press)"] : [])
    case .function(let number):
        return text + breach(number, 1...35, "function key")
    case .modifier(let modifier):
        return text
            + (InputRandom.heldModifiers.contains(modifier) ? [] : ["modifier key \(press)"])
    case .unmapped(let code):
        return text + (privateUse.contains { $0.contains(code) } ? [] : ["unmapped key \(press)"])
    case .named:
        return text
    }
}

/// The marker that ends a paste.
private let pasteEndMarker = Array("\u{1B}[201~".utf8)

/// A paste's events nest: start, text, end, with nothing else between,
/// and a paste a burst starts ends in it, at its flush at the latest. No
/// paste's text holds the end marker, even split across its pieces: the
/// paste ends there, and invalid UTF-8 between the marker's bytes is
/// U+FFFD, never dropped, so the bytes either side can't join.
private func pasteProblems(_ events: [TerminalInput]) -> [String] {
    var isOpen = false
    var text = ""
    var problems: [String] = []
    for event in events {
        switch (event, isOpen) {
        case (.paste(.started), false):
            isOpen = true
            text = ""
        case (.paste(.text(let piece)), true):
            text += piece
        case (.paste(.ended), true):
            isOpen = false
            if text.utf8.contains(pasteEndMarker) {
                problems.append("end marker in paste text \(String(reflecting: text))")
            }
        case (_, true):
            problems.append("\(event) inside a paste")
        case (.paste, false):
            problems.append("\(event) outside a paste")
        default:
            continue
        }
    }
    return isOpen ? problems + ["a paste that never ends"] : problems
}

/// C0, DEL or C1: never a key's character or text.
private func isControl(_ scalar: Unicode.Scalar) -> Bool {
    scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value)
}

private func isPrintableASCII(_ scalar: Unicode.Scalar) -> Bool {
    (0x20...0x7E).contains(scalar.value)
}
