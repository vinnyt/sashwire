import Foundation

@testable import SashwireCore

// Random changes to a valid message's bytes, for WireMutationTests.

// Offsets of the header's length field and type byte in a whole message.
let lengthOffset = 0
let typeOffset = 4

// `bytes` with `value` written big-endian at `offset`.
func setting<Integer: FixedWidthInteger>(
    _ value: Integer,
    at offset: Int,
    in bytes: [UInt8]
) -> [UInt8] {
    var bytes = bytes
    let width = Integer.bitWidth / UInt8.bitWidth
    for index in 0..<width {
        let shift = (width - 1 - index) * UInt8.bitWidth
        bytes[offset + index] = UInt8(truncatingIfNeeded: value >> shift)
    }
    return bytes
}

extension WireRandom {
    // `message` with one to three random changes. Changes to the body
    // rewrite the length to match, so the decoder parses the changed body;
    // the rest leave the length as it is, misframing the stream.
    mutating func mutated(_ message: [UInt8]) -> [UInt8] {
        var bytes = message
        for _ in 0..<int(in: 1...3) {
            let mutate = element(mutations)
            bytes = mutate(bytes, &self)
        }
        return bytes
    }
}

private typealias Mutation = @Sendable ([UInt8], inout WireRandom) -> [UInt8]

private let mutations: [Mutation] = [
    flipBit, setInterestingByte, retype, relength, appendJunk, insertInBody,
    deleteFromBody, extendBody, cutBody, duplicateInBody, replaceNumber, writeInteger,
]

// Bytes that mean something in JSON, and the edges of a byte.
private let interestingBytes = Array(#"{}[]",:\-+.0e"#.utf8) + [0x00, 0x01, 0x7F, 0x80, 0xFF]

// Numbers past the range or precision of the integer fields they replace.
private let hostileNumbers = [
    "-1", "-0", "0.5", "1e2", "1e-400", "1e999", "256", "65536", "4294967296",
    "-2147483649", "18446744073709551616", "99999999999999999999999999999",
]

private func setInterestingByte(_ bytes: [UInt8], _ random: inout WireRandom) -> [UInt8] {
    setByte(bytes, &random, from: interestingBytes)
}

// Another type byte: usually a known type, so a body is read as the wrong
// type, otherwise any byte.
private func retype(_ bytes: [UInt8], _ random: inout WireRandom) -> [UInt8] {
    let rawType = random.chance(80) ? random.element(allMessageTypes).rawValue : random.integer()
    return setting(rawType, at: typeOffset, in: bytes)
}

// A length near the real one, or any 32-bit value.
private func relength(_ bytes: [UInt8], _ random: inout WireRandom) -> [UInt8] {
    let near = random.int(in: 0...bytes.count + 8)
    let length = random.chance(50) ? UInt32(near) : random.integer()
    return setting(length, at: lengthOffset, in: bytes)
}

// Bytes after the message, read as the start of the next one.
private func appendJunk(_ bytes: [UInt8], _ random: inout WireRandom) -> [UInt8] {
    bytes + random.bytes(random.int(in: 1...16))
}

private func insertInBody(_ bytes: [UInt8], _ random: inout WireRandom) -> [UInt8] {
    reframed(bytes) { body in
        body = insertByte(body, &random, from: interestingBytes)
    }
}

private func deleteFromBody(_ bytes: [UInt8], _ random: inout WireRandom) -> [UInt8] {
    reframed(bytes) { body in
        body = deleteByte(body, &random)
    }
}

private func extendBody(_ bytes: [UInt8], _ random: inout WireRandom) -> [UInt8] {
    reframed(bytes) { body in
        body += random.bytes(random.int(in: 1...8))
    }
}

private func cutBody(_ bytes: [UInt8], _ random: inout WireRandom) -> [UInt8] {
    reframed(bytes) { body in
        body.removeLast(random.int(in: 0...body.count))
    }
}

// Up to 32 bytes of the body copied into it at another place.
private func duplicateInBody(_ bytes: [UInt8], _ random: inout WireRandom) -> [UInt8] {
    reframed(bytes) { body in
        body = duplicateSlice(body, &random)
    }
}

// One run of digits in the body, such as a JSON number, made hostile.
private func replaceNumber(_ bytes: [UInt8], _ random: inout WireRandom) -> [UInt8] {
    reframed(bytes) { body in
        let starts = body.indices.filter {
            isDigit(body[$0]) && ($0 == 0 || !isDigit(body[$0 - 1]))
        }
        guard !starts.isEmpty else {
            return
        }

        let start = random.element(starts)
        let end = body[start...].firstIndex { !isDigit($0) } ?? body.count
        body.replaceSubrange(start..<end, with: Array(random.element(hostileNumbers).utf8))
    }
}

// A 16- or 32-bit integer, leaning to its edges, written over the body as
// a binary length or size field would hold it.
private func writeInteger(_ bytes: [UInt8], _ random: inout WireRandom) -> [UInt8] {
    let width = random.chance(50) ? 2 : 4
    let body = bytes.count - WireLimits.headerBytes
    guard body >= width else {
        return bytes
    }

    let offset = WireLimits.headerBytes + random.int(in: 0...body - width)
    return width == 2
        ? setting(random.integer() as UInt16, at: offset, in: bytes)
        : setting(random.integer() as UInt32, at: offset, in: bytes)
}

// `bytes` with its body changed by `change`, and its length rewritten to
// match.
private func reframed(_ bytes: [UInt8], _ change: (inout [UInt8]) -> Void) -> [UInt8] {
    var body = Array(bytes.dropFirst(WireLimits.headerBytes))
    change(&body)
    return Array(header(length: UInt32(body.count + 1), type: bytes[typeOffset])) + body
}
