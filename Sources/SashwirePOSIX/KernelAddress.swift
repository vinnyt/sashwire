import Foundation
import SashwireCore

// IP addresses as the kernel's structures hold them, as `IPAddress`es.
enum KernelAddress {
    // `address`, read in network order.
    static func ipv4(_ address: in_addr) -> IPAddress {
        withUnsafeBytes(of: address.s_addr) { bytes in
            IPAddress(ipv4: bytes[0], bytes[1], bytes[2], bytes[3])
        }
    }

    // `address`, whose interface `scopeID` names when it is link-local
    // (fe80::/10); 0 when it doesn't. Inside the kernel a link-local
    // address carries its interface in bytes 2 and 3 instead (KAME's
    // embedded scope), as proc_pidfdinfo reports it; getifaddrs clears
    // them and sets sin6_scope_id. Either way the interface becomes the
    // zone, so both forms of one address are equal:
    //
    //   fe80:000e::1, scope 0   →  fe80::1 in zone 14
    //   fe80::1,      scope 14  →  fe80::1 in zone 14
    static func ipv6(_ address: in6_addr, scopeID: UInt32) -> IPAddress? {
        var bytes = withUnsafeBytes(of: address) { Array($0) }
        guard isLinkLocal(bytes) else {
            return IPAddress(bytes: bytes)
        }

        let embedded = UInt32(bytes[2]) << 8 | UInt32(bytes[3])
        bytes[2] = 0
        bytes[3] = 0
        return IPAddress(bytes: bytes, zone: scopeID == 0 ? embedded : scopeID)
    }

    // fe80::/10 (RFC 4291 2.5.6).
    private static func isLinkLocal(_ bytes: [UInt8]) -> Bool {
        bytes.count > 1 && bytes[0] == 0xFE && bytes[1] & 0xC0 == 0x80
    }
}
