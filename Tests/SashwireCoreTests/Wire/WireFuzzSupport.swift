import Foundation
import Testing

@testable import SashwireCore

// Helpers the wire fuzz suites share: a driver that feeds a stream to a
// decoder and records what it made, and a check of WireLimits that
// measures decoded messages itself instead of calling the validators it
// checks.

// Every message type, read from the type codes, so a type added later is
// fuzzed too.
let allMessageTypes = (UInt8.min...UInt8.max).compactMap(MessageType.init(rawValue:))

// The types whose messages have a JSON body, in type-code order.
let jsonBodiedTypes = allMessageTypes.filter { type in
    var random = WireRandom(seed: 1)
    return random.message(type)?.jsonPayload != nil
}

// A decoder ready for a `type` message: new for hello, past the handshake
// for every other type.
func readyDecoder(for type: MessageType) throws -> WireDecoder {
    type == .hello ? WireDecoder() : try decoderAfterHello()
}

// MARK: - Driving the decoder

// What a decoder made of a stream: the messages it returned, in order,
// then the error that ended it, from `next()` or `finish()`, if any.
struct DecodeRun: Equatable {
    var messages: [Message] = []
    var error: WireError?
}

// Feeds `stream` to `start` in `pieces`, taking every whole message after
// each piece, then finishes. After each piece it expects the decoder's
// unread bytes (`bufferedByteCount`, a count, not capacity) to be the
// start of one message it could accept, and none after an error.
func decode(
    _ stream: Data,
    in pieces: [Range<Int>],
    with start: WireDecoder,
    note: String
) -> DecodeRun {
    var decoder = start
    var run = DecodeRun()
    for piece in pieces {
        decoder.append(stream[piece])
        do throws(WireError) {
            while let message = try decoder.next() {
                run.messages.append(message)
            }
        } catch {
            run.error = error
            #expect(decoder.bufferedByteCount == 0, "\(note)")
            return run
        }

        // Only the held bytes' header is read, so nothing large is copied.
        let held = stream[..<piece.upperBound].suffix(decoder.bufferedByteCount)
        expectPartialMessage(Data(held.prefix(WireLimits.headerBytes)), of: held.count, note: note)
    }

    do throws(WireError) {
        try decoder.finish()
    } catch {
        run.error = error
    }
    return run
}

// Expects the `heldBytes` a decoder kept once `next()` returned nil, which
// start with `header`, to be less than one message whose header it
// accepts: a length over zero and within its known type's limit. So the
// decoder only ever waits for bytes of a message it would take, never for
// one it must refuse.
private func expectPartialMessage(_ header: Data, of heldBytes: Int, note: String) {
    var reader = ByteReader(header)
    guard let declared = try? reader.uint32() else {
        return
    }

    #expect(declared > 0, "\(note)")
    #expect(heldBytes < WireLimits.headerBytes - 1 + Int(declared), "\(note)")
    guard let rawType = try? reader.uint8() else {
        return
    }

    guard let type = MessageType(rawValue: rawType) else {
        Issue.record("waiting on unknown type \(rawType), \(note)")
        return
    }

    #expect(Int(declared) <= WireLimits.maxLength(for: type), "\(note)")
}

// `message`'s segments in one, appended whole rather than byte by byte.
func joinedBytes(_ message: Message) throws(WireError) -> Data {
    try WireEncoder.encode(message).reduce(into: Data()) { $0.append($1) }
}

// MARK: - Checking decoded messages

// Expects a decoded `message` to keep every WireLimits limit, as measured
// here, and to come back unchanged when encoded and decoded again.
func expectValid(_ message: Message, note: String) throws {
    let breaches = limitBreaches(message)
    #expect(breaches.isEmpty, "\(message.type): \(breaches), \(note)")

    var decoder = try readyDecoder(for: message.type)
    do throws(WireError) {
        for segment in try WireEncoder.encode(message) {
            decoder.append(segment)
        }
        let again = try decoder.next()
        #expect(again == message, "\(message.type) changed when re-encoded, \(note)")
    } catch {
        Issue.record("decoded \(message.type) doesn't re-encode: \(error), \(note)")
    }
}

