import Foundation
import SashwireCore

/// The TCP sockets a process holds, read from the kernel with libproc
/// (`proc_pidinfo`, `proc_pidfdinfo`).
///
/// The kernel answers only for processes of this process's own user;
/// another user's, root's included, throws EPERM.
public enum ProcessSockets {
    // Room for this many more descriptors than the kernel counted, in
    // case some open between the two calls.
    private static let spareDescriptors = 32

    // Lists read before giving up on a process whose descriptors keep
    // filling the room given, which doubles each time.
    private static let listAttempts = 8

    // A descriptor closed, or no longer a socket, between the list and
    // the read: nothing is missed by skipping it.
    private static let goneSinceListed: Set<Int32> = [EBADF, ENOTSOCK]

    /// Every TCP socket process `pid` holds, once for each descriptor it
    /// holds one by: connections, and sockets with no other end, such as
    /// listeners. Throws `proc_pidinfo` with ESRCH when no process has
    /// `pid`, and EPERM when it isn't this user's; throws rather than
    /// leave a socket out. Internal: callers outside this module use
    /// `tcpSockets(of:among:)`, which also checks the PID still names
    /// the process walked.
    static func tcpSockets(of pid: Int32) throws(SystemError) -> [TCPSocket] {
        try sockets(of: pid, kernel: .live)
    }

    /// The TCP sockets of process `pid`, as `tcpSockets(of:)` gives them,
    /// where `pid` is one of the processes `walked`
    /// (`ProcessAncestry.ancestors(of:)`) found. After the read that
    /// process is read again and must be unchanged; otherwise its PID
    /// names another process now, perhaps another session's, and this
    /// throws `ProcessAncestry.changedCall` with EAGAIN. Throws it with
    /// ESRCH, reading nothing, when `walked` has no process `pid`. Throws
    /// any error of the read or the lookup.
    public static func tcpSockets(of pid: Int32, among walked: [ProcessEntry])
        throws(SystemError) -> [TCPSocket]
    {
        try sockets(of: pid, among: walked, read: tcpSockets(of:), lookup: ProcessAncestry.lookup)
    }

    // `read`'s sockets of `pid`, if `lookup` then finds the process
    // `walked` has with that PID unchanged. A PID isn't reused while its
    // process lives, so the read was of that process.
    static func sockets(
        of pid: Int32,
        among walked: [ProcessEntry],
        read: (Int32) throws(SystemError) -> [TCPSocket],
        lookup: (Int32) throws(SystemError) -> ProcessEntry
    ) throws(SystemError) -> [TCPSocket] {
        guard let entry = walked.first(where: { $0.pid == pid }) else {
            throw SystemError(call: ProcessAncestry.changedCall, code: ESRCH)
        }

        let held = try read(pid)
        guard try lookup(pid) == entry else {
            throw SystemError(call: ProcessAncestry.changedCall, code: EAGAIN)
        }

        return held
    }

