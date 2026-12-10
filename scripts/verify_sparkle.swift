// Checks Sparkle EdDSA signatures as an installed copy will, so release.py
// publishes nothing it would refuse: an update archive's
// sparkle:edSignature, and the signature sign_update embeds at a feed's
// end. Ed25519 is CryptoKit's; this file only finds the bytes and the
// signatures.
//
//   xcrun swift verify_sparkle.swift PUBLIC_KEY [--archive FILE SIGNATURE]... [--feed FILE]...
//
// PUBLIC_KEY and SIGNATURE are base64, as SUPublicEDKey and
// sparkle:edSignature hold them. Prints a line per file. Exit status: 0
// when every signature verifies, 65 when one doesn't, 64 for bad usage
// (sysexits' EX_DATAERR and EX_USAGE).

import CryptoKit
import Foundation

enum Status: Int32 {
    case verified = 0
    case usage = 64
    case notVerified = 65
}

/// Why a file's signature doesn't verify, as printed.
struct NotVerified: Error {
    let reason: String
}

/// Ed25519's, in bytes.
enum Sizes {
    static let publicKey = 32
    static let signature = 64
}

/// The block sign_update appends to a feed: its signature of every byte
/// before the block, and their count. Sparkle reads the last one, up to
/// the first comment end after it.
enum FeedBlock {
    static let start = Data("<!-- sparkle-signatures:\n".utf8)
    static let end = Data("-->".utf8)
    static let signatureField = "edSignature:"
    static let lengthField = "length:"
}

/// One file to check: an archive, whose signature comes as an argument,
/// or a feed, which holds its own.
enum Check {
    case archive(path: String, signature: String)
    case feed(path: String)

    var path: String {
        switch self {
        case .archive(let path, _), .feed(let path):
            return path
        }
    }

    /// The file's name, as printed.
    var name: String { URL(fileURLWithPath: path).lastPathComponent }
}

let usage = "usage: verify_sparkle.swift PUBLIC_KEY [--archive FILE SIGNATURE]... [--feed FILE]..."

func decode(_ base64: String, bytes: Int, what: String) throws(NotVerified) -> Data {
    guard let data = Data(base64Encoded: base64), data.count == bytes else {
        throw NotVerified(reason: "\(what) isn't base64 of \(bytes) bytes")
    }
    return data
}

func publicKey(_ base64: String) throws(NotVerified) -> Curve25519.Signing.PublicKey {
    let raw = try decode(base64, bytes: Sizes.publicKey, what: "the public key")
    do {
        return try Curve25519.Signing.PublicKey(rawRepresentation: raw)
    } catch {
        throw NotVerified(reason: "the public key isn't an Ed25519 key")
    }
}

func read(_ check: Check) throws(NotVerified) -> Data {
    do {
        return try Data(contentsOf: URL(fileURLWithPath: check.path))
    } catch {
        throw NotVerified(reason: "\(check.name) can't be read: \(error.localizedDescription)")
    }
}

/// The text after `field` on the block's line that starts with it.
func field(_ field: String, in block: String) -> String? {
    let line = block.split(separator: "\n").first { $0.hasPrefix(field) }
    return line.map { $0.dropFirst(field.count).trimmingCharacters(in: .whitespaces) }
}

/// What a feed's signature covers, and the signature: every byte before
/// its last signature block, which must give their count.
func signedPart(of feed: Data, name: String) throws(NotVerified) -> (Data, signature: String) {
    guard let start = feed.range(of: FeedBlock.start, options: .backwards) else {
        throw NotVerified(reason: "\(name) has no sparkle-signatures block")
    }
    let rest = start.upperBound..<feed.endIndex
    guard let end = feed.range(of: FeedBlock.end, in: rest) else {
        throw NotVerified(reason: "\(name)'s sparkle-signatures block doesn't end")
    }

    let blockBytes = feed[start.upperBound..<end.lowerBound]
    guard let block = String(bytes: blockBytes, encoding: .utf8),
        let signature = field(FeedBlock.signatureField, in: block)
    else {
        throw NotVerified(reason: "\(name)'s sparkle-signatures block has no edSignature")
    }
    let content = feed[feed.startIndex..<start.lowerBound]
    guard let length = field(FeedBlock.lengthField, in: block), Int(length) == content.count else {
        let reason = "\(name)'s block doesn't count the \(content.count) bytes before it"
        throw NotVerified(reason: reason)
    }
    return (Data(content), signature)
}

func verify(_ check: Check, with key: Curve25519.Signing.PublicKey) throws(NotVerified) {
    let data = try read(check)
    let (content, base64): (Data, String)
    switch check {
    case .archive(_, let signature):
        (content, base64) = (data, signature)
    case .feed:
        (content, base64) = try signedPart(of: data, name: check.name)
    }

    let signature = try decode(base64, bytes: Sizes.signature, what: "\(check.name)'s signature")
    guard key.isValidSignature(signature, for: content) else {
        throw NotVerified(reason: "\(check.name) isn't signed with this public key")
    }
}

/// The checks the arguments after the key ask for, or nil if they make no sense.
func checks(_ arguments: ArraySlice<String>) -> [Check]? {
    var rest = arguments
    var checks: [Check] = []
    while let option = rest.popFirst() {
        switch option {
        case "--archive":
            guard let path = rest.popFirst(), let signature = rest.popFirst() else {
                return nil
            }
            checks.append(.archive(path: path, signature: signature))
        case "--feed":
            guard let path = rest.popFirst() else {
                return nil
            }
            checks.append(.feed(path: path))
        default:
            return nil
        }
    }
    return checks.isEmpty ? nil : checks
}

func printError(_ line: String) {
    FileHandle.standardError.write(Data((line + "\n").utf8))
}

func main(_ arguments: [String]) -> Status {
    guard let keyText = arguments.first, let checks = checks(arguments.dropFirst()) else {
        printError(usage)
        return .usage
    }

    let key: Curve25519.Signing.PublicKey
    do {
        key = try publicKey(keyText)
    } catch {
        printError(error.reason)
        return .notVerified
    }

    // Every file is checked, so one run names every one that fails.
    var status = Status.verified
    for check in checks {
        do {
            try verify(check, with: key)
            print("\(check.name): verified")
        } catch {
            printError(error.reason)
            status = .notVerified
        }
    }
    return status
}

exit(main(Array(CommandLine.arguments.dropFirst())).rawValue)
