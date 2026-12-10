import Foundation
import Testing

@testable import SashwireCore

@Suite("Frame messages", .timeLimit(.minutes(1)))
struct FrameMessageTests {
    @Test("a frame round-trips")
    func frameRoundTrip() throws {
        try expectRoundTrip(.frame(sampleFrame))
    }

    @Test("a frame is encoded in the wire layout")
    func frameLayout() throws {
        let segments = try WireEncoder.encode(.frame(sampleFrame))
        #expect(Data(segments.joined()) == frameBytes(sampleFrame))
        #expect(Message.frame(sampleFrame).type == .frame)
    }

    // hello and the frame arrive in one read, so the frame is decoded from
    // the middle of the decoder's buffer. Its pixels are a slice starting
    // at their offset in the stream: not at 0, and not copied.
    @Test("decoded pixels are an uncopied slice, indexed from startIndex")
    func decodedPixelsAreASlice() throws {
        var stream = helloBytes()
        for segment in try WireEncoder.encode(.frame(sampleFrame)) {
            stream.append(segment)
        }

        var decoder = WireDecoder()
        decoder.append(stream)
        #expect(try decoder.next() == .hello(.current))
        guard case .frame(let received) = try decoder.next() else {
            Issue.record("expected a frame")
            return
        }

        let pixels = received.pixels
        let rects = sampleFrame.dirtyRects.count
        #expect(pixels.startIndex == helloBytes().count + 5 + 26 + 16 * rects)

        // The BGRA bytes of the pixel at x 3, y 1 in the 16-byte rows.
        let pixel = pixels.startIndex + 1 * Int(received.bytesPerRow) + 3 * 4
        #expect(Array(pixels[pixel..<pixel + 4]) == [28, 29, 30, 31])
    }

    @Test("frames at the dimension and rect limits round-trip", arguments: atLimitSamples)
    func limitsAccepted(sample: LabelledMessage) throws {
        try expectRoundTrip(sample.message)
    }

    // The pixels are big enough to live in heap storage, which a copy
    // would not share: equal addresses mean the very same bytes.
    @Test("the encoder sends the pixels as their own segment, uncopied")
    func encoderDoesNotCopyPixels() throws {
        let sample = frame(rects: [
            PixelRect(x: 0, y: 0, width: 4, height: 1),
            PixelRect(x: 1, y: 1, width: 3, height: 1),
        ])
        let segments = try WireEncoder.encode(.frame(sample))
        try #require(segments.count == 2)
        #expect(segments[0].count == 5 + 26 + 16 * sample.dirtyRects.count)
        #expect(segments[1] == sample.pixels)
        #expect(segments[1].count == sample.pixels.count)
        #expect(storageAddress(segments[1]) == storageAddress(sample.pixels))
    }

    @Test(
        "a zero width or height is malformed",
        arguments: [(0, 2), (4, 0)] as [(UInt32, UInt32)]
    )
    func zeroWidth(width: UInt32, height: UInt32) throws {
        try expectRejected(frame(width: width, height: height, bytesPerRow: 16))
    }

    @Test(
        "a width or height over the dimension limit is malformed",
        arguments: [(8_193, 1), (1, 8_193)] as [(UInt32, UInt32)]
    )
    func overMaxDimension(width: UInt32, height: UInt32) throws {
        try expectRejected(frame(width: width, height: height))
    }

    @Test("a row shorter than its pixels is malformed")
    func rowTooShort() throws {
        try expectRejected(frame(width: 4, height: 2, bytesPerRow: 15))
    }

    @Test("pixels one byte short or long are malformed", arguments: [-1, 1])
    func pixelCountMismatch(extra: Int) throws {
        let pixels = pattern(count: sampleFrame.pixels.count + extra)
        try expectRejected(frame(rects: sampleFrame.dirtyRects, pixels: pixels))
    }

    // A 4×2 frame. The `UInt32.max` cases wrap to a small sum in 32-bit
    // arithmetic, so a check that adds would let them through.
    @Test(
        "a dirty rect outside the frame is malformed",
        arguments: [
            PixelRect(x: 2, y: 0, width: 3, height: 1),
            PixelRect(x: UInt32.max, y: 0, width: 2, height: 1),
            PixelRect(x: 0, y: 1, width: 1, height: 2),
            PixelRect(x: 0, y: UInt32.max, width: 1, height: 2),
        ]
    )
    func rectOutsideFrame(rect: PixelRect) throws {
        try expectRejected(frame(rects: [rect]))
    }

    @Test("more dirty rects than the limit are malformed")
    func tooManyRects() throws {
        try expectRejected(frame(rects: Array(repeating: wholeFrame, count: 1_025)))
    }

    // Cut inside the metadata, and inside the one dirty rect.
    @Test("a frame body cut short is malformed", arguments: [0, 25, 26 + 15])
    func truncatedBody(bytes: Int) throws {
        let body = frameBytes(sampleFrame).dropFirst(5).prefix(bytes)
        try expectMalformed(framed(type: .frame, body: Data(body)), .frame)
    }

