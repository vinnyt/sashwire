// Byte changes the fuzz suites share. Each draws from `random` in a fixed
// order, so a seed replays its change. Empty bytes are left as they are.

// `bytes` with one bit flipped.
func flipBit<Random: SeededRandom>(_ bytes: [UInt8], _ random: inout Random) -> [UInt8] {
    guard !bytes.isEmpty else {
        return bytes
    }

    var bytes = bytes
    bytes[random.int(in: 0...bytes.count - 1)] ^= 1 << random.int(in: 0...7)
    return bytes
}

// `bytes` with one byte set to any value or, half the time, to one of
// `interesting`.
func setByte<Random: SeededRandom>(
    _ bytes: [UInt8],
    _ random: inout Random,
    from interesting: [UInt8]
) -> [UInt8] {
    guard !bytes.isEmpty else {
        return bytes
    }

    var bytes = bytes
    let index = random.int(in: 0...bytes.count - 1)
    bytes[index] = random.chance(50) ? random.integer() : random.element(interesting)
    return bytes
}

// `bytes` with one of `interesting` put in anywhere.
func insertByte<Random: SeededRandom>(
    _ bytes: [UInt8],
    _ random: inout Random,
    from interesting: [UInt8]
) -> [UInt8] {
    var bytes = bytes
    bytes.insert(random.element(interesting), at: random.int(in: 0...bytes.count))
    return bytes
}

func deleteByte<Random: SeededRandom>(_ bytes: [UInt8], _ random: inout Random) -> [UInt8] {
    guard !bytes.isEmpty else {
        return bytes
    }

    var bytes = bytes
    bytes.remove(at: random.int(in: 0...bytes.count - 1))
    return bytes
}

// Up to 32 of `bytes` copied in again at another place.
func duplicateSlice<Random: SeededRandom>(_ bytes: [UInt8], _ random: inout Random) -> [UInt8] {
    guard !bytes.isEmpty else {
        return bytes
    }

    var bytes = bytes
    let start = random.int(in: 0...bytes.count - 1)
    let end = random.int(in: start + 1...min(bytes.count, start + 32))
    bytes.insert(contentsOf: bytes[start..<end], at: random.int(in: 0...bytes.count))
    return bytes
}

func isDigit(_ byte: UInt8) -> Bool {
    (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
}