// How `message` breaks a WireLimits limit; empty when it keeps them all.
// Measured here rather than by the validators under test. Strings are
// found by reflection, so a string field added later is measured too.
func limitBreaches(_ message: Message) -> [String] {
    let longStrings = strings(in: message)
        .filter { $0.utf8.count > WireLimits.maxStringBytes }
        .map { "a \($0.utf8.count)-byte string" }
    return longStrings + countBreaches(message)
}

// Every String in `value` and in the values it holds. Data (frame pixels)
// holds bytes, not strings, so it is skipped.
private func strings(in value: Any) -> [String] {
    if let string = value as? String {
        return [string]
    }

    if value is Data {
        return []
    }

    return Mirror(reflecting: value).children.flatMap { strings(in: $0.value) }
}

private func countBreaches(_ message: Message) -> [String] {
    switch message {
    case .listReply(let apps):
        let windows = apps.reduce(0) { $0 + $1.windows.count }
        return breach(windows, 0...WireLimits.maxListWindows, "windows")
    case .launchReply(let app):
        return breach(app.windows.count, 1...WireLimits.maxListWindows, "windows")
    case .appsReply(let apps):
        return breach(apps.count, 0...WireLimits.maxInstalledApps, "apps")
    case .menuReply(let reply):
        let deepest = reply.entries.map { Int($0.level) }.max() ?? 0
        return breach(reply.entries.count, 0...WireLimits.maxMenuEntries, "menu entries")
            + breach(deepest, 0...WireLimits.maxMenuLevel, "as the deepest menu level")
    case .frame(let frame):
        return frameBreaches(frame)
    default:
        return []
    }
}

// Overhead of a frame message before its rects: the type byte, then
// windowID, sequence, width, height, bytesPerRow and the rect count.
private let frameMetadataBytes = 1 + 4 + 8 + 4 + 4 + 4 + 2

// Bytes of one dirty rect: x, y, width and height.
private let rectBytes = 16

private func frameBreaches(_ frame: Frame) -> [String] {
    let dimensions = 1...WireLimits.maxFrameDimension
    let width = Int(frame.width)
    let height = Int(frame.height)
    let rowBytes = Int(frame.bytesPerRow)
    let rects = frame.dirtyRects
    let length = frameMetadataBytes + rectBytes * rects.count + frame.pixels.count
    let outside = rects.filter {
        Int($0.x) + Int($0.width) > width || Int($0.y) + Int($0.height) > height
    }

    // Overflow-checked: an unchecked frame's height and rows can be huge.
    let image = height.multipliedReportingOverflow(by: rowBytes)
    let pixelsFit = !image.overflow && image.partialValue == frame.pixels.count

    return breach(width, dimensions, "pixels wide")
        + breach(height, dimensions, "pixels high")
        + breach(rowBytes, (width * Frame.bytesPerPixel)...Int.max, "bytes per row")
        + (pixelsFit ? [] : ["\(frame.pixels.count) pixel bytes for \(height) rows of \(rowBytes)"])
        + breach(rects.count, 0...WireLimits.maxDirtyRects, "dirty rects")
        + breach(outside.count, 0...0, "dirty rects outside the frame")
        + breach(length, 1...WireLimits.maxFrameBytes, "bytes in the message")
}

// `["<count> <what>"]` when `count` is outside `allowed`; otherwise empty.
// MARK: - Unchecked bytes

// `message` as a peer could send it, without the encoder's checks. Only
// for hello, frames and JSON bodies; body-less types have nothing to check.
func uncheckedBytes(_ message: Message) throws -> Data {
    switch message {
    case .hello(let hello):
        return helloBytes(version: hello.version, release: Data(hello.release.utf8))
    case .frame(let frame):
        return framed(type: .frame, body: uncheckedFrameBody(frame))
    default:
        return try unvalidatedBytes(message)
    }
}

private func uncheckedFrameBody(_ frame: Frame) -> Data {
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
    return writer.data
}
