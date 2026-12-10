import Foundation
import SashwireCore
import Testing

@testable import SashwirePOSIX

// What ProcessSockets makes of libproc's answers, with a stand-in for
// libproc, and of the kernel's socket details.
@Suite("Process sockets: kernel answers")
struct ProcessSocketsKernelTests {
    // A socket read's result, the errno it set, and the errno expected.
    struct ReadFailure: Sendable {
        let returned: Int32
        let code: Int32
        let thrown: Int32
    }

    private static let mac = IPAddress(ipv4: 10, 0, 0, 2)
    private static let laptop = IPAddress(ipv4: 10, 0, 0, 12)

    // fe80::1 and 2001:db8::1, as the kernel would hold them.
    private static let linkLocal: [UInt8] = [0xFE, 0x80] + [UInt8](repeating: 0, count: 13) + [1]
    private static let global: [UInt8] =
        [0x20, 0x01, 0x0D, 0xB8] + [UInt8](repeating: 0, count: 11) + [1]

    // MARK: - Listing descriptors

    @Test("a list that fills its buffer is read again with more room, until it doesn't")
    func listGrows() throws {
        let kernel = FakeKernel(sockets: 40, estimate: 2)

        let found = try ProcessSockets.sockets(of: 800, kernel: kernel.procInfo)

        #expect(found.count == 40)
        #expect(kernel.listRooms == [nil, 34, 68])
    }

