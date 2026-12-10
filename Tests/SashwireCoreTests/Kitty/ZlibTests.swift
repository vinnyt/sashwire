import Compression
import Foundation
import Testing

@testable import SashwireCore

@Suite("Zlib streams")
struct ZlibTests {
    @Test(
        "Adler-32 matches reference values",
        arguments: [
            ("", 0x0000_0001), ("a", 0x0062_0062), ("abc", 0x024D_0127), ("Wikipedia", 0x11E6_0398),
        ] as [(String, UInt32)]
    )
    func adler32Vectors(text: String, expected: UInt32) {
        #expect(Zlib.adler32(Data(text.utf8)) == expected)
    }

    // 1 MiB of 0xFF overflows 32-bit sums unless they are reduced often
    // enough. Reference: Python's zlib.adler32.
    @Test("Adler-32 of a long input matches the reference value")
    func adler32LongInput() {
        #expect(Zlib.adler32(Data(repeating: 0xFF, count: 1 << 20)) == 0x8E88_EF11)
    }

    // 1 MiB whose bytes all vary, as pixels do. Reference values:
    // Python's zlib.adler32, of the whole and of a slice that starts and
    // ends inside a block.
    @Test("Adler-32 of a long varied input and of a slice of it match the reference values")
    func adler32LongVaried() {
        let varied = Data((0..<(1 << 20)).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 8) })

        #expect(Zlib.adler32(varied) == 0x47BC_7789)
        #expect(Zlib.adler32(varied.dropFirst(5551).prefix(20000)) == 0x33F6_EC1D)
    }

    @Test("Adler-32 of a slice covers only the slice")
    func adler32OfSlice() {
        let slice = Data("xWikipedia".utf8).dropFirst()
        #expect(Zlib.adler32(slice) == 0x11E6_0398)
    }

    @Test("header is a valid RFC 1950 header")
    func headerIsValid() {
        #expect(Zlib.header == [0x78, 0x9C])
        let checkValue = UInt16(Zlib.header[0]) << 8 | UInt16(Zlib.header[1])
        #expect(checkValue % 31 == 0)
    }

    @Test("output is RFC 1950: header, DEFLATE, big-endian Adler-32")
    func wrapsDeflate() throws {
        let out = try Zlib.compress(Data("Wikipedia".utf8))
        #expect(Array(out.prefix(2)) == [0x78, 0x9C])
        #expect(Array(out.suffix(4)) == [0x11, 0xE6, 0x03, 0x98])
    }

    @Test(
        "compressed data inflates back to the input",
        arguments: [
            Data(),
            Data("Wikipedia".utf8),
            Data((0..<(1 << 20)).map { i in UInt8(i % 251) }),
        ]
    )
    func roundTrips(input: Data) throws {
        let out = try Zlib.compress(input)
        #expect(try inflateZlib(out) == input)

        let checksum = Zlib.adler32(input)
        let bigEndian = [24, 16, 8, 0].map { shift in UInt8(truncatingIfNeeded: checksum >> shift) }
        #expect(Array(out.suffix(4)) == bigEndian)
    }

    // Checks the test helper against a stream from another implementation:
    // Python's zlib.compress(b"Wikipedia", 6), hex 789c0bcfccce2c484dc94c040011e60398.
    @Test("the test helper inflates a reference zlib stream")
    func helperInflatesReferenceStream() throws {
        let reference = Data([
            0x78, 0x9C, 0x0B, 0xCF, 0xCC, 0xCE, 0x2C, 0x48, 0x4D,
            0xC9, 0x4C, 0x04, 0x00, 0x11, 0xE6, 0x03, 0x98,
        ])
        #expect(try inflateZlib(reference) == Data("Wikipedia".utf8))
    }
}

/// Bytes in a zlib stream's header and Adler-32 trailer.
private let zlibHeaderBytes = 2
private let zlibTrailerBytes = 4

/// Inflates an RFC 1950 stream: drops the header and trailer and inflates
/// the raw DEFLATE between them with the system decompressor.
private func inflateZlib(_ stream: Data) throws -> Data {
    let deflated = Data(stream.dropFirst(zlibHeaderBytes).dropLast(zlibTrailerBytes))
    var offset = 0
    let filter = try InputFilter(.decompress, using: .zlib) { (length: Int) -> Data? in
        let end = min(offset + length, deflated.count)
        defer { offset = end }
        return deflated.subdata(in: offset..<end)
    }

    var output = Data()
    while let page = try filter.readData(ofLength: 1 << 16) {
        output.append(page)
    }
    return output
}
