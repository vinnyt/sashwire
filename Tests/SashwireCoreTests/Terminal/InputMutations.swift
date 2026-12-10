import Foundation

@testable import SashwireCore

// Random changes to valid terminal input, and noise, for the input fuzz
// tests. Changes favour the bytes the parser acts on.
extension InputRandom {
    // `bytes` with one to three random changes.
    mutating func mutatedInput(_ bytes: [UInt8]) -> [UInt8] {
        var mutant = bytes
        for _ in 0..<int(in: 1...3) {
            mutant = element(inputMutations)(mutant, &self)
        }
        return mutant
    }

    // Up to 32 bytes, about half of them bytes the parser acts on.
    mutating func noise() -> [UInt8] {
        array(0...32) { $0.syntaxOrAnyByte() }
    }

    fileprivate mutating func syntaxOrAnyByte() -> UInt8 {
        chance(50) ? element(syntaxBytes) : integer()
    }

    // A random index of `bytes`, which must not be empty.
    fileprivate mutating func index(in bytes: [UInt8]) -> Int {
        int(in: 0...bytes.count - 1)
    }

    // A random non-empty range of `bytes`, which must not be empty.
    fileprivate mutating func slice(of bytes: [UInt8]) -> Range<Int> {
        let start = index(in: bytes)
        return start..<int(in: start + 1...bytes.count)
    }
}

/// Bytes that open, steer or end sequences, digits and separators, and
/// bytes that start, continue or break UTF-8.
private let syntaxBytes =
    Array("[O_]P\\;:<>?$~-=0129uMmctnyAZIGi".utf8)
    + [
        InputRandom.escapeByte, 0x00, 0x03, 0x07, 0x18, 0x1A, 0x7F, 0x80, 0x9B, 0xC3, 0xE2, 0xF0,
        0xF4, 0xFF,
    ]

private typealias InputMutation = @Sendable ([UInt8], inout InputRandom) -> [UInt8]

private let inputMutations: [InputMutation] = [
    flipBit, setSyntaxByte, insertSyntaxByte, deleteByte, replaceDigits, cut, splice, insertNoise,
    duplicateSlice,
]

/// Numbers at and past the parser's limits, and ones that aren't numbers.
private let hostileNumbers =
    [
        "", "0", "00", "-1", "-", "256", "257", "1024", "1025", "999999", "1000000", "999999999",
        "1000000000", "4294967296", "9223372036854775808", "1114111", "1114112",
    ] + [String(repeating: "9", count: 300)]

private func setSyntaxByte(_ bytes: [UInt8], _ random: inout InputRandom) -> [UInt8] {
    setByte(bytes, &random, from: syntaxBytes)
}

private func insertSyntaxByte(_ bytes: [UInt8], _ random: inout InputRandom) -> [UInt8] {
    insertByte(bytes, &random, from: syntaxBytes)
}

// A run of digits replaced by a hostile number, or, if there is none, a
// hostile number put in anywhere.
private func replaceDigits(_ bytes: [UInt8], _ random: inout InputRandom) -> [UInt8] {
    let number = Array(random.element(hostileNumbers).utf8)
    let digits = bytes.indices.filter { isDigit(bytes[$0]) }
    guard !digits.isEmpty else {
        var bytes = bytes
        bytes.insert(contentsOf: number, at: random.int(in: 0...bytes.count))
        return bytes
    }

    let start = random.element(digits)
    var end = start
    while end < bytes.count && isDigit(bytes[end]) {
        end += 1
    }
    var bytes = bytes
    bytes.replaceSubrange(start..<end, with: number)
    return bytes
}

// The start of `bytes`, or their end.
private func cut(_ bytes: [UInt8], _ random: inout InputRandom) -> [UInt8] {
    let point = random.int(in: 0...bytes.count)
    return Array(random.chance(70) ? bytes[..<point] : bytes[point...])
}

// A slice of another kind's valid input put in anywhere.
private func splice(_ bytes: [UInt8], _ random: inout InputRandom) -> [UInt8] {
    let other = random.element(InputKind.all).make(&random).bytes
    let slice = other[random.slice(of: other)]
    var bytes = bytes
    bytes.insert(contentsOf: slice, at: random.int(in: 0...bytes.count))
    return bytes
}

private func insertNoise(_ bytes: [UInt8], _ random: inout InputRandom) -> [UInt8] {
    var bytes = bytes
    bytes.insert(contentsOf: random.noise(), at: random.int(in: 0...bytes.count))
    return bytes
}
