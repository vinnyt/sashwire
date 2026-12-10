import Foundation
import Testing

@testable import SashwireCore

// Helpers shared by the wire test suites.

// The 5-byte header that starts every message.
func header(length: UInt32, type: UInt8) -> Data {
    var writer = ByteWriter()
    writer.uint32(length)
    writer.uint8(type)
    return writer.data
}

// A whole message: a header declaring the right length, then `body`.
func framed(type: MessageType, body: Data) -> Data {
    header(length: UInt32(body.count + 1), type: type.rawValue) + body
}

// A hello body in the frozen layout, built by hand rather than by the
// encoder. `release` is raw bytes so tests can send invalid UTF-8.
func helloBody(
    version: UInt16 = SashwireVersion.protocolVersion,
    release: Data = Data(SashwireVersion.release.utf8)
) -> Data {
    var writer = ByteWriter()
    writer.uint16(version)
    writer.uint16(UInt16(release.count))
    writer.bytes(release)
    return writer.data
}

// A whole hello message.
func helloBytes(
    version: UInt16 = SashwireVersion.protocolVersion,
    release: Data = Data(SashwireVersion.release.utf8)
) -> Data {
    framed(type: .hello, body: helloBody(version: version, release: release))
}

// A decoder that has accepted this build's hello.
func decoderAfterHello() throws -> WireDecoder {
    var decoder = WireDecoder()
    decoder.append(helloBytes())
    #expect(try decoder.next() == .hello(.current))
    return decoder
}

// The JSON body of `message` without the encoder's limit checks, as a
// hostile or buggy peer could send it. Keys are sorted, so the body is the
// same in every run.
func unvalidatedBody(_ message: Message) throws -> Data {
    let payload = try #require(message.jsonPayload)
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return try encoder.encode(payload)
}

// `message` framed with its unvalidated JSON body.
func unvalidatedBytes(_ message: Message) throws -> Data {
    framed(type: message.type, body: try unvalidatedBody(message))
}

// Encodes `message` after a hello and expects the same message back.
func expectRoundTrip(
    _ message: Message,
    sourceLocation: SourceLocation = #_sourceLocation
) throws {
    var decoder = try decoderAfterHello()
    for segment in try WireEncoder.encode(message) {
        decoder.append(segment)
    }
    #expect(try decoder.next() == message, sourceLocation: sourceLocation)
    #expect(try decoder.next() == nil, sourceLocation: sourceLocation)
}

// Expects `bytes`, sent after a hello, to be rejected as a malformed `type`.
func expectMalformed(
    _ bytes: Data,
    _ type: MessageType,
    sourceLocation: SourceLocation = #_sourceLocation
) throws {
    var decoder = try decoderAfterHello()
    decoder.append(bytes)
    #expect(throws: WireError.malformed(type), sourceLocation: sourceLocation) {
        try decoder.next()
    }
}
