import Foundation
import Testing

@testable import SashwireCore

// Valid encoded messages of every type, changed: first by random bit,
// byte, length and type changes, then by targeted edits whose outcome is
// exact. A failure names the seed that replays its case.
@Suite("Wire decoder mutations", .timeLimit(.minutes(1)))
struct WireMutationTests {
    @Test(
        "a mutated message decodes only to valid messages or a clean error",
        arguments: allMessageTypes
    )
    func randomMutations(type: MessageType) throws {
        var seeds = WireRandom(seed: mutationSeed ^ UInt64(type.rawValue))
        let start = try readyDecoder(for: type)
        var changedAndDecoded = 0
        for _ in 0..<mutationCount {
            let seed = seeds.seed()
            var random = WireRandom(seed: seed)
            let original = try sampleBytes(type, &random)
            let mutant = random.mutated(original)
            let stream = Data(mutant)
            let note = seedNote(seed)
            let whole = decode(stream, in: [0..<stream.count], with: start, note: note)
            let pieces = random.pieces(of: stream.count)
            let pieced = decode(stream, in: pieces, with: start, note: note)
            for message in whole.messages + pieced.messages {
                try expectValid(message, note: note)
            }
            if mutant != original && !whole.messages.isEmpty {
                changedAndDecoded += 1
            }
        }

        // Some changed mutants must still decode, or the validity check
        // only ever sees unchanged messages.
        #expect(changedAndDecoded > 0)
    }

    // A mutant replays from its seed only if the bytes it mutates do too.
    @Test("a sample's bytes are the same each time its seed builds it", arguments: jsonBodiedTypes)
    func samplesRepeat(type: MessageType) throws {
        var seeds = WireRandom(seed: sampleSeed ^ UInt64(type.rawValue))
        for _ in 0..<repeatChecks {
            let seed = seeds.seed()
            var first = WireRandom(seed: seed)
            var second = WireRandom(seed: seed)
            let once = try sampleBytes(type, &first)
            let again = try sampleBytes(type, &second)
            #expect(once == again, "\(seedNote(seed))")
        }
    }

    @Test("a zero length is refused as an empty message", arguments: allMessageTypes)
    func zeroLength(type: MessageType) throws {
        for sample in try samples(type) {
            let stream = setting(UInt32(0), at: lengthOffset, in: sample.bytes)
            try expectError(stream, type, .emptyMessage, note: sample.note)
        }
    }

    @Test("a length past its type's limit is refused as too large", arguments: allMessageTypes)
    func lengthPastLimit(type: MessageType) throws {
        let limit = WireLimits.maxLength(for: type)
        var random = WireRandom(seed: lengthSeed ^ UInt64(type.rawValue))
        let huge = random.array(4...4) { $0.int(in: limit + 1...Int(UInt32.max)) }
        for sample in try samples(type) {
            for length in [limit + 1, limit + 2, 1 << 31, Int(UInt32.max)] + huge {
                let stream = setting(UInt32(length), at: lengthOffset, in: sample.bytes)
                let error = WireError.messageTooLarge(type: type.rawValue, length: length)
                try expectError(stream, type, error, note: sample.note)
            }
        }
    }

    // The decoder counts only the bytes that arrived as unread. That is
    // `buffer.count`, not its capacity: a buffer reserved to the declared
    // length would still pass, so this doesn't test allocation.
    @Test(
        "a length beyond the message waits for more, then ends as truncation",
        arguments: allMessageTypes
    )
    func lengthBeyondMessage(type: MessageType) throws {
        let limit = WireLimits.maxLength(for: type)
        let start = try readyDecoder(for: type)
        for sample in try samples(type) {
            var random = WireRandom(seed: sample.seed)
            let actual = sample.bytes.count - lengthBytes
            for length in [actual + 1, limit, random.int(in: actual + 1...limit)] {
                let stream = Data(setting(UInt32(length), at: lengthOffset, in: sample.bytes))
                let run = decode(stream, in: [0..<stream.count], with: start, note: sample.note)
                #expect(run == DecodeRun(error: .truncated(bytes: stream.count)), "\(sample.note)")
            }
        }
    }

    @Test("an unknown type byte is refused", arguments: allMessageTypes)
    func unknownType(type: MessageType) throws {
        let unknown = (UInt8.min...UInt8.max).filter { MessageType(rawValue: $0) == nil }
        // Only the header is read, so one sample per type is enough.
        for sample in try samples(type, count: 1) {
            for rawType in unknown {
                let stream = setting(rawType, at: typeOffset, in: sample.bytes)
                try expectError(stream, type, .unknownType(rawType), note: sample.note)
            }
        }
    }