    @Test("a list that never stops filling its buffer throws")
    func listKeepsGrowing() {
        let kernel = FakeKernel(sockets: 1_000_000, estimate: 2)

        #expect(throws: SystemError(call: "proc_pidinfo", code: EAGAIN)) {
            try ProcessSockets.sockets(of: 800, kernel: kernel.procInfo)
        }
        #expect(kernel.listRooms.prefix(4) == [nil, 34, 68, 136])
    }

    // libproc returns 0 both when a call fails, with errno set, and when
    // there is nothing to list. An errno left from an earlier call must
    // not turn the second into a failure.
    @Test("a process with no descriptors has no sockets, whatever errno held before")
    func nothingListed() throws {
        let none = FakeKernel(sockets: 0, estimate: 0)
        let noneFilled = FakeKernel(sockets: 0, estimate: 2)
        errno = EPERM

        #expect(try ProcessSockets.sockets(of: 800, kernel: none.procInfo) == [])
        #expect(try ProcessSockets.sockets(of: 800, kernel: noneFilled.procInfo) == [])
        #expect(noneFilled.listRooms == [nil, 34])
    }

    @Test("a list that fails throws its errno", arguments: [false, true])
    func listFails(whenFilling: Bool) {
        let kernel = FakeKernel(sockets: 3, estimate: 3)
        kernel.listFailure = (whenFilling ? 1 : 0, ESRCH)

        #expect(throws: SystemError(call: "proc_pidinfo", code: ESRCH)) {
            try ProcessSockets.sockets(of: 800, kernel: kernel.procInfo)
        }
    }

    @Test("only socket descriptors are read, and only TCP sockets are kept")
    func socketsOnly() throws {
        let kernel = FakeKernel(sockets: 3, estimate: 6)
        kernel.others = [proc_fdinfo(proc_fd: 90, proc_fdtype: UInt32(PROX_FDTYPE_VNODE))]
        kernel.kinds = [1: Int32(SOCKINFO_UN)]

        let found = try ProcessSockets.sockets(of: 800, kernel: kernel.procInfo)

        #expect(found == [FakeKernel.socket(0), FakeKernel.socket(2)])
        #expect(kernel.socketReads == [0, 1, 2])
    }

    // Between the list and the read a descriptor may be closed, or
    // replaced by one that isn't a socket. Neither leaves a socket out.
    @Test(
        "a descriptor closed or no longer a socket since the list is skipped",
        arguments: [EBADF, ENOTSOCK])
    func goneSinceListed(code: Int32) throws {
        let kernel = FakeKernel(sockets: 3, estimate: 3)
        kernel.socketFailures = [1: (0, code)]

        let found = try ProcessSockets.sockets(of: 800, kernel: kernel.procInfo)

        #expect(found == [FakeKernel.socket(0), FakeKernel.socket(2)])
    }

    // Any other failure might hide a socket, such as a listener on the SSH
    // port, so nothing is returned.
    @Test(
        "a socket read that fails otherwise throws: its errno, or EINVAL for a short copy",
        arguments: [
            ReadFailure(returned: 0, code: EPERM, thrown: EPERM),
            ReadFailure(returned: 0, code: 0, thrown: EINVAL),
            ReadFailure(returned: 8, code: 0, thrown: EINVAL),
        ])
    func socketReadFails(failure: ReadFailure) {
        let kernel = FakeKernel(sockets: 3, estimate: 3)
        kernel.socketFailures = [1: (failure.returned, failure.code)]

        #expect(throws: SystemError(call: "proc_pidfdinfo", code: failure.thrown)) {
            try ProcessSockets.sockets(of: 800, kernel: kernel.procInfo)
        }
    }

    // MARK: - What the kernel reports

    @Test("an IPv4 socket's local end is this end, its foreign end the other")
    func ipv4Ends() {
        let ends = Self.ends(
            UInt8(INI_IPV4), local: "10.0.0.2", localPort: 22, remote: "10.0.0.12",
            remotePort: 52144)

        #expect(
            ProcessSockets.socket(ends)
                == .connected(
                    TCPConnection(
                        local: Self.mac, localPort: 22, remote: Self.laptop, remotePort: 52144)))
    }

    @Test("an IPv6 socket's local end is this end, its foreign end the other")
    func ipv6Ends() throws {
        let ends = Self.ends(
            UInt8(INI_IPV6), local: "2001:db8::2", localPort: 22, remote: "2001:db8::12",
            remotePort: 52144)
        let mac = try #require(IPAddress(bytes: Self.bytes("2001:db8::2")))
        let laptop = try #require(IPAddress(bytes: Self.bytes("2001:db8::12")))

        #expect(
            ProcessSockets.socket(ends)
                == .connected(
                    TCPConnection(local: mac, localPort: 22, remote: laptop, remotePort: 52144)))
    }

    @Test("an IPv6 socket carrying IPv4 gives IPv4 addresses, each at its end")
    func mappedEnds() {
        let ends = Self.ends(
            UInt8(INI_IPV6), local: "::ffff:10.0.0.2", localPort: 22,
            remote: "::ffff:10.0.0.12", remotePort: 52144)

        #expect(
            ProcessSockets.socket(ends)
                == .connected(
                    TCPConnection(
                        local: Self.mac, localPort: 22, remote: Self.laptop, remotePort: 52144)))
    }

    @Test("a socket with no other end is unconnected on its own address and port")
    func listening() {
        let ends = Self.ends(
            UInt8(INI_IPV4), local: "0.0.0.0", localPort: 22, remote: "0.0.0.0", remotePort: 0)

        #expect(
            ProcessSockets.socket(ends)
                == .unconnected(local: IPAddress(ipv4: 0, 0, 0, 0), port: 22))
    }

    @Test("a socket bound to no port, or of neither family, is left out")
    func leftOut() {
        let unbound = Self.ends(
            UInt8(INI_IPV4), local: "0.0.0.0", localPort: 0, remote: "0.0.0.0", remotePort: 0)
        let neither = Self.ends(
            0, local: "10.0.0.2", localPort: 22, remote: "10.0.0.12", remotePort: 52144)

        #expect(ProcessSockets.socket(unbound) == nil)
        #expect(ProcessSockets.socket(neither) == nil)
    }

    @Test("an IPv4 address is read in network order")
    func ipv4Address() {
        let address = in_addr(s_addr: inet_addr("10.0.0.12"))

        #expect(KernelAddress.ipv4(address) == IPAddress(ipv4: 10, 0, 0, 12))
    }

    // The kernel holds a link-local address with its interface index in
    // bytes 2 and 3 (KAME's embedded scope); getifaddrs gives it in
    // sin6_scope_id.
    @Test("a link-local address's interface moves to its zone, from either place")
    func linkLocalZone() throws {
        var embedded = Self.linkLocal
        embedded[3] = 14

        let expected = try #require(IPAddress(bytes: Self.linkLocal, zone: 14))
        #expect(KernelAddress.ipv6(in6(embedded), scopeID: 0) == expected)
        #expect(KernelAddress.ipv6(in6(Self.linkLocal), scopeID: 14) == expected)
        #expect(KernelAddress.ipv6(in6(embedded), scopeID: 0)?.description == "fe80::1")
    }

    @Test("an address that isn't link-local has no zone")
    func globalHasNoZone() throws {
        let expected = try #require(IPAddress(bytes: Self.global))

        #expect(KernelAddress.ipv6(in6(Self.global), scopeID: 5) == expected)
    }

    // A socket's TCP details as the kernel reports them: family flags
    // `family`, and each end's address (IPv4 or IPv6 text) and port.
    private static func ends(
        _ family: UInt8, local: String, localPort: UInt16, remote: String, remotePort: UInt16
    ) -> in_sockinfo {
        var ends = in_sockinfo()
        ends.insi_vflag = family
        ends.insi_lport = Int32(localPort.bigEndian)
        ends.insi_fport = Int32(remotePort.bigEndian)
        if local.contains(":") {
            ends.insi_laddr.ina_6 = in6(bytes(local))
            ends.insi_faddr.ina_6 = in6(bytes(remote))
        } else {
            ends.insi_laddr.ina_46.i46a_addr4 = in_addr(s_addr: inet_addr(local))
            ends.insi_faddr.ina_46.i46a_addr4 = in_addr(s_addr: inet_addr(remote))
        }
        return ends
    }

    // IPv6 text's 16 bytes.
    private static func bytes(_ text: String) -> [UInt8] {
        var address = in6_addr()
        _ = inet_pton(AF_INET6, text, &address)
        return withUnsafeBytes(of: address) { Array($0) }
    }
}

