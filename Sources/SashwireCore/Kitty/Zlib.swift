import Compression
import Foundation

/// Why a frame could not be encoded as a Kitty image.
public enum KittyEncodingError: Error, Equatable, Sendable {
    /// The system compressor failed.
    case compressionFailed
}

/// RFC 1950 zlib streams, the only compression Kitty graphics accept
/// (`o=z`).
///
/// A stream is a 2-byte header, raw DEFLATE (RFC 1951) data, then the
/// Adler-32 checksum of the uncompressed bytes, most significant byte
/// first:
///
///     78 9C | DEFLATE data | Adler-32 (4 bytes, big-endian)
public enum Zlib {
    /// The stream header: CMF 0x78 (DEFLATE, 32 KiB window) and FLG 0x9C
    /// (default level, no preset dictionary). Read as a big-endian
    /// `UInt16` it is a multiple of 31, as RFC 1950 requires.
    public static let header: [UInt8] = [0x78, 0x9C]

    /// Adler-32's modulus: the largest prime below 2^16.
    private static let adlerModulus: UInt32 = 65_521

    /// Most bytes that can be summed before both Adler-32 sums must be
    /// reduced, so the larger sum can't overflow 32 bits.
    private static let adlerBlockBytes = 5_552

    /// `data` compressed as a zlib stream.
    ///
    /// - Throws: `KittyEncodingError.compressionFailed` if the system
    ///   compressor fails.
    public static func compress(_ data: Data) throws(KittyEncodingError) -> Data {
        var stream = Data(header)
        do {
            // Apple's `.zlib` is raw DEFLATE: no header, no trailer.
            let filter = try OutputFilter(.compress, using: .zlib) { deflated in
                if let deflated {
                    stream.append(deflated)
                }
            }
            try filter.write(data)
            try filter.finalize()
        } catch {
            throw .compressionFailed
        }

        var trailer = ByteWriter()
        trailer.uint32(adler32(data))
        stream.append(trailer.data)
        return stream
    }

    /// The Adler-32 checksum of `data` (RFC 1950 section 8.2).
    public static func adler32(_ data: Data) -> UInt32 {
        // Summed from an array copy: reading `Data` byte by byte is about
        // 8× slower, a third of a frame's encode time.
        let bytes = [UInt8](data)
        var low: UInt32 = 1
        var high: UInt32 = 0
        var blockStart = 0

        // Sum in blocks, reducing after each, so neither sum overflows; the
        // additions can't wrap, so they skip the overflow check.
        while blockStart < bytes.count {
            let blockEnd = min(blockStart + adlerBlockBytes, bytes.count)
            for index in blockStart..<blockEnd {
                low &+= UInt32(bytes[index])
                high &+= low
            }
            low %= adlerModulus
            high %= adlerModulus
            blockStart = blockEnd
        }

        return high << 16 | low
    }
}
