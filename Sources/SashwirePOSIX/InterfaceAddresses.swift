import Foundation
import SashwireCore

/// This Mac's own IP addresses, read with `getifaddrs`.
public enum InterfaceAddresses {
    /// The IPv4 and IPv6 addresses of every interface now, loopback
    /// included, each link-local one in its interface's zone. Throws
    /// `getifaddrs` with its errno.
    public static func current() throws(SystemError) -> [IPAddress] {
        var list: UnsafeMutablePointer<ifaddrs>?
        _ = try SystemCall.check(getifaddrs(&list), "getifaddrs")
        defer { freeifaddrs(list) }

        var found: [IPAddress] = []
        var next = list
        while let entry = next {
            if let address = entry.pointee.ifa_addr.flatMap(ipAddress) {
                found.append(address)
            }
            next = entry.pointee.ifa_next
        }
        return found
    }

    // The address `socketAddress` holds, or nil when it is neither IPv4
    // nor IPv6, such as an interface's link-layer address.
    private static func ipAddress(_ socketAddress: UnsafeMutablePointer<sockaddr>) -> IPAddress? {
        switch Int32(socketAddress.pointee.sa_family) {
        case AF_INET:
            return socketAddress.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { ipv4 in
                KernelAddress.ipv4(ipv4.pointee.sin_addr)
            }
        case AF_INET6:
            return socketAddress.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { ipv6 in
                KernelAddress.ipv6(ipv6.pointee.sin6_addr, scopeID: ipv6.pointee.sin6_scope_id)
            }
        default:
            return nil
        }
    }
}