// Stands in for libproc. It lists `sockets` socket descriptors (0, 1, …),
// then `others`; the first count is `estimate` descriptors' worth. Each
// socket is TCP, unless `kinds` says otherwise, connected on local port
// 1000 plus its descriptor.
private final class FakeKernel {
    let sockets: Int
    let estimate: Int
    var others: [proc_fdinfo] = []
    var kinds: [Int32: Int32] = [:]

    // The list call that fails, counting the first as 0, and its errno.
    var listFailure: (call: Int, code: Int32)?

    // Socket reads that fail: what they return and the errno they set.
    var socketFailures: [Int32: (returned: Int32, code: Int32)] = [:]

    // The room each list call had, in descriptors: nil for the count.
    private(set) var listRooms: [Int?] = []

    // The descriptors whose socket was read.
    private(set) var socketReads: [Int32] = []

    init(sockets: Int, estimate: Int) {
        self.sockets = sockets
        self.estimate = estimate
    }

    // The socket descriptor `descriptor` is, as `sockets(of:kernel:)` gives it.
    static func socket(_ descriptor: Int32) -> TCPSocket {
        .connected(
            TCPConnection(
                local: IPAddress(ipv4: 10, 0, 0, 2), localPort: 1000 + UInt16(descriptor),
                remote: IPAddress(ipv4: 10, 0, 0, 12), remotePort: 52144))
    }

    var procInfo: ProcInfo {
        ProcInfo(
            listDescriptors: { [self] _, buffer in list(into: buffer) },
            socketInfo: { [self] _, descriptor, info in read(descriptor, into: info) })
    }

    private func list(into buffer: UnsafeMutableRawBufferPointer?) -> Int32 {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let call = listRooms.count
        listRooms.append(buffer.map { $0.count / stride })
        if let listFailure, listFailure.call == call {
            errno = listFailure.code
            return 0
        }

        guard let buffer else {
            return Int32(estimate * stride)
        }

        let entries = (0..<min(sockets, buffer.count / stride)).map { descriptor in
            proc_fdinfo(proc_fd: Int32(descriptor), proc_fdtype: UInt32(PROX_FDTYPE_SOCKET))
        }
        let listed = Array((entries + others).prefix(buffer.count / stride))
        for (index, entry) in listed.enumerated() {
            buffer.storeBytes(of: entry, toByteOffset: index * stride, as: proc_fdinfo.self)
        }
        return Int32(listed.count * stride)
    }

    private func read(_ descriptor: Int32, into info: UnsafeMutablePointer<socket_fdinfo>)
        -> Int32
    {
        socketReads.append(descriptor)
        if let failure = socketFailures[descriptor] {
            errno = failure.code
            return failure.returned
        }

        var ends = in_sockinfo()
        ends.insi_vflag = UInt8(INI_IPV4)
        ends.insi_lport = Int32((1000 + UInt16(descriptor)).bigEndian)
        ends.insi_fport = Int32(UInt16(52144).bigEndian)
        ends.insi_laddr.ina_46.i46a_addr4 = in_addr(s_addr: inet_addr("10.0.0.2"))
        ends.insi_faddr.ina_46.i46a_addr4 = in_addr(s_addr: inet_addr("10.0.0.12"))
        info.pointee = socket_fdinfo()
        info.pointee.psi.soi_kind = kinds[descriptor] ?? Int32(SOCKINFO_TCP)
        info.pointee.psi.soi_proto.pri_tcp.tcpsi_ini = ends
        return Int32(MemoryLayout<socket_fdinfo>.size)
    }
}

// `bytes` as an in6_addr.
private func in6(_ bytes: [UInt8]) -> in6_addr {
    var address = in6_addr()
    withUnsafeMutableBytes(of: &address) { $0.copyBytes(from: bytes) }
    return address
}
