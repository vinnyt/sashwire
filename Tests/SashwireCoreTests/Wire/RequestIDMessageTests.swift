import Foundation
import Testing

@testable import SashwireCore

// Protocol 2 names the request an error refuses, or the window it is
// about, and adds `raise`.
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
}
