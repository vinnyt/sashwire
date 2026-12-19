import Foundation
import Testing

@testable import SashwireCore

private func notes(_ place: WindowPlace?) -> AppEntry {
    AppEntry(
        pid: 200, bundleID: "com.apple.Notes", name: "Notes",
        windows: [WindowEntry(id: 7, title: "Groceries", width: 800, height: 600, place: place)])
}

// The sorted-key JSON body `message` is sent with.
private func json(_ message: Message) throws -> String {
    try #require(String(bytes: try unvalidatedBody(message), encoding: .utf8))
}

// A `listReply` body whose one window has `extra` (a `"place":…,` or
// nothing) among its keys, spelled as the app sends it.
private func listBody(window extra: String) -> Data {
    let window = #"{"height":600,"id":7,\#(extra)"title":"Groceries","width":800}"#
    let app = #"{"bundleID":"com.apple.Notes","name":"Notes","pid":200,"windows":[\#(window)]}"#
    return Data(#"{"apps":[\#(app)],"requestID":1}"#.utf8)
}

@Suite("Window places on the wire", .timeLimit(.minutes(1)))
struct WindowPlaceMessageTests {
    @Test("a listed window's place round-trips", arguments: WindowPlace.allCases)
    func placeRoundTrips(place: WindowPlace) throws {
        try expectRoundTrip(.listReply(1, [notes(place)]))
        try expectRoundTrip(.launchReply(1, notes(place)))
    }

    @Test("a window on screen has no place key; places are spelled as on the wire")
    func placeKey() throws {
        let onScreen = try json(.listReply(1, [notes(nil)]))
        let inDock = try json(.listReply(1, [notes(.dock)]))
        #expect(!onScreen.contains("place"))
        #expect(inDock.contains(#""place":"dock""#))
        #expect(WindowPlace.allCases.map(\.rawValue) == ["dock", "hiddenApp", "otherSpace"])
    }

    @Test("a list without places, as an app before this change sends it, is all on screen")
    func absentPlace() throws {
        var decoder = try decoderAfterHello()
        decoder.append(framed(type: .listReply, body: listBody(window: "")))
        #expect(try decoder.next() == .listReply(1, [notes(nil)]))
    }

    @Test("a place this side doesn't know makes the list malformed")
    func unknownPlace() throws {
        let body = listBody(window: #""place":"stage","#)
        try expectMalformed(framed(type: .listReply, body: body), .listReply)
    }

    @Test("a show's agreement round-trips, and a show without it has no key")
    func agreementOnTheWire() throws {
        let agreed = PaneSize(windowID: 7, pixelWidth: 800, pixelHeight: 460, bringHere: .agreed)
        try expectRoundTrip(.show(agreed))
        #expect(
            try json(.show(agreed))
                == #"{"bringHere":"agreed","pixelHeight":460,"pixelWidth":800,"windowID":7}"#)
        let plain = PaneSize(windowID: 7, pixelWidth: 800, pixelHeight: 460)
        #expect(try json(.show(plain)) == #"{"pixelHeight":460,"pixelWidth":800,"windowID":7}"#)
    }

    @Test("a show without the key, as a CLI before this change sends it, isn't agreed")
    func absentAgreement() throws {
        var decoder = try decoderAfterHello()
        let body = Data(#"{"pixelHeight":460,"pixelWidth":800,"windowID":7}"#.utf8)
        decoder.append(framed(type: .show, body: body))
        #expect(
            try decoder.next() == .show(PaneSize(windowID: 7, pixelWidth: 800, pixelHeight: 460)))
    }

    @Test("an agreement this side doesn't know makes the show malformed")
    func unknownAgreement() throws {
        let body = Data(
            #"{"bringHere":"maybe","pixelHeight":460,"pixelWidth":800,"windowID":7}"#.utf8)
        try expectMalformed(framed(type: .show, body: body), .show)
    }
}
