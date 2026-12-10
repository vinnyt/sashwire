import Foundation
import Testing

// A TCP connection this process makes to itself over a loopback
// interface: a listener, the client end and the accepted end. Nothing
// leaves the Mac, and a loopback listener needs no firewall approval.
// The caller closes all three.
struct LoopbackConnection {
    let listener: Int32
    let client: Int32
    let accepted: Int32

    // The listener's port, which the kernel picked.
    let port: UInt16

    // A connection to `address` (IPv4 or IPv6 text, such as `127.0.0.1`
    // or `fe80::1`), in zone `zone` for a link-local one. If a step fails,
    // every descriptor opened before it is closed.
    init(to address: String, zone: UInt32 = 0) throws {
        var opened: [Int32] = []
        do {
            self = try Self.make(to: address, zone: zone, opening: &opened)
        } catch {
            for descriptor in opened {
                Darwin.close(descriptor)
            }
            throw error
        }
    }

    // The client end's port, which the kernel picked.
    func clientPort() throws -> UInt16 {
        var endpoint = sockaddr_storage()
        var length = socklen_t(MemoryLayout<sockaddr_storage>.size)
        try Self.call(
            withSocketAddress(&endpoint) { getsockname(client, $0, &length) }, "getsockname")
        return Self.port(of: endpoint)
    }

    func close() {
        for descriptor in [accepted, client, listener] {
            Darwin.close(descriptor)
        }
    }

    // Makes the connection, adding each descriptor to `opened` as soon as
    // it exists.
    private static func make(to address: String, zone: UInt32, opening opened: inout [Int32])
        throws -> Self
    {
        var endpoint = sockaddr_storage()
        try fill(&endpoint, with: address, zone: zone)
        let family = Int32(endpoint.ss_family)
        let length = socklen_t(endpoint.ss_len)

        let listening = try keep(socket(family, SOCK_STREAM, 0), "socket", in: &opened)
        try call(withSocketAddress(&endpoint) { bind(listening, $0, length) }, "bind")
        try call(listen(listening, 1), "listen")
        var boundLength = length
        try call(
            withSocketAddress(&endpoint) { getsockname(listening, $0, &boundLength) },
            "getsockname")

        let connecting = try keep(socket(family, SOCK_STREAM, 0), "socket", in: &opened)
        try call(withSocketAddress(&endpoint) { connect(connecting, $0, length) }, "connect")
        let accepting = try keep(accept(listening, nil, nil), "accept", in: &opened)
        return Self(
            listener: listening, client: connecting, accepted: accepting, port: port(of: endpoint))
    }

    private init(listener: Int32, client: Int32, accepted: Int32, port: UInt16) {
        self.listener = listener
        self.client = client
        self.accepted = accepted
        self.port = port
    }

    // `descriptor`, once it is in `opened` and set to close on exec.
    // macOS has neither SOCK_CLOEXEC nor accept4, so a fork on another
    // thread between the call that made it and this one could still
    // inherit it.
    private static func keep(_ descriptor: Int32, _ name: String, in opened: inout [Int32])
        throws -> Int32
    {
        try #require(descriptor >= 0, "\(name): errno \(errno)")
        opened.append(descriptor)
        try #require(fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0, "fcntl: errno \(errno)")
        return descriptor
    }

    // `address` as a socket address with port 0, in `storage`.
    private static func fill(
        _ storage: inout sockaddr_storage, with address: String, zone: UInt32
    ) throws {
        if address.contains(":") {
            try withUnsafeMutableBytes(of: &storage) { raw in
                let ipv6 = raw.baseAddress?.assumingMemoryBound(to: sockaddr_in6.self)
                let target = try #require(ipv6)
                target.pointee.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
                target.pointee.sin6_family = sa_family_t(AF_INET6)
                target.pointee.sin6_scope_id = zone
                try #require(inet_pton(AF_INET6, address, &target.pointee.sin6_addr) == 1)
            }
            return
        }

        try withUnsafeMutableBytes(of: &storage) { raw in
            let ipv4 = raw.baseAddress?.assumingMemoryBound(to: sockaddr_in.self)
            let target = try #require(ipv4)
            target.pointee.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            target.pointee.sin_family = sa_family_t(AF_INET)
            try #require(inet_pton(AF_INET, address, &target.pointee.sin_addr) == 1)
        }
    }

    // The port in `storage`, an IPv4 or IPv6 socket address.
    private static func port(of storage: sockaddr_storage) -> UInt16 {
        var copy = storage
        return withUnsafeBytes(of: &copy) { raw in
            guard Int32(storage.ss_family) == AF_INET6 else {
                return UInt16(bigEndian: raw.load(as: sockaddr_in.self).sin_port)
            }

            return UInt16(bigEndian: raw.load(as: sockaddr_in6.self).sin6_port)
        }
    }

    private static func call(_ result: Int32, _ name: String) throws {
        try #require(result == 0, "\(name): errno \(errno)")
    }
}

// Calls `body` with `storage` as a generic socket address.
private func withSocketAddress<Result>(
    _ storage: inout sockaddr_storage, _ body: (UnsafeMutablePointer<sockaddr>) -> Result
) -> Result {
    withUnsafeMutablePointer(to: &storage) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1, body)
    }
}
