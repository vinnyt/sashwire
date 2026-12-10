import Foundation
import Testing

@testable import SashwireCore

@Suite("Wire encoder", .timeLimit(.minutes(1)))
struct WireEncoderTests {
    // A payload's keys must come out in one order, so a message has one
    // encoding: encode(decode(x)) == x, and a fuzz seed replays its bytes.
    @Test("a JSON message encodes to the same bytes every time", arguments: jsonBodiedTypes)
    func repeatableBytes(type: MessageType) throws {
        let seed = repeatSeed ^ UInt64(type.rawValue)
        var random = WireRandom(seed: seed)
        let made = random.message(type)
        let message = try #require(made, "no random \(type) maker")
        let encodings = try Set((0..<encodingCount).map { _ in try joinedBytes(message) })
        #expect(encodings.count == 1, "\(encodings.count) encodings of \(type), \(seedNote(seed))")
    }
}

private let repeatSeed: UInt64 = 0xCA5_0096_0001

// With key order not fixed, 200 encodings failed the suite in every run
// tried, but not each type in each run: menuReply passed in 1 of 8.
private let encodingCount = 200
