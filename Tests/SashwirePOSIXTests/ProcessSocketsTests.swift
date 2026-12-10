import Foundation
import SashwireCore
import Testing

@testable import SashwirePOSIX

// Tests run in parallel in this process, so each looks only for the
// sockets it made, by address and both ports.
@Suite("Process sockets", .timeLimit(.minutes(1)))
struct ProcessSocketsTests {
    private static let loopback = IPAddress(ipv4: 127, 0, 0, 1)

    // MARK: - This process

    @Test("this process's sockets include both ends of an IPv4 loopback connection")
    func ipv4Loopback() throws {
        let connection = try LoopbackConnection(to: "127.0.0.1")
        defer { connection.close() }
        let clientPort = try connection.clientPort()

        let held = try ProcessSockets.tcpSockets(of: getpid())

        let loopback = Self.loopback
        #expect(
            held.contains(
                .connected(
                    TCPConnection(
                        local: loopback, localPort: connection.port, remote: loopback,
                        remotePort: clientPort))))
        #expect(
            held.contains(
                .connected(
                    TCPConnection(
                        local: loopback, localPort: clientPort, remote: loopback,
                        remotePort: connection.port))))
    }

    @Test("this process's sockets include an IPv6 loopback connection")
    func ipv6Loopback() throws {
        let connection = try LoopbackConnection(to: "::1")
        defer { connection.close() }
        let loopback = try #require(IPAddress(bytes: [UInt8](repeating: 0, count: 15) + [1]))
        let accepted = TCPSocket.connected(
            TCPConnection(
                local: loopback, localPort: connection.port, remote: loopback,
                remotePort: try connection.clientPort()))

        let held = try ProcessSockets.tcpSockets(of: getpid())

        #expect(held.contains(accepted))
    }

    @Test("a listening socket is held with no other end")
    func listenerUnconnected() throws {
        let connection = try LoopbackConnection(to: "127.0.0.1")
        defer { connection.close() }

        let held = try ProcessSockets.tcpSockets(of: getpid())

        #expect(held.contains(.unconnected(local: Self.loopback, port: connection.port)))
    }

    @Test("a process of another user, such as launchd, can't be read")
    func otherUserRefused() {
        #expect(throws: SystemError(call: "proc_pidinfo", code: EPERM)) {
            try ProcessSockets.tcpSockets(of: 1)
        }
    }

    @Test("a PID no process has throws ESRCH")
    func noSuchProcess() {
        #expect(throws: SystemError(call: "proc_pidinfo", code: ESRCH)) {
            try ProcessSockets.tcpSockets(of: Int32.max)
        }
    }

    // MARK: - A process the walk found

    @Test("a process the walk found gives its sockets while its PID still names it")
    func walkedProcess() throws {
        let connection = try LoopbackConnection(to: "127.0.0.1")
        defer { connection.close() }
        let walked = [try ProcessAncestry.lookup(getpid())]

        let held = try ProcessSockets.tcpSockets(of: getpid(), among: walked)

        #expect(held.contains(.unconnected(local: Self.loopback, port: connection.port)))
    }

    @Test("the walked process's sockets are read, then the process is read again")
    func readThenRecheck() throws {
        let walked = [entry(900, started: 300), entry(800, started: 200), entry(700, started: 100)]
        let held = [TCPSocket.unconnected(local: Self.loopback, port: 8080)]
        var calls: [String] = []

        let found = try ProcessSockets.sockets(
            of: 800, among: walked,
            read: { pid in
                calls.append("read \(pid)")
                return held
            },
            lookup: { pid in
                calls.append("lookup \(pid)")
                return entry(pid, started: 200)
            })

        #expect(found == held)
        #expect(calls == ["read 800", "lookup 800"])
    }

    @Test("a PID the walk didn't find isn't read")
    func notWalkedNotRead() {
        var reads = 0

        #expect(throws: SystemError(call: ProcessAncestry.changedCall, code: ESRCH)) {
            try ProcessSockets.sockets(
                of: 801, among: [entry(800, started: 200)],
                read: { _ in
                    reads += 1
                    return []
                },
                lookup: { pid in entry(pid, started: 200) })
        }
        #expect(reads == 0)
    }

    // The session ended and a new process, perhaps another session's,
    // got its PID before the read.
    @Test("a PID that names another process after the read throws")
    func reusedPIDThrows() {
        #expect(throws: SystemError(call: ProcessAncestry.changedCall, code: EAGAIN)) {
            try ProcessSockets.sockets(
                of: 800, among: [entry(800, started: 200)], read: { _ in [] },
                lookup: { pid in entry(pid, started: 500) })
        }
    }

    @Test("a process gone after the read throws the lookup's error")
    func goneAfterRead() {
        #expect(throws: SystemError(call: "sysctl", code: ESRCH)) {
            try ProcessSockets.sockets(
                of: 800, among: [entry(800, started: 200)], read: { _ in [] },
                lookup: { _ throws(SystemError) in throw SystemError(call: "sysctl", code: ESRCH) })
        }
    }

    @Test("a read that fails throws its error")
    func readFails() {
        #expect(throws: SystemError(call: "proc_pidinfo", code: EPERM)) {
            try ProcessSockets.sockets(
                of: 800, among: [entry(800, started: 200)],
                read: { _ throws(SystemError) in
                    throw SystemError(call: "proc_pidinfo", code: EPERM)
                },
                lookup: { pid in entry(pid, started: 200) })
        }
    }
}

// Process `pid`, an sshd-session started at `started` microseconds.
private func entry(_ pid: Int32, started: Int64) -> ProcessEntry {
    ProcessEntry(
        pid: pid, parentPID: 1, name: "sshd-session", path: "/usr/libexec/sshd-session",
        uid: 501, startMicroseconds: started)
}
