import Foundation
import Testing

@testable import SashwireCore

// Protocol 2 numbers requests and replies, names the request an error
// refuses or the window it is about, and adds `raise`.
@Suite("Protocol 2: ids and keyed errors", .timeLimit(.minutes(1)))
struct RequestIDMessageTests {
    @Test(
        "an error's id is written beside its code and message",
        arguments: [
            (
                ErrorReply(code: .noSuchWindow, message: "gone", key: .window(42)),
                #"{"code":"noSuchWindow","message":"gone","windowID":42}"#
            ),
            (
                ErrorReply(code: .internal, message: "busy", key: .request(7)),
                #"{"code":"internal","message":"busy","requestID":7}"#
            ),
            (
                ErrorReply(code: .internal, message: "busy"),
                #"{"code":"internal","message":"busy"}"#
            ),
            // Review Focus 1: the smallest and largest ids travel as they are.
            (
                ErrorReply(code: .internal, message: "busy", key: .request(0)),
                #"{"code":"internal","message":"busy","requestID":0}"#
            ),
            (
                ErrorReply(code: .internal, message: "busy", key: .request(.largest)),
                #"{"code":"internal","message":"busy","requestID":4294967295}"#
            ),
        ]
    )
    func errorBodies(reply: ErrorReply, body: String) throws {
        let expected = framed(type: .error, body: Data(body.utf8))
        #expect(Data(try WireEncoder.encode(.error(reply)).joined()) == expected)
        try expectRoundTrip(.error(reply))
    }

    // Review Focus 1.
    @Test("an error naming both a request and a window is malformed")
    func bothKeys() throws {
        let body = #"{"code":"internal","message":"x","requestID":1,"windowID":2}"#
        try expectMalformed(framed(type: .error, body: Data(body.utf8)), .error)
    }

    // Review Focus 1. A key that is present must hold a UInt32: null is
    // not read as "no id".
    @Test(
        "an error id that isn't a UInt32 is malformed",
        arguments: ["-1", "1.5", "4294967296", #""7""#, "null"]
    )
    func idNotUInt32(id: String) throws {
        for key in ["requestID", "windowID"] {
            let body = #"{"code":"internal","message":"x","\#(key)":\#(id)}"#
            try expectMalformed(framed(type: .error, body: Data(body.utf8)), .error)
        }
    }

    @Test("raise names its window, as type 0x13")
    func raiseBody() throws {
        let expected = framed(type: .raise, body: Data(#"{"windowID":42}"#.utf8))
        #expect(Data(try WireEncoder.encode(.raise(windowID: 42)).joined()) == expected)
        #expect(MessageType.raise.rawValue == 0x13)
        try expectRoundTrip(.raise(windowID: 42))
    }

    @Test("keyed and unkeyed change only the key")
    func keyedAndUnkeyed() {
        let reply = ErrorReply(code: .internal, message: "x")
        #expect(reply.keyed(.window(3)).key == .window(3))
        #expect(reply.keyed(.request(9)).unkeyed == reply)
        #expect(reply.keyed(.window(3)).code == .internal && reply.keyed(.window(3)).message == "x")
    }

    @Test(
        "requests and replies carry their id beside their payload",
        arguments: [
            (Message.listRequest(7), MessageType.listRequest, #"{"requestID":7}"#),
            (.appsRequest(8), .appsRequest, #"{"requestID":8}"#),
            (
                .launch(3, notes), .launch,
                #"{"bundleID":"com.apple.Notes","fileName":"Notes.app","folder":"system","requestID":3}"#
            ),
            (.menuRequest(5, windowID: 42), .menuRequest, #"{"requestID":5,"windowID":42}"#),
            (.listReply(7, []), .listReply, #"{"apps":[],"requestID":7}"#),
            (.appsReply(8, []), .appsReply, #"{"apps":[],"requestID":8}"#),
            (
                .launchReply(4, launched), .launchReply,
                #"{"bundleID":"com.apple.Notes","control":"granted","name":"Notes","pid":7,"requestID":4,"#
                    + #""windows":[{"height":400,"id":9,"title":"Groceries","width":600}]}"#
            ),
            (
                .menuReply(5, fileMenu), .menuReply,
                #"{"entries":[{"isEnabled":true,"level":0,"title":"File"}],"requestID":5,"windowID":42}"#
            ),
        ]
    )
    func requestBodies(message: Message, type: MessageType, body: String) throws {
        let expected = framed(type: type, body: Data(body.utf8))
        #expect(Data(try WireEncoder.encode(message).joined()) == expected)
        try expectRoundTrip(message)
    }

    // Review Focus 1.
    @Test(
        "ids 0 and 4294967295 round-trip in every request and reply",
        arguments: [RequestID(0), .largest]
    )
    func edgeIDsRoundTrip(id: RequestID) throws {
        for message in requestsAndReplies(id) {
            try expectRoundTrip(message)
        }
    }

    // Review Focus 1.
    @Test(
        "a request or reply with no requestID is malformed",
        arguments: [
            (MessageType.listRequest, "{}"), (.appsRequest, "{}"),
            (.launch, #"{"bundleID":"com.apple.Notes","fileName":"Notes.app","folder":"system"}"#),
            (.menuRequest, #"{"windowID":42}"#), (.listReply, #"{"apps":[]}"#),
            (.appsReply, #"{"apps":[]}"#),
            (
                .launchReply,
                #"{"bundleID":"com.apple.Notes","control":"granted","name":"Notes","pid":7,"#
                    + #""windows":[{"height":400,"id":9,"title":"Groceries","width":600}]}"#
            ),
            (
                .menuReply,
                #"{"entries":[{"isEnabled":true,"level":0,"title":"File"}],"windowID":42}"#
            ),
        ]
    )
    func missingID(type: MessageType, body: String) throws {
        try expectMalformed(framed(type: type, body: Data(body.utf8)), type)
    }

    // Review Focus 1.
    @Test(
        "a requestID that isn't a UInt32 is malformed",
        arguments: ["-1", "1.5", "4294967296", #""7""#, "null"]
    )
    func requestIDNotUInt32(id: String) throws {
        let body = #"{"requestID":\#(id)}"#
        try expectMalformed(framed(type: .listRequest, body: Data(body.utf8)), .listRequest)
    }

    // Review Focus 1.
    @Test(
        "protocol 1's body-less list and apps requests are malformed",
        arguments: [MessageType.listRequest, .appsRequest]
    )
    func bodylessMalformed(type: MessageType) throws {
        try expectMalformed(framed(type: type, body: Data()), type)
    }
}

private let notes = LaunchTarget(
    bundleID: "com.apple.Notes", folder: .system, fileName: "Notes.app")

// Notes started, with one window, as a `launchReply` sends it.
private let launched = AppEntry(
    pid: 7, bundleID: "com.apple.Notes", name: "Notes",
    windows: [WindowEntry(id: 9, title: "Groceries", width: 600, height: 400)])

// Window 42's app's menu, as a `menuReply` sends it.
private let fileMenu = MenuReply(
    windowID: 42, entries: [MenuEntry(level: 0, title: "File", isEnabled: true)])

// Every request and reply that carries a request id, naming `id`.
private func requestsAndReplies(_ id: RequestID) -> [Message] {
    let installed = InstalledApp(
        bundleID: "com.apple.Notes", name: "Notes", folder: .system, fileName: "Notes.app")
    return [
        .listRequest(id), .appsRequest(id), .launch(id, notes), .menuRequest(id, windowID: 42),
        .listReply(id, [launched]), .appsReply(id, [installed]), .launchReply(id, launched),
        .menuReply(id, fileMenu),
    ]
}
