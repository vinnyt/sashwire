/// An IPv4 or IPv6 address, such as the other end of a TCP connection.
///
/// An IPv4-mapped IPv6 address (`::ffff:10.0.0.12`) is the IPv4 address,
/// as sshd shows it. An IPv6 address keeps its zone (the interface index
/// of a link-local address), which tells `fe80::1` on lo0 from `fe80::1`
/// on the network; the text leaves it out.
public struct IPAddress: Hashable, Sendable, CustomStringConvertible {
    private static let ipv4Length = 4
    private static let ipv6Length = 16

    // The first 12 bytes of an IPv4-mapped IPv6 address (RFC 4291 2.5.5.2).
    private static let mappedPrefix: [UInt8] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xFF, 0xFF]

    // 127.0.0.0/8 and ::1 (RFC 1122 3.2.1.3, RFC 4291 2.5.3).
    private static let ipv4LoopbackFirstByte: UInt8 = 127
    private static let ipv6Loopback: [UInt8] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]

    // 4 bytes for IPv4, 16 for IPv6, in network order.
    private let bytes: [UInt8]

    // The IPv6 zone, or 0; always 0 for IPv4.
    private let zone: UInt32

    /// The address `bytes` hold, in network order: 4 for IPv4, 16 for
    /// IPv6, in zone `zone` (IPv6 only). Nil for any other length.
    public init?(bytes: [UInt8], zone: UInt32 = 0) {
        switch bytes.count {
        case Self.ipv4Length:
            self.bytes = bytes
            self.zone = 0
        case Self.ipv6Length where bytes.starts(with: Self.mappedPrefix):
            self.bytes = Array(bytes.dropFirst(Self.mappedPrefix.count))
            self.zone = 0
        case Self.ipv6Length:
            self.bytes = bytes
            self.zone = zone
        default:
            return nil
        }
    }

    /// The IPv4 address `first`.`second`.`third`.`fourth`.
    public init(ipv4 first: UInt8, _ second: UInt8, _ third: UInt8, _ fourth: UInt8) {
        bytes = [first, second, third, fourth]
        zone = 0
    }

    /// Whether this is a loopback address: 127.0.0.0/8 or ::1.
    public var isLoopback: Bool {
        guard bytes.count == Self.ipv4Length else {
            return bytes == Self.ipv6Loopback
        }

        return bytes.first == Self.ipv4LoopbackFirstByte
    }

    /// The address as text: dotted decimal for IPv4, RFC 5952's form for
    /// IPv6, such as `10.0.0.12` or `2001:db8::1`.
    public var description: String {
        guard bytes.count == Self.ipv6Length else {
            return bytes.map(String.init).joined(separator: ".")
        }

        return Self.ipv6Text(bytes)
    }

    // RFC 5952 4: lower-case hex groups without leading zeros, with the
    // longest run of two or more zero groups (the first of equal runs)
    // written as `::`.
    //
    //   2001:0db8:0000:0000:0000:0000:0000:0001  →  2001:db8::1
    private static func ipv6Text(_ bytes: [UInt8]) -> String {
        let groups = stride(from: 0, to: bytes.count, by: 2).map { index in
            UInt16(bytes[index]) << 8 | UInt16(bytes[index + 1])
        }
        let hex = groups.map { String($0, radix: 16) }
        guard let run = longestZeroRun(groups) else {
            return hex.joined(separator: ":")
        }

        let head = hex[..<run.lowerBound].joined(separator: ":")
        let tail = hex[run.upperBound...].joined(separator: ":")
        return head + "::" + tail
    }

    // The first longest run of zero groups, if it is at least two long.
    private static func longestZeroRun(_ groups: [UInt16]) -> Range<Int>? {
        var longest: Range<Int>?
        var start: Int?

        // A last group that isn't zero ends a run that reaches the end.
        for (index, group) in (groups + [1]).enumerated() {
            if group == 0 {
                start = start ?? index
                continue
            }

            if let runStart = start, index - runStart > longest?.count ?? 1 {
                longest = runStart..<index
            }
            start = nil
        }
        return longest
    }
}
