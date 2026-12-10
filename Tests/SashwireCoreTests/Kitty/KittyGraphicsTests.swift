import Foundation
import Testing

@testable import SashwireCore

/// String terminator: ends every graphics command.
private let terminator = "\u{1B}\\"

/// The first command's control data for `image(payloadBytes:)`, with `m`.
private func firstControl(more: Int) -> String {
    "\u{1B}_Ga=T,f=24,o=z,s=2,v=1,i=1,p=1,c=74,r=23,C=1,q=2,m=\(more);"
}

/// A 2 × 1 pixel image over 74 × 23 cells with `payloadBytes` zero bytes.
private func image(payloadBytes: Int) -> KittyImage {
    KittyImage(
        imageID: 1, placementID: 1, pixelWidth: 2, pixelHeight: 1, columns: 74, rows: 23,
        payload: Data(count: payloadBytes))
}

/// The commands in `output`, each with its terminator.
private func commands(in output: Data) throws -> [String] {
    let text = try #require(String(bytes: output, encoding: .utf8))
    #expect(text.hasSuffix(terminator))
    return text.components(separatedBy: terminator).dropLast().map { $0 + terminator }
}

/// The payload of `command`: from after the first `;` to the terminator.
private func payload(of command: String) -> Substring {
    guard let semicolon = command.firstIndex(of: ";") else {
        return ""
    }
    return command[command.index(after: semicolon)...].dropLast(terminator.count)
}

/// `count` base64 characters of zero bytes.
private func zeros(_ count: Int) -> String {
    String(repeating: "A", count: count)
}

@Suite("Kitty graphics commands")
struct KittyGraphicsTests {
    @Test("chunk size, probe id and the probe's accepting reply are the spec's values")
    func constants() {
        #expect(KittyGraphics.chunkSize == 4096)
        #expect(KittyGraphics.probeImageID == 31)
        #expect(KittyGraphics.probeAccepted == "OK")
    }

    @Test("a small image is one command with every key")
    func singleChunk() {
        let output = KittyGraphics.transmitAndPlace(image(payloadBytes: 3))
        #expect(
            String(bytes: output, encoding: .utf8)
                == "\u{1B}_Ga=T,f=24,o=z,s=2,v=1,i=1,p=1,c=74,r=23,C=1,q=2,m=0;AAAA\u{1B}\\")
    }

    @Test("a payload of exactly 4096 base64 bytes is one command")
    func exactly4096IsOneChunk() throws {
        let output = KittyGraphics.transmitAndPlace(image(payloadBytes: 3072))
        #expect(try commands(in: output) == [firstControl(more: 0) + zeros(4096) + terminator])
    }

    @Test("a longer payload is split after 4096 base64 bytes")
    func splitsAt4096() throws {
        let output = KittyGraphics.transmitAndPlace(image(payloadBytes: 3075))
        #expect(
            try commands(in: output) == [
                firstControl(more: 1) + zeros(4096) + terminator,
                "\u{1B}_Gm=0,q=2;AAAA\u{1B}\\",
            ])
    }

    @Test("later chunks carry only m and q")
    func middleChunksCarryOnlyMAndQ() throws {
        let output = KittyGraphics.transmitAndPlace(image(payloadBytes: 6147))
        let sent = try commands(in: output)
        #expect(sent.count == 3)
        #expect(sent.dropFirst().first == "\u{1B}_Gm=1,q=2;" + zeros(4096) + "\u{1B}\\")
        #expect(sent.last == "\u{1B}_Gm=0,q=2;AAAA\u{1B}\\")
    }

    @Test("chunk payloads join to the payload's base64, in order")
    func chunksJoinToPayload() throws {
        let original = Data((0..<9000).map { i in UInt8(i % 256) })
        let output = KittyGraphics.transmitAndPlace(
            KittyImage(
                imageID: 7, placementID: 9, pixelWidth: 1, pixelHeight: 1, columns: 1, rows: 1,
                payload: original))

        let joined = try commands(in: output).map(payload(of:)).joined()
        #expect(joined == original.base64EncodedString())
    }

    @Test("an empty payload is still one command")
    func emptyPayload() throws {
        let output = KittyGraphics.transmitAndPlace(image(payloadBytes: 0))
        #expect(try commands(in: output) == [firstControl(more: 0) + terminator])
    }

    @Test("delete frees the image's data")
    func deleteFreesData() {
        #expect(KittyGraphics.delete(imageID: 1) == "\u{1B}_Ga=d,d=I,i=1,q=2\u{1B}\\")
    }

    // A frame is drawn as many tile images; one command removes them all.
    @Test("deleting every image frees their data")
    func deleteAllFreesData() {
        #expect(KittyGraphics.deleteAll == "\u{1B}_Ga=d,d=A,q=2\u{1B}\\")
    }

    @Test("the detection query matches the spec")
    func queryMatchesSpec() {
        #expect(KittyGraphics.query == "\u{1B}_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA\u{1B}\\")
    }
}
