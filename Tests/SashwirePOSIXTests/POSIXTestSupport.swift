import Foundation
import Testing

@testable import SashwirePOSIX

// Helpers shared by the descriptor and socket suites.
//
// Exit tests run in child processes. A child being started holds every
// descriptor of this process for a moment, until exec drops the
// close-on-exec ones, so a descriptor this process closed may still be open
// in it for a few milliseconds. Descriptors made here are close-on-exec, so
// a child never keeps them for its whole life, and tests that expect an end
// to close wait for the event rather than checking once.

// A new pipe's read and write ends. The caller closes both.
func makePipe() throws -> (readEnd: Int32, writeEnd: Int32) {
    var descriptors: [Int32] = [-1, -1]
    try #require(pipe(&descriptors) == 0)
    try closeOnExec(descriptors)
    return (descriptors[0], descriptors[1])
}

// A new connected socket pair from the kernel. The caller closes both.
func makeSocketPair() throws -> (first: Int32, second: Int32) {
    var descriptors: [Int32] = [-1, -1]
    try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &descriptors) == 0)
    try closeOnExec(descriptors)
    return (descriptors[0], descriptors[1])
}

// A new pseudo-terminal of `size`: `controller` is the end a terminal
// emulator or sshd holds, `terminal` the end a program reads and writes.
// The caller closes both.
func makePseudoTerminal(
    size: winsize = winsize(ws_row: 24, ws_col: 80, ws_xpixel: 0, ws_ypixel: 0)
) throws -> (controller: Int32, terminal: Int32) {
    var controller: Int32 = -1
    var terminal: Int32 = -1
    var requested = size
    try #require(openpty(&controller, &terminal, nil, nil, &requested) == 0)
    try closeOnExec([controller, terminal])
    return (controller, terminal)
}

private func closeOnExec(_ descriptors: [Int32]) throws {
    for descriptor in descriptors {
        try #require(fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0)
    }
}

// Writes the single byte `value` to the socket `fileDescriptor`.
func sendByte(_ value: UInt8, on fileDescriptor: Int32) throws {
    var byte = value
    try #require(write(fileDescriptor, &byte, 1) == 1)
}

// The bytes waiting on the socket `fileDescriptor`, read without blocking;
// empty when there are none.
func pendingBytes(on fileDescriptor: Int32) -> Data {
    var buffer = [UInt8](repeating: 0, count: 64)
    let received = recv(fileDescriptor, &buffer, buffer.count, MSG_DONTWAIT)
    return Data(buffer.prefix(max(received, 0)))
}

// Longest wait for an event a test expects. It only bounds a failing test:
// a passing one goes on as soon as the event happens.
private let eventWaitMilliseconds: Int32 = 10_000

// The pause between checks while waiting for an event no descriptor can
// report: short, so a passing test goes on almost at once, but long enough
// that a failing one doesn't keep a core busy.
private let checkInterval: Duration = .milliseconds(1)

// Waits until `condition` holds, checking it every `checkInterval`. Once
// about `eventWaitMilliseconds` have passed, fails the test with `comment`
// instead: a limit only a failing test reaches.
func waitUntil(
    _ comment: Comment,
    sourceLocation: SourceLocation = #_sourceLocation,
    _ condition: () -> Bool
) async throws {
    for _ in 0..<Int(eventWaitMilliseconds) {
        if condition() {
            return
        }

        try await Task.sleep(for: checkInterval)
    }
    try #require(condition(), comment, sourceLocation: sourceLocation)
}

// Whether `fileDescriptor` can be read without blocking now: it has bytes,
// or its writers are all closed.
func isReadable(_ fileDescriptor: Int32) -> Bool {
    var request = pollfd(fd: fileDescriptor, events: Int16(POLLIN), revents: 0)
    return poll(&request, 1, 0) == 1
}

// Whether `fileDescriptor` becomes readable, waiting for it: use when its
// last writer has just been closed.
func becomesReadable(_ fileDescriptor: Int32) -> Bool {
    var request = pollfd(fd: fileDescriptor, events: Int16(POLLIN), revents: 0)
    return poll(&request, 1, eventWaitMilliseconds) == 1
}

