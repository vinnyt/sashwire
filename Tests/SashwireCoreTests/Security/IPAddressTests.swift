import Testing

@testable import SashwireCore

@Suite("IP address")
struct IPAddressTests {
    // 2001:db8::1, written out.
    private static let documentation: [UInt8] = [
        0x20, 0x01, 0x0D, 0xB8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1,
    ]

    // ::ffff:10.0.0.12, an IPv4-mapped IPv6 address.
    private static let mapped: [UInt8] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xFF, 0xFF, 10, 0, 0, 12]

    @Test("an IPv4 address is written in dotted decimal")
    func ipv4Text() throws {
        let address = try #require(IPAddress(bytes: [10, 0, 0, 12]))

        #expect(address.description == "10.0.0.12")
    }

    @Test("an IPv4 address can be made from its four bytes")
    func ipv4FromBytes() {
        #expect(IPAddress(ipv4: 10, 0, 0, 12) == IPAddress(bytes: [10, 0, 0, 12]))
    }

    @Test(
        "an IPv6 address is written as RFC 5952 says",
        arguments: [
            ([UInt8](repeating: 0, count: 16), "::"),
            ([UInt8](repeating: 0, count: 15) + [1], "::1"),
            ([0xFE, 0x80] + [UInt8](repeating: 0, count: 13) + [1], "fe80::1"),
            ([0, 1] + [UInt8](repeating: 0, count: 14), "1::"),
            (documentation, "2001:db8::1"),
            // A lone zero group isn't shortened.
            ([0x20, 0x01, 0x0D, 0xB8, 0, 0, 0, 1, 0, 1, 0, 1, 0, 1, 0, 1], "2001:db8:0:1:1:1:1:1"),
            // The longest run of zeros is shortened; of equal runs, the first.
            ([0x20, 0x01, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 1], "2001:0:0:1::1"),
            ([0x20, 0x01, 0x0D, 0xB8, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1], "2001:db8::1:0:0:1"),
            // Hex is lower case, without leading zeros.
            (
                [0xAB, 0xCD, 0x0E, 0xF0, 0, 0x0A, 0, 0, 0, 0, 0, 0, 0, 0, 0xFF, 0xFF],
                "abcd:ef0:a::ffff"
            ),
        ] as [([UInt8], String)]
    )
    func ipv6Text(bytes: [UInt8], text: String) throws {
        let address = try #require(IPAddress(bytes: bytes))

        #expect(address.description == text)
    }

    @Test("an IPv4-mapped IPv6 address is the IPv4 address, as sshd shows it")
    func mappedIsIPv4() throws {
        let address = try #require(IPAddress(bytes: Self.mapped))

        #expect(address == IPAddress(bytes: [10, 0, 0, 12]))
        #expect(address.description == "10.0.0.12")
    }

    @Test("bytes that are neither 4 nor 16 long are no address", arguments: [0, 3, 5, 15, 17])
    func wrongLength(count: Int) {
        #expect(IPAddress(bytes: [UInt8](repeating: 1, count: count)) == nil)
    }

    @Test(
        "127.0.0.0/8 and ::1 are loopback, mapped ones too",
        arguments: [
            ([127, 0, 0, 1], true),
            ([127, 1, 2, 3], true),
            ([UInt8](repeating: 0, count: 15) + [1], true),
            ([UInt8](repeating: 0, count: 10) + [0xFF, 0xFF, 127, 0, 0, 1], true),
            ([10, 0, 0, 12], false),
            ([128, 0, 0, 1], false),
            ([UInt8](repeating: 0, count: 16), false),
            ([0xFE, 0x80] + [UInt8](repeating: 0, count: 13) + [1], false),
        ] as [([UInt8], Bool)]
    )
    func loopback(bytes: [UInt8], isLoopback: Bool) throws {
        let address = try #require(IPAddress(bytes: bytes))

        #expect(address.isLoopback == isLoopback)
    }

    // fe80::1 is on lo0 of every Mac; a host on the network may use it too,
    // on another interface. The zone tells them apart.
    @Test("addresses in different zones differ, though they are written the same")
    func zoneSetsApart() throws {
        let linkLocal = [0xFE, 0x80] + [UInt8](repeating: 0, count: 13) + [1]
        let loopbackZone = try #require(IPAddress(bytes: linkLocal, zone: 1))
        let networkZone = try #require(IPAddress(bytes: linkLocal, zone: 14))

        #expect(loopbackZone != networkZone)
        #expect(loopbackZone == IPAddress(bytes: linkLocal, zone: 1))
        #expect(networkZone.description == "fe80::1")
    }

    @Test("an IPv4 address has no zone")
    func ipv4IgnoresZone() {
        #expect(IPAddress(bytes: [10, 0, 0, 12], zone: 4) == IPAddress(bytes: [10, 0, 0, 12]))
        #expect(IPAddress(bytes: Self.mapped, zone: 4) == IPAddress(bytes: [10, 0, 0, 12]))
    }
}
