import Foundation
import SashwireTestSupport
import Testing

@testable import SashwireCLI
@testable import SashwireCore

@Suite("App link", .timeLimit(.minutes(1)))
struct AppLinkTests {
    private static let refusal = ErrorReply(code: .notAllowed, message: "Sharing is off.")

    @Test("the handshake sends hello and accepts the app's hello")
    func handshake() async throws {
        let link = FakeLink([.message(.hello(.current))])

        try await AppLink(link).handshake()

        #expect(link.sent == [.hello(.current)])
    }

    @Test("the handshake fails when the app's first reply isn't hello")
    func handshakeNeedsHello() async {
        let link = FakeLink([.message(.listReply(1, []))])

        await #expect(throws: CLIFailure.unexpectedReply) {
            try await AppLink(link).handshake()
        }
    }

    @Test("a hello of another protocol version is a version mismatch")
    func helloOfAnotherVersion() async {
        let link = FakeLink([.message(.hello(Hello(version: 1, release: "1.1.0")))])

        await #expect(throws: CLIFailure.versionMismatch(ours: 2, peer: 1)) {
            try await AppLink(link).handshake()
        }
    }

    @Test("requests are numbered from 1 in each run")
    func requestsNumbered() async throws {
        let link = FakeLink([
            .message(.hello(.current)), .message(.listReply(1, [])), .message(.appsReply(2, [])),
        ])
        let appLink = AppLink(link)

        try await appLink.handshake()
        _ = try await appLink.windows()
        _ = try await appLink.installedApps()

        #expect(link.sent == [.hello(.current), .listRequest(1), .appsRequest(2)])
    }

    // Each one-shot request is the run's first, 1; each reply names 2.
    @Test("a reply naming another request is an unexpected reply")
    func replyOfAnotherRequest() async {
        let notes = LaunchTarget(
            bundleID: "com.apple.Notes", folder: .system, fileName: "Notes.app")
        let started = AppFixtures.notes(7, "Groceries")

        await #expect(throws: CLIFailure.unexpectedReply) {
            try await AppLink(FakeLink([.message(.listReply(2, []))])).windows()
        }
        await #expect(throws: CLIFailure.unexpectedReply) {
            try await AppLink(FakeLink([.message(.appsReply(2, []))])).installedApps()
        }
        await #expect(throws: CLIFailure.unexpectedReply) {
            try await AppLink(FakeLink([.message(.launchReply(2, started))])).launch(notes)
        }
    }

    @Test(
        "an error refusing a one-shot request is the app's message, whatever its key",
        arguments: [nil, ErrorKey.request(1), .window(42)]
    )
    func oneShotRefusal(key: ErrorKey?) async {
        let reply = ErrorReply(code: .internal, message: "no", key: key)
        let link = FakeLink([.message(.error(reply))])

        await #expect(throws: CLIFailure.server(reply)) {
            try await AppLink(link).windows()
        }
    }

    @Test("an error reply becomes a server failure")
    func errorReplyBecomesServer() async {
        let link = FakeLink([.message(.error(Self.refusal))])

        await #expect(throws: CLIFailure.server(Self.refusal)) {
            try await AppLink(link).reply()
        }
    }

    @Test("next returns an error reply as a message")
    func nextReturnsError() async throws {
        let link = FakeLink([.message(.error(Self.refusal)), .message(.listReply(1, []))])
        let appLink = AppLink(link)

        #expect(try await appLink.next() == .error(Self.refusal))
        #expect(try await appLink.next() == .listReply(1, []))
    }

    @Test("a peer of another protocol version is a version mismatch")
    func versionMismatchMapped() async {
        let link = FakeLink([.failure(WireError.versionMismatch(peer: 1))])

        await #expect(throws: CLIFailure.versionMismatch(ours: 2, peer: 1)) {
            try await AppLink(link).reply()
        }
    }

    @Test(
        "a socket error means the app is gone",
        arguments: [EPIPE, ENOTCONN, ECONNRESET]
    )
    func socketErrorIsConnectionLost(code: Int32) async {
        let link = FakeLink([.socketFailure(code)])

        await #expect(throws: CLIFailure.connectionLost) {
            try await AppLink(link).reply()
        }
    }

    @Test("bytes that break the protocol lose the connection")
    func otherErrorIsConnectionLost() async {
        let link = FakeLink([.failure(WireError.truncated(bytes: 3))])

        await #expect(throws: CLIFailure.connectionLost) {
            try await AppLink(link).reply()
        }
    }

    @Test("the app closing the connection is reported as closed")
    func eofIsServerClosed() async {
        let link = FakeLink([])

        await #expect(throws: CLIFailure.serverClosed) {
            try await AppLink(link).reply()
        }
    }

    @Test("the end of the connection after a failed send is a lost connection")
    func heldSendFailureThenEOFIsConnectionLost() async {
        let link = FakeLink([], sending: .failsAfter(0))
        let appLink = AppLink(link)

        await appLink.send(.listRequest(1))

        await #expect(throws: CLIFailure.connectionLost) {
            try await appLink.reply()
        }
    }

    @Test("a reply sent before a send failed is still read")
    func replyAfterSendFailure() async throws {
        let link = FakeLink([.message(.error(Self.refusal))], sending: .failsAfter(0))
        let appLink = AppLink(link)

        await appLink.send(.listRequest(1))

        await #expect(throws: CLIFailure.server(Self.refusal)) {
            try await appLink.reply()
        }
        #expect(link.attempted == [.listRequest(1)])
    }

    @Test("a reply other than an error is returned")
    func replyReturnsMessage() async throws {
        let link = FakeLink([.message(.listReply(1, []))])

        #expect(try await AppLink(link).reply() == .listReply(1, []))
    }

    @Test("closing the link closes the connection")
    func closeClosesConnection() async {
        let link = FakeLink([])

        await AppLink(link).close()

        #expect(link.closeCount == 1)
    }

    @Test("closing the link again closes nothing")
    func closeTwiceClosesOnce() async {
        let link = FakeLink([])
        let appLink = AppLink(link)

        await appLink.close()
        await appLink.close()

        #expect(link.closeCount == 1)
    }

    @Test("nothing is sent once the link is closed")
    func sendAfterCloseSendsNothing() async {
        let link = FakeLink([])
        let appLink = AppLink(link)

        await appLink.close()
        await appLink.send(.hide(windowID: 42))

        #expect(link.attempted.isEmpty)
    }
}
