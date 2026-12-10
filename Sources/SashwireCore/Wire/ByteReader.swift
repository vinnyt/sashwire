import Foundation

/// Reads big-endian integers and byte runs from `Data`, checking every
/// read against the bytes that remain. Reading past the end throws
/// `WireError.truncated(bytes:)` with the number of missing bytes; it
/// never traps.
struct ByteReader {
    private let data: Data
    private var offset: Data.Index

    init(_ data: Data) {
        self.data = data
        // `data` may be a slice whose indices don't start at zero.
        offset = data.startIndex
    }

    /// Bytes not yet read.
    var remaining: Int {
        data.endIndex - offset
    }

    mutating func uint8() throws(WireError) -> UInt8 {
        try integer()
    }

    mutating func uint16() throws(WireError) -> UInt16 {
        try integer()
    }

    mutating func uint32() throws(WireError) -> UInt32 {
        try integer()
    }

    mutating func uint64() throws(WireError) -> UInt64 {
        try integer()
    }

    /// The next `count` bytes, as a slice that shares storage with the
    /// input (no copy). A negative `count` throws `.truncated(bytes: 0)`.
    mutating func bytes(_ count: Int) throws(WireError) -> Data {
        guard count >= 0 else {
            throw .truncated(bytes: 0)
        }

        // Compare against `remaining` rather than computing `offset + count`
        // first, so a hostile count near `Int.max` can't overflow.
        guard count <= remaining else {
            throw .truncated(bytes: count - remaining)
        }

        let start = offset
        offset += count
        return data[start..<offset]
    }

    // Assembles the integer byte by byte, most significant first, so there
    // are no unaligned loads.
    private mutating func integer<Integer: FixedWidthInteger & UnsignedInteger>()
        throws(WireError) -> Integer
    {
        let raw = try bytes(Integer.bitWidth / UInt8.bitWidth)
        var value: Integer = 0
        for byte in raw {
            value = value << UInt8.bitWidth | Integer(byte)
        }
        return value
    }
}
