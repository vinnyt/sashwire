import Foundation
import Testing

@testable import SashwireCore

@Suite("Server policy")
struct ServerPolicyTests {
    private let policy = ServerPolicy(ownerUID: 501)

    @Test("Sashwire.app of the same user is trusted")
    func trustsSashwire() {
        let facts = ServerFacts(uid: 501, signature: .satisfiesRequirement)
        #expect(policy.evaluate(facts) == .trusted)
    }

    // The user is checked first, whatever the listener's signature.
    @Test(
        "a listener of another user is untrusted",
        arguments: [PeerSignature.satisfiesRequirement, .unsigned]
    )
    func distrustsOtherUser(signature: PeerSignature) {
        let facts = ServerFacts(uid: 0, signature: signature)
        #expect(policy.evaluate(facts) == .untrusted(.otherUser(uid: 0)))
    }

    // nil: the listener's facts couldn't be gathered.
    @Test(
        "a listener that isn't Sashwire.app is untrusted",
        arguments: [
            ServerFacts(
                uid: 501,
                signature: .failsRequirement(
                    teamID: "6M4Q9X8ZTT", identifier: "org.vinnyt.sashwire.cli")
            ),
            // Sashwire.app's names, but the signature fails the requirement.
            ServerFacts(
                uid: 501,
                signature: .failsRequirement(
                    teamID: "6M4Q9X8ZTT", identifier: "org.vinnyt.sashwire")
            ),
            ServerFacts(uid: 501, signature: .unsigned),
            nil,
        ] as [ServerFacts?]
    )
    func distrustsOthers(facts: ServerFacts?) {
        #expect(policy.evaluate(facts) == .untrusted(.notSashwire))
    }
}

// The listener read once as the connection is made and once its first
// message has arrived, when macOS names the process that wrote it.
@Suite("Server policy: after the first message")
struct ServerPolicyAnsweredTests {
    private let policy = ServerPolicy(ownerUID: 501)

    // Sashwire.app, named by one audit token.
    private static let sashwire = reading(token: 1, uid: 501, .satisfiesRequirement)

    // A reading of the process named by token `token`.
    private static func reading(token: UInt8, uid: UInt32, _ signature: PeerSignature)
        -> ServerReading
    {
        ServerReading(
            auditToken: Data(repeating: token, count: 32),
            facts: ServerFacts(uid: uid, signature: signature))
    }

    @Test("a first message from the Sashwire.app checked at connect is trusted")
    func trustsSameSashwire() {
        #expect(policy.evaluate(connected: Self.sashwire, answered: Self.sashwire) == .trusted)
    }

    @Test("a first message written by another process is untrusted, even another Sashwire.app")
    func distrustsOtherWriter() {
        let another = Self.reading(token: 2, uid: 501, .satisfiesRequirement)

        #expect(
            policy.evaluate(connected: Self.sashwire, answered: another) == .untrusted(.otherWriter)
        )
    }

    // nil: the reading couldn't be taken, as once the server's end closed.
    @Test(
        "a first message written by a process that isn't Sashwire.app is untrusted",
        arguments: [
            (reading(token: 2, uid: 501, .unsigned), ServerDenial.notSashwire),
            (
                reading(
                    token: 2, uid: 501,
                    .failsRequirement(teamID: "ABCDE12345", identifier: "org.vinnyt.sashwire")),
                .notSashwire
            ),
            (reading(token: 2, uid: 0, .satisfiesRequirement), .otherUser(uid: 0)),
            (nil, .notSashwire),
        ] as [(ServerReading?, ServerDenial)]
    )
    func distrustsImpostorWriter(answered: ServerReading?, denial: ServerDenial) {
        #expect(policy.evaluate(connected: Self.sashwire, answered: answered) == .untrusted(denial))
    }

    @Test("the listener read at connect must be Sashwire.app too")
    func judgesConnected() {
        let impostor = Self.reading(token: 1, uid: 501, .unsigned)

        #expect(
            policy.evaluate(connected: impostor, answered: Self.sashwire)
                == .untrusted(.notSashwire))
        #expect(
            policy.evaluate(connected: nil, answered: Self.sashwire) == .untrusted(.notSashwire))
    }
}
