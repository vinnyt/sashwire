import Foundation
import Testing

@testable import SashwireCore

@Suite("Byte reader and writer")
struct ByteReaderTests {
    @Test("integers are written big-endian")
    func writesBigEndian() {
        var short = ByteWriter()
        short.uint16(0x0102)
        #expect(short.data == Data([1, 2]))

        var word = ByteWriter()
        word.uint32(0x0102_0304)
        #expect(word.data == Data([1, 2, 3, 4]))

        var long = ByteWriter()
        long.uint64(1)
        #expect(long.data == Data([0, 0, 0, 0, 0, 0, 0, 1]))
    }

    @Test("reading returns what was written")
    func readsWhatWasWritten() throws {
        var writer = ByteWriter()
        writer.uint8(0xAB)
        writer.uint16(0xBEEF)
        writer.uint32(0xDEAD_BEEF)
        writer.uint64(0xFEDC_BA98_7654_3210)
        writer.bytes(Data([7, 8, 9]))

        var reader = ByteReader(writer.data)
        #expect(try reader.uint8() == 0xAB)
        #expect(try reader.uint16() == 0xBEEF)
        #expect(try reader.uint32() == 0xDEAD_BEEF)
        #expect(try reader.uint64() == 0xFEDC_BA98_7654_3210)
        #expect(try reader.bytes(3) == Data([7, 8, 9]))
        #expect(reader.remaining == 0)
    }

    @Test("reading past the end reports how many bytes are missing")
    func readPastEndThrows() {
        var reader = ByteReader(Data([1]))
        #expect(throws: WireError.truncated(bytes: 1)) { try reader.uint16() }
    }

    // A hostile length field can ask for any count; the shortfall must be
    // computed without overflowing.
    @Test(
        "asking for more bytes than remain reports the shortfall",
        arguments: [(5, 3), (Int.max, Int.max - 2)]
    )
    func bytesPastEndThrows(count: Int, missing: Int) {
        var reader = ByteReader(Data([1, 2]))
        #expect(throws: WireError.truncated(bytes: missing)) { try reader.bytes(count) }
    }

    @Test("bytes are a slice of the input, not a copy")
    func bytesIsASliceNotACopy() throws {
        var reader = ByteReader(Data(0..<10))
        _ = try reader.bytes(4)

        let slice = try reader.bytes(3)
        #expect(slice.startIndex == 4)
        #expect(slice == Data([4, 5, 6]))
    }

    @Test("a negative byte count is rejected")
    func negativeCountThrows() {
        var reader = ByteReader(Data([1, 2]))
        #expect(throws: WireError.truncated(bytes: 0)) { try reader.bytes(-1) }
    }

    // Decoders hand the reader slices of a larger buffer, whose indices
    // don't start at zero.
    @Test("a reader over a slice reads only that slice")
    func readsFromSlice() throws {
        let buffer = Data([9, 9, 0x01, 0x02, 9])
        var reader = ByteReader(buffer[2..<4])
        #expect(reader.remaining == 2)
        #expect(try reader.uint16() == 0x0102)
        #expect(reader.remaining == 0)
    }
}
