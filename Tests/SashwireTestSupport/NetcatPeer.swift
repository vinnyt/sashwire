import Foundation
import SashwirePOSIX

/// How the nc that `NetcatPeer` runs is signed. Apart from `.apple`, each
/// is a copy of /usr/bin/nc signed ad hoc (`codesign --sign -`, which uses
/// no identity or keychain), so only the flags and entitlements named
/// differ.
public enum NetcatSigning: Sendable, CaseIterable {
    /// /usr/bin/nc itself. Its file has no runtime flag
    /// (`codesign -dv` shows `flags=0x0`), but macOS runs it with the
    /// hardened runtime, as it does its own programs.
    case apple

    /// A copy without the hardened runtime.
    case plain

    /// A copy with the hardened runtime and no entitlements.
    case runtime

    /// With the hardened runtime and `get-task-allow`, which lets a
    /// debugger attach.
    case debuggable

    /// With the hardened runtime and `disable-library-validation`, which
    /// lets it load libraries another team signed.
    case libraryValidationOff

    /// With the hardened runtime and `allow-dyld-environment-variables`,
    /// which lets `DYLD_INSERT_LIBRARIES` load a library into it.
    case dyldVariables

    // The entitlement the copy is signed with, if any.
    var entitlement: String? {
        switch self {
        case .apple, .plain, .runtime: nil
        case .debuggable: "com.apple.security.get-task-allow"
        case .libraryValidationOff: "com.apple.security.cs.disable-library-validation"
        case .dyldVariables: "com.apple.security.cs.allow-dyld-environment-variables"
        }
    }
}

/// Why `NetcatPeer` couldn't run its peer.
public struct NetcatPeerError: Error, Equatable {
    /// The step that failed.
    public let step: String
}

/// Runs nc as a peer process: a client of a Unix socket of this process's.
public enum NetcatPeer {
    /// The signing identifier of every copy.
    public static let copyIdentifier = "nc-copy"

    private static let netcatPath = "/usr/bin/nc"
    private static let codesignPath = "/usr/bin/codesign"

    // The longest wait for nc to connect. Only a failing test reaches it.
    private static let connectLimit: Duration = .seconds(10)

    /// `body`'s result for the credentials of nc, signed as `signing`,
    /// connected to a listener of this process's own; they are read as
    /// soon as `accept` returns. nc is ended and waited for after, and its
    /// files removed.
    public static func run<Value>(
        _ signing: NetcatSigning,
        _ body: (PeerCredentials) async throws -> Value
    ) async throws -> Value {
        let directory = try makeDirectory()
        let result: Result<Value, any Error>
        do {
            let executable = try netcat(signed: signing, in: directory)
            result = .success(try await connected(executable, in: directory, body))
        } catch {
            result = .failure(error)
        }

        try FileManager.default.removeItem(at: directory)
        return try result.get()
    }

    // `body`'s result for the credentials of `executable` run as
    // `nc -U <socket>`, connected to a listener in `directory`.
    private static func connected<Value>(
        _ executable: URL,
        in directory: URL,
        _ body: (PeerCredentials) async throws -> Value
    ) async throws -> Value {
        let path = directory.appending(path: "nc.sock").path(percentEncoded: false)
        let listener = try UnixListener.bind(at: path)
        defer { listener.close() }

        let netcat = Process()
        netcat.executableURL = executable
        netcat.arguments = ["-U", path]
        // nc reads this pipe, which stays open, so nc runs until ended.
        netcat.standardInput = Pipe()
        netcat.standardOutput = FileHandle.nullDevice
        netcat.standardError = FileHandle.nullDevice
        // If nc ends without connecting, this ends the accept below.
        netcat.terminationHandler = { _ in listener.close() }
        try netcat.run()
        defer {
            netcat.terminate()
            netcat.waitUntilExit()
        }

        // A failure limit only: an nc that never connects fails the test.
        let watchdog = Task {
            try await Task.sleep(for: connectLimit)
            listener.close()
        }
        defer { watchdog.cancel() }

        let connection = try await listener.accept()
        defer { connection.close() }
        return try await body(connection.peerCredentials())
    }

    // /usr/bin/nc for `.apple`; otherwise a copy in `directory`, signed
    // ad hoc as `signing` says.
    private static func netcat(signed signing: NetcatSigning, in directory: URL) throws -> URL {
        let original = URL(filePath: netcatPath)
        guard signing != .apple else {
            return original
        }

        let copy = directory.appending(path: "nc")
        try FileManager.default.copyItem(at: original, to: copy)

        var arguments = ["--force", "--sign", "-", "--identifier", copyIdentifier]
        if signing != .plain {
            arguments += ["--options", "runtime"]
        }
        if let entitlement = signing.entitlement {
            let plist = directory.appending(path: "entitlements.plist")
            let entitlements = try PropertyListSerialization.data(
                fromPropertyList: [entitlement: true], format: .xml, options: 0)
            try entitlements.write(to: plist)
            arguments += ["--entitlements", plist.path(percentEncoded: false)]
        }

        try runCodesign(arguments + [copy.path(percentEncoded: false)])
        return copy
    }

    // Runs codesign with `arguments`; throws unless it succeeds.
    private static func runCodesign(_ arguments: [String]) throws {
        let codesign = Process()
        codesign.executableURL = URL(filePath: codesignPath)
        codesign.arguments = arguments
        codesign.standardOutput = FileHandle.nullDevice
        codesign.standardError = FileHandle.nullDevice
        try codesign.run()
        codesign.waitUntilExit()

        guard codesign.terminationStatus == 0 else {
            throw NetcatPeerError(step: "codesign")
        }
    }

    // A new directory of this run's own under $TMPDIR, named cs-<8 hex
    // digits> so a socket path in it stays under the 103-byte limit.
    private static func makeDirectory() throws -> URL {
        let name = "cs-\(UUID().uuidString.prefix(8))"
        let directory = FileManager.default.temporaryDirectory.appending(path: name)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700]
        )
        return directory
    }
}
