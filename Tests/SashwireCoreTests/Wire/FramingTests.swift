import Foundation
import Testing

@testable import SashwireCore

@Suite("Wire framing", .timeLimit(.minutes(1)))
struct FramingTests {
    @Test("zero length is rejected")
    func zeroLength() {
        var decoder = WireDecoder()
        decoder.append(header(length: 0, type: MessageType.hello.rawValue))
        #expect(throws: WireError.emptyMessage) { try decoder.next() }
    }

    @Test("unknown type is rejected")
    func unknownType() {
        var decoder = WireDecoder()
        decoder.append(header(length: 1, type: 0xFF))
        #expect(throws: WireError.unknownType(0xFF)) { try decoder.next() }
    }

    @Test("oversize control message is rejected from the header alone")
    func oversizeControlRejectedEarly() {
        var decoder = WireDecoder()
        decoder.append(header(length: 60 << 20, type: MessageType.listReply.rawValue))
        #expect(throws: WireError.messageTooLarge(type: 0x03, length: 60 << 20)) {
            try decoder.next()
        }
    }

    @Test(
        "a message one byte over its size limit is rejected",
        arguments: [
            (MessageType.listReply, WireLimits.maxControlBytes + 1),
            (MessageType.frame, WireLimits.maxFrameBytes + 1),
        ]
    )
    func oneOverLimitRejected(type: MessageType, length: Int) {
        var decoder = WireDecoder()
        decoder.append(header(length: UInt32(length), type: type.rawValue))
        #expect(throws: WireError.messageTooLarge(type: type.rawValue, length: length)) {
            try decoder.next()
        }
    }

    @Test("first message must be hello")
    func handshakeRequired() {
        var decoder = WireDecoder()
        decoder.append(framed(type: .listRequest, body: Data()))
        #expect(throws: WireError.handshakeRequired) { try decoder.next() }
    }

    @Test("wrong version is reported with the peer's version")
    func versionMismatch() {
        var decoder = WireDecoder()
        decoder.append(helloBytes(version: 2))
        #expect(throws: WireError.versionMismatch(peer: 2)) { try decoder.next() }
    }

    // The version leads the frozen hello layout, so a mismatch is reported
    // even when the rest of a peer's hello doesn't match ours.
    @Test("a different version is reported before the rest of hello is checked")
    func versionCheckedFirst() {
        var decoder = WireDecoder()
        decoder.append(framed(type: .hello, body: Data([0x00, 0x02])))
        #expect(throws: WireError.versionMismatch(peer: 2)) { try decoder.next() }
    }

    @Test("second hello is rejected")
    func unexpectedHandshake() throws {
        var decoder = WireDecoder()
        decoder.append(helloBytes())
        decoder.append(helloBytes())
        #expect(try decoder.next() == .hello(.current))
        #expect(throws: WireError.unexpectedHandshake) { try decoder.next() }
    }

    @Test("hello with a short body is malformed")
    func shortHello() {
        var decoder = WireDecoder()
        decoder.append(framed(type: .hello, body: Data([0x00])))
        #expect(throws: WireError.malformed(.hello)) { try decoder.next() }
    }

    @Test("hello with invalid UTF-8 is malformed")
    func invalidUTF8Hello() {
        var decoder = WireDecoder()
        decoder.append(helloBytes(release: Data([0xC3, 0x28])))
        #expect(throws: WireError.malformed(.hello)) { try decoder.next() }
    }

    @Test("hello with a release over the string limit is malformed")
    func longReleaseHello() {
        let release = Data(repeating: 0x61, count: WireLimits.maxStringBytes + 1)
        var decoder = WireDecoder()
        decoder.append(helloBytes(release: release))
        #expect(throws: WireError.malformed(.hello)) { try decoder.next() }
    }

    @Test("hello whose release length runs past the body is malformed")
    func releaseLengthPastBody() {
        var body = ByteWriter()
        body.uint16(SashwireVersion.protocolVersion)
        body.uint16(10)
        body.bytes(Data("abc".utf8))
        var decoder = WireDecoder()
        decoder.append(framed(type: .hello, body: body.data))
        #expect(throws: WireError.malformed(.hello)) { try decoder.next() }
    }

    @Test("hello with trailing bytes is malformed")
    func trailingBytes() {
        var decoder = WireDecoder()
        decoder.append(framed(type: .hello, body: helloBody() + Data([0x00])))
        #expect(throws: WireError.malformed(.hello)) { try decoder.next() }
    }

    // listRequest is body-less, so any body bytes at all make it malformed,
    // whatever they hold.
    @Test("after the handshake, a body that doesn't decode is malformed")
    func undecodableBody() throws {
        var decoder = try decoderAfterHello()
        decoder.append(framed(type: .listRequest, body: Data([0xFF])))
        #expect(throws: WireError.malformed(.listRequest)) { try decoder.next() }
    }

    @Test("the encoder refuses a release over the string limit")
    func encoderRejectsLongRelease() {
        // Two UTF-8 bytes per character: the limit counts bytes.
        let release = String(repeating: "\u{E9}", count: WireLimits.maxStringBytes / 2 + 1)
        let hello = Hello(version: SashwireVersion.protocolVersion, release: release)
        #expect(throws: WireError.malformed(.hello)) { try WireEncoder.encode(.hello(hello)) }
    }

    @Test("leftover bytes at end of stream are truncation")
    func finishTruncated() {
        var decoder = WireDecoder()
        decoder.append(Data([0x00, 0x00, 0x00]))
        #expect(throws: WireError.truncated(bytes: 3)) { try decoder.finish() }
    }

    @Test("after an error the decoder stays failed")
    func poisoned() {
        var decoder = WireDecoder()
        decoder.append(header(length: 1, type: 0xFF))
        #expect(throws: WireError.unknownType(0xFF)) { try decoder.next() }
        decoder.append(helloBytes())
        #expect(throws: WireError.unknownType(0xFF)) { try decoder.next() }
    }

    // Unlike an unknown type, a failed hello is consumed, so only the
    // decoder's failed state can refuse the correct hello that follows.
    @Test("after a failed handshake a correct hello is refused")
    func failedHandshakeIsFinal() {
        var decoder = WireDecoder()
        decoder.append(helloBytes(version: 2))
        #expect(throws: WireError.versionMismatch(peer: 2)) { try decoder.next() }
        decoder.append(helloBytes())
        #expect(throws: WireError.versionMismatch(peer: 2)) { try decoder.next() }
    }

    // A hostile peer could keep sending after the error; none of it is kept.
    @Test("a failed decoder buffers nothing more")
    func failedDecoderDropsInput() {
        let oneMiB = 1 << 20
        var decoder = WireDecoder()
        decoder.append(header(length: 1, type: 0xFF))
        #expect(throws: WireError.unknownType(0xFF)) { try decoder.next() }
        decoder.append(Data(count: oneMiB))
        #expect(decoder.bufferedByteCount == 0)
    }

    @Test("after an error, finishing reports that error")
    func finishAfterError() {
        var decoder = WireDecoder()
        decoder.append(header(length: 1, type: 0xFF))
        #expect(throws: WireError.unknownType(0xFF)) { try decoder.next() }
        #expect(throws: WireError.unknownType(0xFF)) { try decoder.finish() }
    }

    @Test("hello round-trips")
    func helloRoundTrip() throws {
        var decoder = WireDecoder()
        for segment in try WireEncoder.encode(.hello(.current)) {
            decoder.append(segment)
        }
        #expect(try decoder.next() == .hello(.current))
        #expect(try decoder.next() == nil)
    }

    // Peers of every version rely on these exact bytes.
    @Test("hello is encoded in its frozen layout")
    func helloLayout() throws {
        let hello = Hello(version: 1, release: "1.2")
        let expected = Data([0, 0, 0, 8, 0x01, 0x00, 0x01, 0x00, 0x03, 0x31, 0x2E, 0x32])
        #expect(try WireEncoder.encode(.hello(hello)) == [expected])
    }

    @Test("a release at the string limit round-trips")
    func releaseAtLimit() throws {
        // Two UTF-8 bytes per character: exactly maxStringBytes bytes.
        let release = String(repeating: "\u{E9}", count: WireLimits.maxStringBytes / 2)
        let hello = Hello(version: SashwireVersion.protocolVersion, release: release)
        var decoder = WireDecoder()
        for segment in try WireEncoder.encode(.hello(hello)) {
            decoder.append(segment)
        }
        #expect(try decoder.next() == .hello(hello))
    }

    @Test("a message split into single bytes decodes")
    func byteByByte() throws {
        let bytes = Data(try WireEncoder.encode(.hello(.current)).joined())
        let last = try #require(bytes.last)
        var decoder = WireDecoder()
        for byte in bytes.dropLast() {
            decoder.append(Data([byte]))
            #expect(try decoder.next() == nil)
        }
        decoder.append(Data([last]))
        #expect(try decoder.next() == .hello(.current))
    }

    @Test("bytes after a whole message stay buffered")
    func remainderStaysBuffered() throws {
        let second = helloBytes()
        var decoder = WireDecoder()
        decoder.append(helloBytes() + second.prefix(3))
        #expect(try decoder.next() == .hello(.current))
        #expect(try decoder.next() == nil)

        // The kept bytes and the rest form the second hello.
        decoder.append(second.dropFirst(3))
        #expect(throws: WireError.unexpectedHandshake) { try decoder.next() }
    }

    @Test(
        "a message at its size limit waits for its body",
        arguments: [
            (MessageType.frame, WireLimits.maxFrameBytes),
            (MessageType.listReply, WireLimits.maxControlBytes),
        ]
    )
    func sizeLimitAccepted(type: MessageType, limit: Int) throws {
        var decoder = try decoderAfterHello()
        decoder.append(header(length: UInt32(limit), type: type.rawValue))
        #expect(try decoder.next() == nil)
    }

    @Test("a stream that ends between messages finishes cleanly")
    func finishClean() throws {
        let decoder = try decoderAfterHello()
        try decoder.finish()
    }

    @Test("current hello carries the build's versions")
    func currentHello() {
        #expect(Hello.current == Hello(version: 1, release: "1.0.1-dev"))
    }
}