    // The limit counts the type byte, the metadata and the rects as well
    // as the pixels.
    @Test("the encoder counts the whole frame against the frame size limit")
    func encoderEnforcesSizeLimit() throws {
        let overhead = 1 + 26 + 16
        let atLimit = paddedFrame(pixelBytes: WireLimits.maxFrameBytes - overhead)
        let segments = try WireEncoder.encode(.frame(atLimit))
        var reader = ByteReader(try #require(segments.first))
        #expect(try reader.uint32() == UInt32(WireLimits.maxFrameBytes))

        let over = paddedFrame(pixelBytes: WireLimits.maxFrameBytes - overhead + 1)
        let length = WireLimits.maxFrameBytes + 1
        #expect(throws: WireError.messageTooLarge(type: 0x07, length: length)) {
            try WireEncoder.encode(.frame(over))
        }
    }

    // The hello shares the first chunk, so it leaves the decoder's buffer
    // a slice; the next append compacts it before the frame completes.
    @Test("a 1920×1080 frame sent in 64 KiB chunks decodes")
    func largeFrameByChunks() throws {
        let large = frame(
            width: 1_920,
            height: 1_080,
            bytesPerRow: 1_920 * 4 + 64,
            rects: [PixelRect(x: 0, y: 0, width: 1_920, height: 1_080)]
        )
        var stream = helloBytes()
        for segment in try WireEncoder.encode(.frame(large)) {
            stream.append(segment)
        }

        let chunkBytes = 64 << 10
        var decoder = WireDecoder()
        var messages: [Message] = []
        for start in stride(from: 0, to: stream.count, by: chunkBytes) {
            decoder.append(stream[start..<min(start + chunkBytes, stream.count)])
            while let message = try decoder.next() {
                messages.append(message)
            }
        }

        try #require(messages.count == 2)
        #expect(messages[0] == .hello(.current))
        guard case .frame(let received) = messages[1] else {
            Issue.record("expected a frame, got \(messages[1].type)")
            return
        }

        #expect(received.pixels == large.pixels)
        #expect(received == large)
        try decoder.finish()
    }
}

// MARK: - Expectations

// Expects `frame`, sent by hand, to be rejected by the decoder as a
// malformed frame, and the encoder to refuse it too.
private func expectRejected(
    _ frame: Frame,
    sourceLocation: SourceLocation = #_sourceLocation
) throws {
    try expectMalformed(frameBytes(frame), .frame, sourceLocation: sourceLocation)
    #expect(throws: WireError.malformed(.frame), sourceLocation: sourceLocation) {
        try WireEncoder.encode(.frame(frame))
    }
}

// Where `data`'s bytes are stored: equal for values that share storage.
private func storageAddress(_ data: Data) -> Int {
    data.withUnsafeBytes { Int(bitPattern: $0.baseAddress) }
}

// MARK: - Samples

private let windowID: UInt32 = 42

private let wholeFrame = PixelRect(x: 0, y: 0, width: 4, height: 2)

// 4×2 with 16-byte rows, 32 distinct pixel bytes. The dirty rect touches
// the right and bottom edges, so the bounds check is pinned at the edge.
private let sampleFrame = frame(rects: [PixelRect(x: 1, y: 1, width: 3, height: 1)])

private let atLimitSamples = [
    LabelledMessage("8192 wide", .frame(frame(width: 8_192, height: 1))),
    LabelledMessage("8192 high", .frame(frame(width: 1, height: 8_192))),
    LabelledMessage(
        "1024 dirty rects", .frame(frame(rects: Array(repeating: wholeFrame, count: 1_024)))),
]

// MARK: - Builders

// A frame whose pixel count matches its size, so a test breaks only the
// rule it targets. Rows are unpadded unless `bytesPerRow` says otherwise.
private func frame(
    width: UInt32 = 4,
    height: UInt32 = 2,
    bytesPerRow: UInt32? = nil,
    rects: [PixelRect] = [],
    pixels: Data? = nil
) -> Frame {
    let rowBytes = bytesPerRow ?? width * 4
    return Frame(
        windowID: windowID,
        sequence: 9,
        width: width,
        height: height,
        bytesPerRow: rowBytes,
        dirtyRects: rects,
        pixels: pixels ?? pattern(count: Int(height) * Int(rowBytes))
    )
}

// A 1×1 frame with one dirty rect, its one row padded to `pixelBytes`.
private func paddedFrame(pixelBytes: Int) -> Frame {
    Frame(
        windowID: windowID,
        sequence: 1,
        width: 1,
        height: 1,
        bytesPerRow: UInt32(pixelBytes),
        dirtyRects: [PixelRect(x: 0, y: 0, width: 1, height: 1)],
        pixels: Data(count: pixelBytes)
    )
}

// `count` bytes repeating 0 to 250. The period is prime, so bytes that
// are shifted, dropped or reordered don't match.
private func pattern(count: Int) -> Data {
    let cycle = Data((0..<251).map { UInt8($0) })
    var data = Data(capacity: count + cycle.count)
    while data.count < count {
        data.append(cycle)
    }
    return data.prefix(count)
}

// A whole frame message in the wire layout, built by hand without the
// encoder's checks, as a hostile or buggy peer could send it.
private func frameBytes(_ frame: Frame) -> Data {
    var writer = ByteWriter()
    writer.uint32(frame.windowID)
    writer.uint64(frame.sequence)
    writer.uint32(frame.width)
    writer.uint32(frame.height)
    writer.uint32(frame.bytesPerRow)
    writer.uint16(UInt16(frame.dirtyRects.count))
    for rect in frame.dirtyRects {
        writer.uint32(rect.x)
        writer.uint32(rect.y)
        writer.uint32(rect.width)
        writer.uint32(rect.height)
    }
    writer.bytes(frame.pixels)
    return framed(type: .frame, body: writer.data)
}