    // The TCP sockets of `pid`, as `kernel` answers.
    static func sockets(of pid: Int32, kernel: ProcInfo) throws(SystemError) -> [TCPSocket] {
        var found: [TCPSocket] = []
        for listed in try descriptors(of: pid, kernel: kernel)
        where listed.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            if let socket = try socket(pid, listed.proc_fd, kernel: kernel) {
                found.append(socket)
            }
        }
        return found
    }

    // What a socket's TCP details describe: nil when it is bound to no
    // port yet, or is neither IPv4 nor IPv6.
    static func socket(_ ends: in_sockinfo) -> TCPSocket? {
        let localPort = port(ends.insi_lport)
        guard localPort != 0, let addresses = addresses(ends) else {
            return nil
        }

        let remotePort = port(ends.insi_fport)
        guard remotePort != 0 else {
            return .unconnected(local: addresses.local, port: localPort)
        }

        return .connected(
            TCPConnection(
                local: addresses.local, localPort: localPort, remote: addresses.remote,
                remotePort: remotePort))
    }

    // All of `pid`'s descriptors. The first call counts them; each list
    // that fills its room may have left some out, so it is read again
    // with twice the room.
    private static func descriptors(of pid: Int32, kernel: ProcInfo) throws(SystemError)
        -> [proc_fdinfo]
    {
        let stride = MemoryLayout<proc_fdinfo>.stride
        guard let counted = try byteCount(calling { kernel.listDescriptors(pid, nil) }) else {
            return []
        }

        // No more than a buffer of Int32.max bytes, the most libproc takes.
        let most = Int(Int32.max) / stride
        var room = min(counted / stride + spareDescriptors, most)
        for _ in 0..<listAttempts {
            var list = [proc_fdinfo](repeating: proc_fdinfo(), count: room)
            let returned = list.withUnsafeMutableBytes { buffer in
                calling { kernel.listDescriptors(pid, buffer) }
            }
            guard let filled = try byteCount(returned) else {
                return []
            }

            let count = filled / stride
            guard count >= room else {
                return Array(list.prefix(count))
            }

            room = min(room * 2, most)
        }
        throw SystemCall.failure("proc_pidinfo", code: EAGAIN)
    }

    // The bytes a list call returned, or nil for none. libproc returns 0
    // both for a failure, with errno set, and for nothing listed.
    private static func byteCount(_ returned: (result: Int32, code: Int32)) throws(SystemError)
        -> Int?
    {
        guard returned.result <= 0 else {
            return Int(returned.result)
        }

        guard returned.code == 0 else {
            throw SystemCall.failure("proc_pidinfo", code: returned.code)
        }

        return nil
    }

    // The TCP socket `descriptor` of `pid` is, or nil when it is another
    // kind, or is gone since it was listed. Throws on any other failure,
    // or a short copy, which would leave fields zero.
    private static func socket(_ pid: Int32, _ descriptor: Int32, kernel: ProcInfo)
        throws(SystemError) -> TCPSocket?
    {
        var info = socket_fdinfo()
        let returned = withUnsafeMutablePointer(to: &info) { pointer in
            calling { kernel.socketInfo(pid, descriptor, pointer) }
        }
        guard returned.result != Int32(MemoryLayout<socket_fdinfo>.size) else {
            guard info.psi.soi_kind == SOCKINFO_TCP else {
                return nil
            }

            return socket(info.psi.soi_proto.pri_tcp.tcpsi_ini)
        }

        guard returned.result == 0, returned.code != 0 else {
            throw SystemCall.failure("proc_pidfdinfo", code: EINVAL)
        }

        guard goneSinceListed.contains(returned.code) else {
            throw SystemCall.failure("proc_pidfdinfo", code: returned.code)
        }

        return nil
    }

    // What `call`, a libproc call, returned, with the errno it set: 0 if
    // it set none, never one left from an earlier call.
    private static func calling(_ call: () -> Int32) -> (result: Int32, code: Int32) {
        errno = 0
        let result = call()
        return (result, errno)
    }

    // Both ends' addresses, read as the socket's family flags say. An
    // IPv6 socket carrying IPv4 reports it as IPv4.
    private static func addresses(_ ends: in_sockinfo) -> (local: IPAddress, remote: IPAddress)? {
        if ends.insi_vflag & UInt8(INI_IPV4) != 0 {
            return (
                KernelAddress.ipv4(ends.insi_laddr.ina_46.i46a_addr4),
                KernelAddress.ipv4(ends.insi_faddr.ina_46.i46a_addr4)
            )
        }

        guard ends.insi_vflag & UInt8(INI_IPV6) != 0,
            let local = KernelAddress.ipv6(ends.insi_laddr.ina_6, scopeID: 0),
            let remote = KernelAddress.ipv6(ends.insi_faddr.ina_6, scopeID: 0)
        else {
            return nil
        }

        return (local, remote)
    }

    // A port the kernel reports in network order, in an Int32.
    private static func port(_ reported: Int32) -> UInt16 {
        UInt16(bigEndian: UInt16(truncatingIfNeeded: reported))
    }
}

// The two libproc calls `ProcessSockets` makes, so tests can stand in for
// the kernel. Each returns what libproc does: a byte count, or 0 with
// errno set when it fails.
struct ProcInfo {
    // proc_pidinfo with PROC_PIDLISTFDS: `pid`'s descriptors, into the
    // buffer, or with none, how many bytes they may need.
    let listDescriptors: (Int32, UnsafeMutableRawBufferPointer?) -> Int32

    // proc_pidfdinfo with PROC_PIDFDSOCKETINFO: what socket descriptor
    // `fd` of `pid` is.
    let socketInfo: (Int32, Int32, UnsafeMutablePointer<socket_fdinfo>) -> Int32

    static var live: ProcInfo {
        ProcInfo(
            listDescriptors: { pid, buffer in
                proc_pidinfo(
                    pid, PROC_PIDLISTFDS, 0, buffer?.baseAddress,
                    Int32(clamping: buffer?.count ?? 0))
            },
            socketInfo: { pid, descriptor, info in
                proc_pidfdinfo(
                    pid, descriptor, PROC_PIDFDSOCKETINFO, info,
                    Int32(MemoryLayout<socket_fdinfo>.size))
            })
    }
}
