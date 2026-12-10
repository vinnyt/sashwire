import Foundation

@testable import SashwireCore

// Helpers the input parser's suites share. `parse` and `feed` give the
// parser's output in fixture notation (`InputNotation`); `esc` only builds
// input.

/// The output for `bytes`, fed to a new parser in one piece and flushed.
func parse(_ bytes: [UInt8]) -> String {
    var parser = TerminalInputParser()
    return InputNotation.describe(parser.feed(Data(bytes)) + parser.flush())
}

/// The output for `text`'s UTF-8 bytes, fed in one piece and flushed.
func parse(_ text: String) -> String {
    parse(Array(text.utf8))
}

/// The output of one `feed` of `bytes`.
func feed(_ parser: inout TerminalInputParser, _ bytes: [UInt8]) -> String {
    InputNotation.describe(parser.feed(Data(bytes)))
}

/// The output of one `feed` of `text`'s UTF-8 bytes.
func feed(_ parser: inout TerminalInputParser, _ text: String) -> String {
    feed(&parser, Array(text.utf8))
}

/// ESC, then `text`.
func esc(_ text: String) -> String {
    "\u{1B}" + text
}
