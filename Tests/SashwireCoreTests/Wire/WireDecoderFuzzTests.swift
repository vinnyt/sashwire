import Foundation
import Testing

@testable import SashwireCore

// Fixed-seed random input for the wire decoder: random streams, fed whole
// and in pieces as a socket delivers them, and random valid messages for
// the round-trip property. A failure names the seed that replays its case.
@Suite("Wire decoder fuzzing", .timeLimit(.minutes(1)))
struct WireDecoderFuzzTests {
    // Each stream is decoded once whole and once in random pieces; the
    // pieces must give the same result, so only the whole run's messages
    // need checking.
    @Test("a random stream decodes alike whole or in pieces, to valid messages or an error")
    func randomStreams() throws {
        var seeds = WireRandom(seed: streamSeed)
        var decodedTypes = Set<MessageType>()
        var errorKinds = Set<String>()
        for _ in 0..<streamCount {
            let seed = seeds.seed()
            var random = WireRandom(seed: seed)
            let stream = random.stream()
            let note = seedNote(seed)
            let whole = decode(stream, in: [0..<stream.count], with: WireDecoder(), note: note)
            let pieces = random.pieces(of: stream.count)
            let pieced = decode(stream, in: pieces, with: WireDecoder(), note: note)
            #expect(pieced == whole, "\(note)")
            for message in whole.messages {
                try expectValid(message, note: note)
            }
            decodedTypes.formUnion(whole.messages.map(\.type))
            errorKinds.formUnion(whole.error.map { [kind(of: $0)] } ?? [])
        }

        // Unless every type decodes and every error, malformed of every
        // type included, happens, the streams reach too little to test.
        #expect(decodedTypes == Set(allMessageTypes))
        let missing = allErrorKinds.subtracting(errorKinds).sorted()
        #expect(errorKinds == allErrorKinds, "never reached: \(missing)")
    }

    // Both directions: decode(encode(m)) == m, and encode(decode(x)) == x
    // byte for byte for the bytes x the encoder writes.
    @Test("random valid messages round-trip unchanged", arguments: allMessageTypes)
    func roundTrip(type: MessageType) throws {
        var seeds = WireRandom(seed: roundTripSeed ^ UInt64(type.rawValue))
        let start = try readyDecoder(for: type)
        for _ in 0..<roundTripCount {
            let seed = seeds.seed()
            var random = WireRandom(seed: seed)
            let made = random.message(type)
            let message = try #require(made, "no random \(type) maker")
            let bytes = try #require(encodedBytes(message), "\(seedNote(seed))")

            let run = decode(bytes, in: [0..<bytes.count], with: start, note: seedNote(seed))
            #expect(run == DecodeRun(messages: [message]), "\(seedNote(seed))")
            #expect(run.messages.map(encodedBytes) == [bytes], "\(seedNote(seed))")
        }
    }

    // The encoder sorts keys, but a peer may write them in any order, as
    // 0.4.0 did. Reverse sorted order is one the encoder never writes.
    @Test("a JSON body decodes alike whatever its key order", arguments: jsonBodiedTypes)
    func anyKeyOrder(type: MessageType) throws {
        var seeds = WireRandom(seed: keyOrderSeed ^ UInt64(type.rawValue))
        var reordered = 0
        for _ in 0..<keyOrderCount {
            let seed = seeds.seed()
            var random = WireRandom(seed: seed)
            let made = random.message(type)
            let message = try #require(made, "no random \(type) maker")
            let body = try unvalidatedBody(message)
            let reversed = try JSONDecoder().decode(JSONValue.self, from: body).reverseSorted()
            reordered += reversed == body ? 0 : 1

            var decoder = try decoderAfterHello()
            decoder.append(framed(type: type, body: reversed))
            let decoded = try? decoder.next()
            #expect(decoded == message, "\(seedNote(seed))")
        }

        // Unless some bodies change order, the test checks nothing.
        #expect(reordered > 0 || oneKeyTypes.contains(type), "no \(type) body changed order")
    }
}

// Base seeds. Each case draws its own seed from one of these.
private let streamSeed: UInt64 = 0xCA5_0044_0001
private let roundTripSeed: UInt64 = 0xCA5_0044_0003

