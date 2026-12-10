import Foundation

/// Where Sashwire.app's socket lives:
/// `~/Library/Application Support/Sashwire/sashwire.sock`.
public enum SocketLocation {
    /// The name of the socket's directory, inside Application Support.
    public static let directoryName = "Sashwire"

    /// The name of the socket file.
    public static let socketName = "sashwire.sock"

    /// The longest socket path, in bytes of UTF-8: `sun_path` holds 104
    /// bytes, including the NUL that ends the path.
    public static let maxPathBytes = 103

    // Where Application Support is, relative to a home directory.
    private static let applicationSupport = "Library/Application Support"

    // The buffer a home directory lookup starts with, and the most it
    // grows to: user database entries are far smaller.
    private static let initialEntryBytes = 4096
    private static let maxEntryBytes = 1 << 20

    // Last path components that aren't names. After a trailing "/", or
    // with "." or "..", the kernel resolves the component before them,
    // following a symlink there even when told not to follow one.
    private static let nonNames: Set<Substring> = ["", ".", ".."]

    /// The socket's directory for the user whose home is `home`.
    public static func directory(home: String) -> String {
        "\(home)/\(applicationSupport)/\(directoryName)"
    }

    /// The socket's path for the user whose home is `home`.
    public static func socket(home: String) -> String {
        "\(directory(home: home))/\(socketName)"
    }

    /// The home directory of this process's effective user, who owns the
    /// files it makes, from the user database rather than the `HOME`
    /// environment variable, which the caller's environment sets. Throws
    /// `getpwuid_r` with `ENOENT` when the user has no entry, or no home
    /// directory that is an absolute UTF-8 path.
    public static func userHome() throws(SystemError) -> String {
        try home(of: geteuid(), bufferBytes: initialEntryBytes)
    }

    // Whether `path` ends in a name: not in "/", "." or "..", after which
    // O_NOFOLLOW and lstat would look past a symlink.
    static func endsInName(_ path: String) -> Bool {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        return !nonNames.contains(components.last ?? "")
    }

    // `home`, read from the user database, if it's an absolute path; nil
    // means the entry has none in UTF-8. Throws ENOENT otherwise: the
    // socket can't live under it.
    static func usableHome(_ home: String?) throws(SystemError) -> String {
        guard let home, home.hasPrefix("/") else {
            throw SystemCall.failure("getpwuid_r", code: ENOENT)
        }

        return home
    }

    // `uid`'s home directory in the user database, read into a buffer that
    // starts at `bufferBytes` (> 0) and doubles while the entry doesn't
    // fit. Throws as `userHome()` does.
    static func home(of uid: uid_t, bufferBytes: Int) throws(SystemError) -> String {
        // Zero would never grow, and the lookup would never end.
        precondition(bufferBytes > 0, "a home lookup needs a buffer of at least one byte")
        var size = bufferBytes
        while size <= maxEntryBytes {
            if let home = try lookUpHome(of: uid, scratchBytes: size) {
                return home
            }

            size *= 2
        }
        throw SystemCall.failure("getpwuid_r", code: ERANGE)
    }

    // `uid`'s home directory, read with `scratchBytes` bytes of scratch
    // space for getpwuid_r; nil when the entry doesn't fit in them.
    private static func lookUpHome(
        of uid: uid_t,
        scratchBytes: Int
    ) throws(SystemError) -> String? {
        var scratch = [CChar](repeating: 0, count: scratchBytes)
        var entry = passwd()
        var found: UnsafeMutablePointer<passwd>?
        let lookup = scratch.withUnsafeMutableBufferPointer { bytes in
            // The entry's strings point into `bytes`: copy the home out here.
            let code = getpwuid_r(uid, &entry, bytes.baseAddress, bytes.count, &found)
            let home = found == nil ? nil : entry.pw_dir.flatMap { String(validatingCString: $0) }
            return (code: code, home: home)
        }
        guard lookup.code != ERANGE else {
            return nil
        }
        guard lookup.code == 0 else {
            throw SystemCall.failure("getpwuid_r", code: lookup.code)
        }

        return try usableHome(lookup.home)
    }
}
