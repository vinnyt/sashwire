import Foundation

/// Appends big-endian integers and raw bytes to `data`.
struct ByteWriter {
    /// Everything written so far.
    var data = Data()

    mutating func uint8(_ value: UInt8) {
        data.append(value)
    }

    mutating func uint16(_ value: UInt16) {
        append(value)
    }

    mutating func uint32(_ value: UInt32) {
        append(value)
    }

    mutating func uint64(_ value: UInt64) {
        append(value)
    }

    mutating func bytes(_ data: Data) {
        self.data.append(data)
    }

    // Most significant byte first: 0x0102 becomes [0x01, 0x02].
    private mutating func append<Integer: FixedWidthInteger>(_ value: Integer) {
        let bitsPerByte = UInt8.bitWidth
        for shift in stride(from: Integer.bitWidth - bitsPerByte, through: 0, by: -bitsPerByte) {
            data.append(UInt8(truncatingIfNeeded: value >> shift))
        }
    }
}
