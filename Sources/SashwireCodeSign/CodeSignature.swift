// Checks a running process's code signature with Security. The process is
// named by its audit token, never by its PID: a PID can come to name
// another program, a token can't. Every check fails closed: one that
// can't be completed never reports `.satisfiesRequirement`.
//
// The `&` arguments below are Security's out-parameters, the only pointer
// use here. The one cast, in `running(_:)`, is explained there.

import Foundation
import SashwireCore
import Security

/// Why a code-signature check couldn't be made.
public enum CodeSignError: Error, Equatable, Sendable {
    /// No running process has the audit token: it has exited, or the token
    /// isn't an `audit_token_t` (32 bytes).
    case processGone

    /// The code requirement's text doesn't parse.
    case badRequirement
}

/// The team and identifier a process's code signature declares. They come
/// from the process: never trust them, and sanitise them before display.
public struct SigningIdentity: Equatable, Sendable {
    /// The signing team ID; nil when the signature has none (an ad hoc
    /// signature has no team) or the process is unsigned.
    public let teamID: String?

    /// The signing identifier; nil when the signature has none or the
    /// process is unsigned.
    public let identifier: String?

    /// An identity with `teamID` and `identifier`.
    public init(teamID: String?, identifier: String?) {
        self.teamID = teamID
        self.identifier = identifier
    }
}

extension SigningIdentity {
    // The identity in Security's signing information `information`. A
    // missing, empty or non-text value is nil.
    init(information: [String: Any]?) {
        self.init(
            teamID: Self.text(information?[kSecCodeInfoTeamIdentifier as String]),
            identifier: Self.text(information?[kSecCodeInfoIdentifier as String])
        )
    }

    private static func text(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty else {
            return nil
        }

        return text
    }
}

extension PeerRuntime {
    // The kernel's `CS_GET_TASK_ALLOW` (`<kern/cs_blobs.h>`): the process
    // has the `get-task-allow` entitlement, so a debugger may attach to it
    // even under the hardened runtime. Security names no constant for it.
    private static let getTaskAllow: UInt32 = 0x0000_0004

    // The runtime the kernel's status word in Security's dynamic signing
    // information `information` shows: `.hardened` only with the runtime
    // bit set and `getTaskAllow` clear. The word keeps the code
    // directory's flags at the same bits, so the hardened runtime is
    // `kSecCodeSignatureRuntime` (the kernel's `CS_RUNTIME`) there too. A
    // missing or non-number word is `.notHardened`.
    init(information: [String: Any]?) {
        guard let status = information?[kSecCodeInfoStatus as String] as? NSNumber else {
            self = .notHardened
            return
        }

        // uint32Value keeps the bits of a word stored as a signed number.
        let word = status.uint32Value
        let hardened = SecCodeSignatureFlags(rawValue: word).contains(.runtime)
        let debuggable = word & Self.getTaskAllow != 0
        self = hardened && !debuggable ? .hardened : .notHardened
    }
}

/// Checks the code signature of a running process, named by its audit
/// token (`PeerCredentials.auditToken.bytes`).
public enum CodeSignature {
    // The size of the kernel's `audit_token_t`.
    private static let auditTokenBytes = 32

    // kSecCSDefaultFlags: Security's default checks, with no flag that
    // relaxes them. Swift doesn't import that zero option by name, so it is
    // spelled as the empty set.
    private static let defaultFlags: SecCSFlags = []

    // Asks SecCodeCopySigningInformation for the team ID too.
    private static let signingInformationFlags = SecCSFlags(rawValue: kSecCSSigningInformation)

    // Asks SecCodeCopySigningInformation for the running code's status
    // word, which only the kernel holds.
    private static let dynamicInformationFlags = SecCSFlags(rawValue: kSecCSDynamicInformation)

    /// How the process with `auditToken` compares with the code requirement
    /// `requirement`. Throws `.badRequirement` when the requirement doesn't
    /// parse, and `.processGone` when no running process has the token.
    /// Any other failure of the check is `.failsRequirement`, never
    /// `.satisfiesRequirement`.
    public static func check(
        auditToken: Data,
        requirement: String
    ) throws(CodeSignError) -> PeerSignature {
        var compiled: SecRequirement?
        guard
            SecRequirementCreateWithString(requirement as CFString, defaultFlags, &compiled)
                == errSecSuccess,
            let compiled
        else {
            throw .badRequirement
        }

        let code = try guest(auditToken: auditToken)
        let status = SecCodeCheckValidity(code, defaultFlags, compiled)
        return signature(for: status) { identity(of: code) }
    }

    /// The signing identity of the process with `auditToken`. Throws
    /// `.processGone` when no running process has the token. Values the
    /// signature lacks, or that can't be read, are nil.
    public static func identity(auditToken: Data) throws(CodeSignError) -> SigningIdentity {
        identity(of: try guest(auditToken: auditToken))
    }

    /// Whether the process with `auditToken` runs with the hardened
    /// runtime, as the kernel reports it for that process rather than as
    /// its file on disk says. Throws `.processGone` when no running process
    /// has the token. A status that can't be read is `.notHardened`, never
    /// `.hardened`.
    public static func runtime(auditToken: Data) throws(CodeSignError) -> PeerRuntime {
        let code = try guest(auditToken: auditToken)
        var information: CFDictionary?
        guard
            SecCodeCopySigningInformation(running(code), dynamicInformationFlags, &information)
                == errSecSuccess
        else {
            return .notHardened
        }

        return PeerRuntime(information: information as? [String: Any])
    }

    // The signature SecCodeCheckValidity's `status` means. Any status but
    // success or "unsigned" fails the requirement, reporting `identity()`.
    static func signature(
        for status: OSStatus,
        identity: () -> SigningIdentity
    ) -> PeerSignature {
        switch status {
        case errSecSuccess:
            return .satisfiesRequirement
        case errSecCSUnsigned:
            return .unsigned
        default:
            let found = identity()
            return .failsRequirement(teamID: found.teamID, identifier: found.identifier)
        }
    }

    // The running code of the process with `auditToken`. Security rejects
    // a token whose PID now names another program (its pidversion differs).
    private static func guest(auditToken: Data) throws(CodeSignError) -> SecCode {
        guard auditToken.count == auditTokenBytes else {
            throw .processGone
        }

        let attributes = [kSecGuestAttributeAudit: auditToken] as CFDictionary
        var code: SecCode?
        guard
            SecCodeCopyGuestWithAttributes(nil, attributes, defaultFlags, &code)
                == errSecSuccess,
            let code
        else {
            throw .processGone
        }

        return code
    }

    // `code`, typed as SecCodeCopySigningInformation's Swift argument. In C
    // the running-code and static-code types are pointers to the same
    // `__SecCode` type, and the call takes either; only running code has
    // the dynamic information (SecCode.h). Swift imports them as two
    // classes, hence the cast, which changes no bits.
    private static func running(_ code: SecCode) -> SecStaticCode {
        unsafeBitCast(code, to: SecStaticCode.self)
    }

    // The identity in `code`'s signing information, read from its code on
    // disk. Nil values when it can't be read.
    private static func identity(of code: SecCode) -> SigningIdentity {
        var staticCode: SecStaticCode?
        var information: CFDictionary?
        guard SecCodeCopyStaticCode(code, defaultFlags, &staticCode) == errSecSuccess,
            let staticCode,
            SecCodeCopySigningInformation(staticCode, signingInformationFlags, &information)
                == errSecSuccess
        else {
            return SigningIdentity(information: nil)
        }

        return SigningIdentity(information: information as? [String: Any])
    }
}
