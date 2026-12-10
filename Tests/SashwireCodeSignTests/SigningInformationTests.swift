import Foundation
import SashwireCore
import Security
import Testing

@testable import SashwireCodeSign

// Security's signing-information keys for the team ID and identifier.
private let teamKey = kSecCodeInfoTeamIdentifier as String
private let identifierKey = kSecCodeInfoIdentifier as String

// The dynamic information's key for the kernel's status word of a running
// process, and status words read from running programs: Sashwire.app
// 0.4.0 (hardened runtime, bit 0x10000), an ad hoc copy of nc without it,
// and one with it and `get-task-allow` (bit 0x4).
private let statusKey = kSecCodeInfoStatus as String
private let hardenedStatus: UInt32 = 0x2201_1311
private let plainStatus: UInt32 = 0x2200_0201
private let debuggableStatus: UInt32 = 0x2201_1315

// What CodeSignature makes of the values Security reports, without a
// process: they stand in for Security's answers.
@Suite("Signing information")
struct SigningInformationTests {
    @Test(
        "each validity status maps to a signature",
        arguments: [
            (errSecSuccess, PeerSignature.satisfiesRequirement),
            (errSecCSUnsigned, .unsigned),
            (errSecCSReqFailed, .failsRequirement(teamID: "TEAM", identifier: "ident")),
            (errSecCSSignatureFailed, .failsRequirement(teamID: "TEAM", identifier: "ident")),
        ]
    )
    func statusMapsToSignature(status: OSStatus, expected: PeerSignature) {
        let identity = SigningIdentity(teamID: "TEAM", identifier: "ident")

        #expect(CodeSignature.signature(for: status) { identity } == expected)
    }

    @Test(
        "missing or empty signing values are nil",
        arguments: [
            (nil, SigningIdentity(teamID: nil, identifier: nil)),
            ([:], SigningIdentity(teamID: nil, identifier: nil)),
            ([teamKey: "", identifierKey: ""], SigningIdentity(teamID: nil, identifier: nil)),
            (
                [teamKey: "TEAM", identifierKey: "ident"],
                SigningIdentity(teamID: "TEAM", identifier: "ident")
            ),
        ] as [([String: String]?, SigningIdentity)]
    )
    func signingValuesMapToIdentity(information: [String: String]?, expected: SigningIdentity) {
        #expect(SigningIdentity(information: information) == expected)
    }

    @Test("signing values that aren't text are nil")
    func nonTextSigningValuesAreNil() {
        let information: [String: Any] = [teamKey: 42, identifierKey: Data("ident".utf8)]

        let identity = SigningIdentity(information: information)

        #expect(identity == SigningIdentity(teamID: nil, identifier: nil))
    }

    @Test(
        "the runtime bit without get-task-allow is the hardened runtime; anything else is not",
        arguments: [
            ([statusKey: NSNumber(value: hardenedStatus)], PeerRuntime.hardened),
            ([statusKey: NSNumber(value: plainStatus)], .notHardened),
            ([statusKey: NSNumber(value: debuggableStatus)], .notHardened),
            // A word with its top bit set, stored as a signed number, keeps
            // its bits.
            ([statusKey: NSNumber(value: Int32(bitPattern: 0x8001_0000))], .hardened),
            ([statusKey: "\(hardenedStatus)"], .notHardened),
            ([teamKey: "TEAM"], .notHardened),
            (nil, .notHardened),
        ] as [([String: any Sendable]?, PeerRuntime)]
    )
    func statusMapsToRuntime(information: [String: any Sendable]?, expected: PeerRuntime) {
        #expect(PeerRuntime(information: information) == expected)
    }
}
