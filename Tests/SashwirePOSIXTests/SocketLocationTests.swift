import Foundation
import Testing

@testable import SashwirePOSIX

@Suite("Socket location", .timeLimit(.minutes(1)))
struct SocketLocationTests {
    @Test("the socket lives in Application Support/Sashwire under the home directory")
    func socketPath() {
        #expect(
            SocketLocation.socket(home: "/Users/a")
                == "/Users/a/Library/Application Support/Sashwire/sashwire.sock"
        )
    }

    @Test("the directory is the socket's parent")
    func directoryPath() {
        #expect(
            SocketLocation.directory(home: "/Users/a")
                == "/Users/a/Library/Application Support/Sashwire"
        )
    }

    @Test("the user's home is the one Foundation reports")
    func userHomeMatchesFoundation() throws {
        #expect(
            try SocketLocation.userHome() == FileManager.default.homeDirectoryForCurrentUser.path)
    }

    @Test("looking up a home directory grows a buffer too small for the entry")
    func homeLookupGrowsBuffer() throws {
        #expect(try SocketLocation.home(of: getuid(), bufferBytes: 1) == SocketLocation.userHome())
    }

    @Test("the user's home comes from the user database, whatever HOME says")
    func userHomeIgnoresHomeVariable() async {
        await #expect(processExitsWith: .success) {
            let fromDatabase = try SocketLocation.userHome()
            let bogusHome = "/var/empty/sashwire-not-home"
            guard setenv("HOME", bogusHome, 1) == 0,
                getenv("HOME").map({ String(cString: $0) }) == bogusHome,
                try SocketLocation.userHome() == fromDatabase,
                fromDatabase != bogusHome
            else {
                exit(EXIT_FAILURE)
            }
        }
    }

    @Test(
        "a home directory that isn't an absolute path is refused",
        arguments: [nil, "", "relative/home"] as [String?]
    )
    func homeMustBeAbsolute(home: String?) {
        #expect(throws: SystemError(call: "getpwuid_r", code: ENOENT)) {
            try SocketLocation.usableHome(home)
        }
    }

    @Test("an absolute home directory is used as it is")
    func absoluteHomeIsUsed() throws {
        #expect(try SocketLocation.usableHome("/Users/a") == "/Users/a")
    }

    // Without the check, a zero-byte buffer never grows and the lookup
    // never ends, so this runs only against the precondition.
    @Test("a home lookup with no buffer is a programming error")
    func homeLookupNeedsBuffer() async {
        await #expect(processExitsWith: .failure) {
            _ = try? SocketLocation.home(of: geteuid(), bufferBytes: 0)
        }
    }
}