private let keyOrderSeed: UInt64 = 0xCA5_0096_0002

private let streamCount = 2_000
private let roundTripCount = 200
private let keyOrderCount = 20

// Types whose bodies have no object of two or more keys, so they have only
// one key order.
private let oneKeyTypes: Set<MessageType> = [
    .listRequest, .hide, .clientInfo, .appsRequest, .raise,
]

// Every WireError case, with `malformed` once for each message type.
private let allErrorKinds = Set(
    [
        "emptyMessage", "messageTooLarge", "unknownType", "handshakeRequired",
        "unexpectedHandshake", "versionMismatch", "truncated",
    ] + allMessageTypes.map { "malformed(\($0))" }
)

// The case of `error`, with its type if it is `malformed`: such as
// "truncated" or "malformed(frame)".
private func kind(of error: WireError) -> String {
    guard case .malformed(let type) = error else {
        return String(String(describing: error).prefix { $0 != "(" })
    }

    return "malformed(\(type))"
}

// All of `message`'s segments in one, or nil if the encoder refuses it.
private func encodedBytes(_ message: Message) -> Data? {
    try? joinedBytes(message)
}

// Any JSON value, read with JSONDecoder: JSONSerialization drops a string's
// leading U+FEFF, which random strings hold.
private indirect enum JSONValue: Decodable {
    case object([String: JSONValue])
    case array([JSONValue])
    case string(String)
    case bool(Bool)
    case integer(Int64)
    case number(Double)
    case null

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int64.self) {
            self = .integer(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    // This value as JSON, with each object's keys in reverse sorted order.
    // JSONEncoder writes the strings, numbers and booleans.
    func reverseSorted() throws -> Data {
        let comma = Data(",".utf8)
        switch self {
        case .object(let members):
            let written = try members.sorted { $0.key > $1.key }.map { key, value in
                try JSONEncoder().encode(key) + Data(":".utf8) + value.reverseSorted()
            }
            return Data("{".utf8) + Data(written.joined(separator: comma)) + Data("}".utf8)
        case .array(let elements):
            let written = try elements.map { try $0.reverseSorted() }
            return Data("[".utf8) + Data(written.joined(separator: comma)) + Data("]".utf8)
        case .string(let value):
            return try JSONEncoder().encode(value)
        case .bool(let value):
            return try JSONEncoder().encode(value)
        case .integer(let value):
            return try JSONEncoder().encode(value)
        case .number(let value):
            return try JSONEncoder().encode(value)
        case .null:
            return Data("null".utf8)
        }
    }
}

extension WireRandom {
    // Half the time a hello first, then one to four segments, each noise,
    // a plausible header over a noise body, or a valid message.
    fileprivate mutating func stream() -> Data {
        var stream = chance(50) ? helloBytes() : Data()
        for _ in 0..<int(in: 1...4) {
            switch int(in: 1...3) {
            case 1:
                stream += bytes(int(in: 0...64))
            case 2:
                stream += plausibleMessage()
            default:
                stream += validMessage()
            }
        }
        return stream
    }

    // A header of a random type, sometimes unknown, and length, sometimes 0
    // or at or past the limit, over up to about 100 noise bytes. Half the
    // hello bodies start with the right version, to get past that check.
    private mutating func plausibleMessage() -> Data {
        let type = chance(90) ? element(allMessageTypes) : nil
        let limit = type.map(WireLimits.maxLength(for:)) ?? WireLimits.maxControlBytes
        let length = chance(20) ? element([0, 1, limit, limit + 1]) : int(in: 1...97)

        var body = ByteWriter()
        if type == .hello && chance(50) {
            body.uint16(SashwireVersion.protocolVersion)
        }
        let bodyBytes = max(0, min(length - 1, 96) + int(in: -2...2))
        body.bytes(bytes(max(0, bodyBytes - body.data.count)))
        return header(length: UInt32(length), type: type?.rawValue ?? integer()) + body.data
    }

    // A valid message's bytes, the same for the same seed.
    private mutating func validMessage() -> Data {
        guard let sample = message(element(allMessageTypes)),
            let bytes = encodedBytes(sample)
        else {
            return Data()
        }

        return bytes
    }
}
