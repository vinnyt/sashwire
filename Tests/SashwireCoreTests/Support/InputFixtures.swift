import Foundation
import Testing

/// One fixture row: bytes a terminal sent, and what the parser makes of
/// them after the bytes are fed in one piece and flushed.
struct InputFixture: CustomTestStringConvertible {
    /// The fixture file the row is in.
    let file: String

    /// What the bytes are, in words.
    let label: String

    /// The bytes, decoded from the row.
    let bytes: Data

    /// The parser's output, in `InputNotation`.
    let expected: String

    var testDescription: String {
        "\(file): \(label)"
    }
}

/// A fixture file that is missing or has a malformed line.
struct InputFixtureError: Error, CustomStringConvertible {
    /// The fixture file.
    let file: String

    /// The line at fault, from 1; `nil` when the file is missing.
    let line: Int?

    /// What is wrong.
    let reason: String

    var description: String {
        guard let line else {
            return "\(file): \(reason)"
        }
        return "\(file):\(line): \(reason)"
    }
}

/// Rows of real terminal captures and protocol specs, in
/// `Fixtures/Input/*.tsv`.
///
/// The format, UTF-8: lines starting with `#` and empty lines are skipped,
/// and the first line is `# source:` naming the terminal, its version, the
/// client OS and the date, or the spec. Each other line is a row of three
/// fields separated by one TAB, never trimmed: label, bytes, expected
/// (`InputNotation`). In bytes, `\e` is ESC, `\\` is a backslash and `\xNN`
/// is any byte (two lowercase hex digits); other printable ASCII stands for
/// itself.
enum InputFixtures {
    /// Every fixture file.
    static let files = [
        "ghostty-1.4.0-macos-kitty.tsv",
        "ghostty-1.4.0-macos-legacy.tsv",
        "ghostty-1.4.0-macos-mouse.tsv",
        "kitty-keyboard-spec.tsv",
        "xterm-spec.tsv",
    ]

    private static let directory = "Fixtures/Input"
    private static let sourcePrefix = "# source:"
    private static let fieldCount = 3

    /// Space to `~`: the bytes a field may hold as themselves.
    private static let printableASCII: ClosedRange<UInt32> = 0x20...0x7E

    private static let lowercaseHex = Array("0123456789abcdef".unicodeScalars)

    /// The rows in `text`, the contents of `file`.
    static func parse(_ text: String, file: String) throws -> [InputFixture] {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard let first = lines.first, first.hasPrefix(sourcePrefix) else {
            throw InputFixtureError(file: file, line: 1, reason: "no \(sourcePrefix) line first")
        }
        var fixtures: [InputFixture] = []
        for (index, line) in lines.enumerated() where !line.isEmpty && !line.hasPrefix("#") {
            fixtures.append(try row(line, file: file, line: index + 1))
        }
        return fixtures
    }

    /// The rows of `file`, from the test bundle.
    static func load(_ file: String) throws -> [InputFixture] {
        guard
            let url = Bundle.module.url(
                forResource: file, withExtension: nil, subdirectory: directory)
        else {
            throw InputFixtureError(file: file, line: nil, reason: "not in the test bundle")
        }
        return try parse(String(contentsOf: url, encoding: .utf8), file: file)
    }

    /// The rows of every file that loads. `fixturesLoad` reports the rest.
    static func all() -> [InputFixture] {
        files.flatMap { (try? load($0)) ?? [] }
    }

    /// The names of the `.tsv` files in the test bundle's fixture
    /// directory, sorted, whether listed in `files` or not.
    static func bundledFiles() -> [String] {
        let urls = Bundle.module.urls(forResourcesWithExtension: "tsv", subdirectory: directory)
        return (urls ?? []).map(\.lastPathComponent).sorted()
    }

    private static func row(_ text: Substring, file: String, line: Int) throws -> InputFixture {
        let fields = text.split(separator: "\t", omittingEmptySubsequences: false)
        guard fields.count == fieldCount else {
            throw InputFixtureError(
                file: file, line: line, reason: "\(fields.count) fields, not \(fieldCount)")
        }
        guard let bytes = bytes(fields[1]) else {
            throw InputFixtureError(file: file, line: line, reason: "bytes aren't in the notation")
        }
        return InputFixture(
            file: file, label: String(fields[0]), bytes: bytes, expected: String(fields[2]))
    }

    /// The bytes a bytes field stands for, or `nil` if it breaks the notation.
    private static func bytes(_ field: Substring) -> Data? {
        var bytes: [UInt8] = []
        var scalars = field.unicodeScalars.makeIterator()
        while let scalar = scalars.next() {
            if scalar == "\\" {
                guard let byte = escaped(&scalars) else {
                    return nil
                }
                bytes.append(byte)
                continue
            }
            guard printableASCII.contains(scalar.value) else {
                return nil
            }
            bytes.append(UInt8(scalar.value))
        }
        return Data(bytes)
    }

    /// The byte after a backslash: `e`, `\` or `xNN`.
    private static func escaped(_ scalars: inout Substring.UnicodeScalarView.Iterator) -> UInt8? {
        switch scalars.next() {
        case "e":
            return 0x1B
        case "\\":
            return UInt8(ascii: "\\")
        case "x":
            guard let high = hexDigit(scalars.next()), let low = hexDigit(scalars.next()) else {
                return nil
            }
            return high << 4 | low
        default:
            return nil
        }
    }

    /// A lowercase hex digit's value.
    private static func hexDigit(_ scalar: Unicode.Scalar?) -> UInt8? {
        guard let scalar, let index = lowercaseHex.firstIndex(of: scalar) else {
            return nil
        }
        return UInt8(index)
    }
}
