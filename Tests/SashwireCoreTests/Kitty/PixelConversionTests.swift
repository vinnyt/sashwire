import Foundation
import Testing

@testable import SashwireCore

/// Sizes that don't describe a usable buffer.
struct InconsistentBuffer: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let width: Int
    let height: Int
    let bytesPerRow: Int
    let byteCount: Int
}

@Suite("Pixel conversion")
struct PixelConversionTests {
    @Test("BGRA pixels become RGB, without alpha")
    func swapsRedAndBlue() {
        let rgb = PixelConversion.rgb(
            fromBGRA: Data([1, 2, 3, 4]), width: 1, height: 1, bytesPerRow: 4)
        #expect(rgb == Data([3, 2, 1]))
    }

    // Wide rows go through vector code in chunks; odd widths leave a
    // remainder that must convert the same way. A decoded frame's pixels
    // are a slice, so they may start at any offset.
    @Test(
        "every pixel of a wide, odd-sized frame is converted",
        arguments: [1, 7, 33, 257], [0, 3])
    func convertsWideFrames(width: Int, offset: Int) {
        let height = 3
        let padding = 12
        let bytesPerRow = width * 4 + padding
        var pixels = [UInt8](repeating: 0xEE, count: bytesPerRow * height)
        var expected: [UInt8] = []
        for row in 0..<height {
            for column in 0..<width {
                let blue = UInt8((row * 31 + column) % 251)
                let green = UInt8((row * 17 + column * 3) % 251)
                let red = UInt8((row * 7 + column * 5) % 251)
                let start = row * bytesPerRow + column * 4
                pixels[start..<start + 4] = [blue, green, red, 0xFF]
                expected += [red, green, blue]
            }
        }

        let slice = Data(repeating: 0xAA, count: offset) + Data(pixels)
        let rgb = PixelConversion.rgb(
            fromBGRA: slice.dropFirst(offset), width: width, height: height,
            bytesPerRow: bytesPerRow)

        #expect(rgb == Data(expected))
    }

    @Test("padding after each row's pixels is dropped")
    func dropsRowPadding() {
        let padding = [UInt8](repeating: 0xEE, count: 4)
        let pixels = Data(
            [1, 2, 3, 4, 5, 6, 7, 8] + padding + [9, 10, 11, 12, 13, 14, 15, 16] + padding)

        let rgb = PixelConversion.rgb(fromBGRA: pixels, width: 2, height: 2, bytesPerRow: 12)

        #expect(rgb == Data([3, 2, 1, 7, 6, 5, 11, 10, 9, 15, 14, 13]))
    }

    // A decoded frame's pixels are a slice whose startIndex is not 0.
    @Test("a slice is read from its start index")
    func readsSlice() {
        let pixels = Data([0xAA, 1, 2, 3, 4]).dropFirst()
        let rgb = PixelConversion.rgb(fromBGRA: pixels, width: 1, height: 1, bytesPerRow: 4)
        #expect(rgb == Data([3, 2, 1]))
    }

    @Test("bytes after the last row are ignored")
    func ignoresTrailingBytes() {
        let rgb = PixelConversion.rgb(
            fromBGRA: Data([1, 2, 3, 4, 0xEE]), width: 1, height: 1, bytesPerRow: 4)
        #expect(rgb == Data([3, 2, 1]))
    }

    // A tile of a frame is a slice that starts partway into a row and ends
    // with the tile's last pixel, as the frame has no bytes past its last
    // row.
    @Test("a tile's last row needs only its own pixels")
    func convertsTileSlice() {
        // A 3 × 2 frame; the tile is its right two columns.
        let frame = Data((0..<24).map { UInt8($0) })
        let tile = frame.dropFirst(4)

        let rgb = PixelConversion.rgb(fromBGRA: tile, width: 2, height: 2, bytesPerRow: 12)
        let short = PixelConversion.rgb(
            fromBGRA: tile.dropLast(), width: 2, height: 2, bytesPerRow: 12)

        #expect(rgb == Data([6, 5, 4, 10, 9, 8, 18, 17, 16, 22, 21, 20]))
        #expect(short == nil)
    }

    @Test(
        "sizes that don't fit the buffer are rejected",
        arguments: [
            InconsistentBuffer(
                testDescription: "width 0", width: 0, height: 1, bytesPerRow: 4, byteCount: 4),
            InconsistentBuffer(
                testDescription: "width -1", width: -1, height: 1, bytesPerRow: 4, byteCount: 4),
            InconsistentBuffer(
                testDescription: "height 0", width: 1, height: 0, bytesPerRow: 4, byteCount: 4),
            InconsistentBuffer(
                testDescription: "height -1", width: 1, height: -1, bytesPerRow: 4, byteCount: 4),
            InconsistentBuffer(
                testDescription: "row shorter than its pixels", width: 2, height: 1,
                bytesPerRow: 7, byteCount: 8),
            InconsistentBuffer(
                testDescription: "one byte short", width: 2, height: 2, bytesPerRow: 8,
                byteCount: 15),
            InconsistentBuffer(
                testDescription: "width × 4 overflows", width: Int.max, height: 1,
                bytesPerRow: Int.max, byteCount: 4),
            InconsistentBuffer(
                testDescription: "height × bytesPerRow overflows", width: 1, height: Int.max,
                bytesPerRow: 4, byteCount: 4),
        ]
    )
    func rejectsInconsistentBuffers(buffer: InconsistentBuffer) {
        let rgb = PixelConversion.rgb(
            fromBGRA: Data(count: buffer.byteCount),
            width: buffer.width,
            height: buffer.height,
            bytesPerRow: buffer.bytesPerRow
        )
        #expect(rgb == nil)
    }
}
