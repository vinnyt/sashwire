import Foundation
import Testing

@testable import SashwirePOSIX

// What the CLI's check of the app rests on: macOS names the process at a
// socket's other end by the one that last used that end, not the one
// that accepted the connection. Here a child given the accepted socket
// writes on it; the client then reads the child as its peer.
@Suite("Peer credentials: the last user of the other end", .timeLimit(.minutes(1)))
struct PeerLastUserTests {
    @Test("a child that writes on the accepted socket is named as the client's peer")
    func childWriterNamed() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let listener = try UnixListener.bind(at: temp.appending(SocketLocation.socketName))
        defer { listener.close() }
        let client = try UnixSocket.connect(to: temp.appending(SocketLocation.socketName))
        let accepted = try await listener.accept()
        #expect(try client.peerCredentials().pid == getpid())

        // cat copies its input, a pipe this test writes to, onto its
        // output, the accepted socket; it exits at the pipe's end.
        let input = try makePipe()
        var inputOpen = true
        let child = try spawnCopier(from: input.readEnd, to: accepted.stream.fileDescriptor)
        defer {
            if inputOpen {
                close(input.writeEnd)
            }
            close(input.readEnd)
            reap(child)
        }

        try sendByte(42, on: input.writeEnd)
        #expect(try await readExactly(1, from: client) == Data([42]))

        let peer = try client.peerCredentials()
        #expect(peer.pid == child)
        #expect(peer.uid == getuid())
        close(input.writeEnd)
        inputOpen = false
        withExtendedLifetime(accepted) {}
    }
}

// Starts /bin/cat with `source` as its input and `sink` as its output, no
// other descriptor open but /dev/null as its error, and no environment.
private func spawnCopier(from source: Int32, to sink: Int32) throws -> pid_t {
    var attributes: posix_spawnattr_t?
    try #require(posix_spawnattr_init(&attributes) == 0)
    defer { posix_spawnattr_destroy(&attributes) }
    try #require(posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0)

    var actions: posix_spawn_file_actions_t?
    try #require(posix_spawn_file_actions_init(&actions) == 0)
    defer { posix_spawn_file_actions_destroy(&actions) }
    try #require(posix_spawn_file_actions_adddup2(&actions, source, STDIN_FILENO) == 0)
    try #require(posix_spawn_file_actions_adddup2(&actions, sink, STDOUT_FILENO) == 0)
    try #require(
        posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0) == 0)

    let path = "/bin/cat"
    let argv = [strdup(path), nil]
    defer { free(argv[0]) }
    let environment: [UnsafeMutablePointer<CChar>?] = [nil]
    var child: pid_t = 0
    try #require(posix_spawn(&child, path, &actions, &attributes, argv, environment) == 0)
    return child
}

// Ends `child`, if it hasn't ended, and waits for it.
private func reap(_ child: pid_t) {
    _ = kill(child, SIGKILL)
    var status: Int32 = 0
    while waitpid(child, &status, 0) == -1, errno == EINTR {}
}