    @Test(
        "a message cut short waits for more, then ends as truncation",
        arguments: allMessageTypes
    )
    func cutShort(type: MessageType) throws {
        let start = try readyDecoder(for: type)
        for sample in try samples(type, count: 3) {
            var random = WireRandom(seed: sample.seed)
            let count = sample.bytes.count
            // Every cut in the first 64 bytes, then some further in.
            let further = random.array(16...16) { $0.int(in: 1...count - 1) }
            for cut in Set(Array(1..<min(count, 64)) + further).sorted() {
                let stream = Data(sample.bytes.prefix(cut))
                let run = decode(stream, in: [0..<cut], with: start, note: sample.note)
                #expect(run == DecodeRun(error: .truncated(bytes: cut)), "\(sample.note)")
            }
        }
    }

    @Test("a hello whose release length is wrong is malformed")
    func helloReleaseLength() throws {
        let maxString = WireLimits.maxStringBytes
        for sample in try samples(.hello) {
            let release = sample.bytes.count - helloReleaseOffset - 2
            let lengths = [0, release - 1, release + 1, maxString, maxString + 1, Int(UInt16.max)]
            for length in lengths where length >= 0 && length != release {
                let stream = setting(UInt16(length), at: helloReleaseOffset, in: sample.bytes)
                try expectError(stream, .hello, .malformed(.hello), note: sample.note)
            }
        }
    }

    // A count off by any amount moves bytes between the rects and the
    // pixels, so the pixels can no longer fill the frame exactly.
    @Test("a frame whose rect count is wrong is malformed")
    func frameRectCount() throws {
        let maxRects = WireLimits.maxDirtyRects
        for sample in try samples(.frame) {
            var reader = ByteReader(Data(sample.bytes.dropFirst(rectCountOffset)))
            let rects = Int(try reader.uint16())
            let counts = [0, rects - 1, rects + 1, maxRects, maxRects + 1, Int(UInt16.max)]
            for count in counts where count >= 0 && count != rects {
                let stream = setting(UInt16(count), at: rectCountOffset, in: sample.bytes)
                try expectError(stream, .frame, .malformed(.frame), note: sample.note)
            }
        }
    }

    @Test(
        "a frame size field at 0, past its limit or huge is malformed",
        arguments: FrameSizeField.allCases
    )
    func frameSizeField(field: FrameSizeField) throws {
        for sample in try samples(.frame) {
            var reader = ByteReader(Data(sample.bytes.dropFirst(FrameSizeField.width.rawValue)))
            let width = try reader.uint32()
            for value in field.badValues(width: width) {
                let stream = setting(value, at: field.rawValue, in: sample.bytes)
                try expectError(stream, .frame, .malformed(.frame), note: sample.note)
            }
        }
    }
}

// A size field of a frame, by its offset in the whole message.
enum FrameSizeField: Int, CaseIterable, Sendable {
    case width = 17
    case height = 21
    case bytesPerRow = 25

    // Values the field can't hold in a frame `width` pixels wide.
    func badValues(width: UInt32) -> [UInt32] {
        switch self {
        case .width, .height:
            [0, UInt32(WireLimits.maxFrameDimension) + 1, .max]
        case .bytesPerRow:
            [0, width * UInt32(Frame.bytesPerPixel) - 1, .max]
        }
    }
}

// Base seeds. Each case draws its own seed from one of these.
private let mutationSeed: UInt64 = 0xCA5_0044_0002
private let sampleSeed: UInt64 = 0xCA5_0044_0004
private let lengthSeed: UInt64 = 0xCA5_0044_0005

private let mutationCount = 200

// Seeds per type whose samples are built twice and compared.
private let repeatChecks = 20

// Offsets in a whole message: hello's release length, after the header
// and version; a frame's rect count, after the header and metadata.
private let helloReleaseOffset = 7
private let rectCountOffset = 29

// Bytes of the length field, which the length doesn't count.
private let lengthBytes = 4

// MARK: - Samples

// A valid encoded message and the seed that made it.
private struct Sample {
    let seed: UInt64
    let bytes: [UInt8]

    var note: String {
        seedNote(seed)
    }
}

// `count` valid `type` messages, each from its own seed.
private func samples(_ type: MessageType, count: Int = 8) throws -> [Sample] {
    var seeds = WireRandom(seed: sampleSeed ^ UInt64(type.rawValue))
    var samples: [Sample] = []
    for _ in 0..<count {
        let seed = seeds.seed()
        var random = WireRandom(seed: seed)
        samples.append(Sample(seed: seed, bytes: try sampleBytes(type, &random)))
    }
    return samples
}

// The bytes of a random valid `type` message, the same for the same seed.
private func sampleBytes(_ type: MessageType, _ random: inout WireRandom) throws -> [UInt8] {
    let made = random.message(type)
    let message = try #require(made, "no random \(type) maker")
    return Array(try joinedBytes(message))
}

// Expects `stream`, sent to a decoder ready for `type`, to give `error`
// before any message.
private func expectError(
    _ stream: [UInt8],
    _ type: MessageType,
    _ error: WireError,
    note: String
) throws {
    let start = try readyDecoder(for: type)
    let run = decode(Data(stream), in: [0..<stream.count], with: start, note: note)
    #expect(run == DecodeRun(error: error), "\(note)")
}