// Waits until the pseudo-terminal end `terminal` hangs up: its controller
// is closed in every process. Closing the controller here isn't enough
// while a child process being started still holds a copy (see above):
// until that child execs, the terminal stays up and writes to it succeed.
// The hang-up makes the terminal readable, so poll can wait for it.
func waitForHangUp(
    of terminal: Int32,
    sourceLocation: SourceLocation = #_sourceLocation
) throws {
    var request = pollfd(fd: terminal, events: Int16(POLLIN), revents: 0)
    let woke = poll(&request, 1, eventWaitMilliseconds) == 1
    try #require(
        woke && request.revents & Int16(POLLHUP) != 0,
        "the terminal never hung up",
        sourceLocation: sourceLocation
    )
}

// Waits until the pipe whose write end is `writeEnd` has no reader left.
// A writer sees that only as POLLHUP on a POLLOUT poll, which returns at
// once while a reader remains, so no poll can wait for it: this checks
// again, paced, until it shows.
func waitForNoReader(on writeEnd: Int32) async throws {
    try await waitUntil("the pipe still has a reader") {
        var request = pollfd(fd: writeEnd, events: Int16(POLLOUT), revents: 0)
        return poll(&request, 1, 0) == 1 && request.revents & Int16(POLLHUP) != 0
    }
}

// The errnos a write fails with once its peer has gone: EPIPE when the
// peer was gone before the kernel checked the socket, ENOTCONN when it went
// while the kernel was copying the write in, with the socket unlocked.
let peerGoneCodes: Set<Int32> = [EPIPE, ENOTCONN]

// Waits until the connection of `socket` is torn down. Closing its peer
// does that at once, unless a child process being started still holds the
// peer's descriptor (see above): until that child execs, the peer is only
// shut down, and writes to it are thrown away, not refused. getpeername
// works until the connection is torn down; poll can't tell, since it
// reports a hang-up as soon as the peer is shut down.
func waitForDisconnect(of socket: UnixSocket) async throws {
    try await waitUntil("the connection was never torn down") {
        !hasPeer(socket.stream.fileDescriptor)
    }
}

// Whether the socket `fileDescriptor` is still connected to its peer.
private func hasPeer(_ fileDescriptor: Int32) -> Bool {
    var address = sockaddr_storage()
    var length = socklen_t(MemoryLayout<sockaddr_storage>.size)
    return withUnsafeMutablePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { generic in
            getpeername(fileDescriptor, generic, &length) == 0
        }
    }
}

// Expects a 1 MiB write on `socket` to fail as writes do once the peer has
// gone.
func expectWriteFindsPeerGone(
    on socket: UnixSocket,
    sourceLocation: SourceLocation = #_sourceLocation
) async {
    let error = await #expect(throws: SystemError.self, sourceLocation: sourceLocation) {
        try await socket.write([Data(count: 1 << 20)])
    }
    #expect(error?.call == "write", sourceLocation: sourceLocation)
    #expect(
        error.map { peerGoneCodes.contains($0.code) } == true,
        "\(String(describing: error))",
        sourceLocation: sourceLocation
    )
}

// Reads `count` bytes from `socket`, or fewer if it reaches end of file.
func readExactly(_ count: Int, from socket: UnixSocket) async throws -> Data {
    // Small reads, so a large transfer doesn't allocate `count` bytes per read.
    let readSize = 64 * 1024
    var received = Data()
    while received.count < count {
        let chunk = try await socket.read(upTo: min(readSize, count - received.count))
        guard !chunk.isEmpty else {
            break
        }

        received.append(chunk)
    }
    return received
}

// Waits until `stream` is inside a read or write: its queue is busy. The
// operation must stay pending until the caller ends it. Paced, since no
// descriptor reports it.
func waitForPendingOperation(on stream: FileDescriptorStream) async throws {
    try await waitUntil("no read or write ever started") {
        stream.operationsInFlight > 0
    }
}

// `count` bytes that don't repeat with a short period, so reordered or
// dropped chunks show. Fixed seed: the same bytes every run.
func patternBytes(_ count: Int) -> Data {
    var state: UInt32 = 0x2545_F491
    var bytes = Data(count: count)
    for index in bytes.indices {
        state = state &* 1_664_525 &+ 1_013_904_223
        bytes[index] = UInt8(truncatingIfNeeded: state >> 24)
    }
    return bytes
}
