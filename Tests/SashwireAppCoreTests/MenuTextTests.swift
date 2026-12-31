import SashwireAppCore
import Testing

@testable import SashwireCore

@Suite("Menu bar text")
struct MenuTextTests {
    // The owner's laptop, as the session process's connection shows it.
    private static let laptop = ShareClient.verified(
        SessionClient(address: IPAddress(ipv4: 10, 0, 0, 12), isViaThisMac: false))

    private static func share(
        appName: String = "Safari",
        title: String = "GitHub",
        client: ShareClient = laptop
    ) -> Share {
        Share(id: 1, appName: appName, windowTitle: title, sshClient: client)
    }

    private static func verified(_ address: IPAddress, isViaThisMac: Bool = false) -> ShareClient {
        .verified(SessionClient(address: address, isViaThisMac: isViaThisMac))
    }

    // MARK: - Status

    @Test(
        "a share's line says where its window came from",
        arguments: [
            (WindowPlace.dock, #"Notes — "Groceries" from the Dock   ssh 10.0.0.12"#),
            (.hiddenApp, #"Notes — "Groceries" from a hidden app   ssh 10.0.0.12"#),
            (.otherSpace, #"Notes — "Groceries" from another Space   ssh 10.0.0.12"#),
        ])
    func originNote(place: WindowPlace, line: String) {
        // The verified laptop: a reported client would add " (unverified)".
        let share = Share(
            id: 1, appName: "Notes", windowTitle: "Groceries", sshClient: Self.laptop,
            origin: place)

        #expect(MenuText.shareLine(share) == line)
    }

    @Test(
        "the status line counts shared windows",
        arguments: [(0, "Not sharing"), (1, "Sharing 1 window"), (2, "Sharing 2 windows")]
    )
    func statusLines(count: Int, line: String) {
        #expect(MenuText.statusLines(shareCount: count) == [line])
    }

    // MARK: - Permissions and setup

    @Test(
        "the permissions line marks each permission Sashwire uses; a ✗ opens setup",
        arguments: [
            (
                Permission.granted, ControlReach.everyApp, InputSupport.unavailable,
                MenuLine(title: "Permissions: Screen ✓", role: .inform)
            ),
            (
                .denied, .everyApp, .unavailable,
                MenuLine(title: "Permissions: Screen ✗", role: .opensSetup)
            ),
            (
                .granted, .noApps, .unavailable,
                MenuLine(title: "Permissions: Screen ✓", role: .inform)
            ),
            (
                .granted, .everyApp, .available,
                MenuLine(title: "Permissions: Screen ✓  Input ✓", role: .inform)
            ),
            (
                .granted, .noApps, .available,
                MenuLine(title: "Permissions: Screen ✓  Input ✗", role: .opensSetup)
            ),
            (
                .granted, .chosenApps, .available,
                MenuLine(title: "Permissions: Screen ✓  Input ✓ (chosen apps)", role: .inform)
            ),
            (
                .denied, .everyApp, .available,
                MenuLine(title: "Permissions: Screen ✗  Input ✓", role: .opensSetup)
            ),
        ]
    )
    func permissionsLine(
        screenRecording: Permission, control: ControlReach, input: InputSupport,
        line: MenuLine
    ) {
        let shown = MenuText.permissionsLine(
            screenRecording: screenRecording, control: control, input: input)

        #expect(shown == line)
    }

    @Test("the item that opens setup")
    func setUpTitle() {
        #expect(MenuText.setUpTitle == "Set Up Sashwire\u{2026}")
    }

    @Test("the socket problem lines")
    func socketLines() {
        #expect(MenuText.socketHeldLine == "Another program holds Sashwire's socket")
        #expect(MenuText.socketFailedLine == "Sashwire couldn't open its socket")
    }

    @Test("the menu bar symbol is hollow when idle and filled while sharing")
    func symbolNames() {
        #expect(MenuText.symbolName(shareCount: 0) == "circle")
        #expect(MenuText.symbolName(shareCount: 1) == "circle.inset.filled")
        #expect(MenuText.symbolName(shareCount: 3) == "circle.inset.filled")
    }

    // MARK: - Shares

    @Test("a share shows its app, quoted title and SSH client")
    func shareLine() {
        #expect(MenuText.shareLine(Self.share()) == "Safari — \"GitHub\"   ssh 10.0.0.12")
    }

    @Test("a verified IPv6 client is written as RFC 5952 says")
    func ipv6Client() throws {
        let address = try #require(
            IPAddress(bytes: [0x20, 0x01, 0x0D, 0xB8] + [UInt8](repeating: 0, count: 11) + [1]))

        let line = MenuText.shareLine(Self.share(client: Self.verified(address)))

        #expect(line == "Safari — \"GitHub\"   ssh 2001:db8::1")
    }

    @Test(
        "an unknown or blank reported SSH client shows as unknown", arguments: [nil, "", " \u{1B}"])
    func unknownClient(client: String?) {
        let line = MenuText.shareLine(Self.share(client: .reported(client)))

        #expect(line == "Safari — \"GitHub\"   ssh unknown")
    }

    // Any SSH user can come through this Mac: `ssh -J owner@mac
    // owner@localhost`, or a port forward to its port 22. So the mark
    // says where the connection came from, not who is at the Mac.
    @Test(
        "a verified client on this Mac is marked as coming via this Mac",
        arguments: [IPAddress(ipv4: 127, 0, 0, 1), IPAddress(ipv4: 10, 0, 0, 2)])
    func viaThisMacMarked(address: IPAddress) {
        let client = Self.verified(address, isViaThisMac: true)

        let line = MenuText.shareLine(Self.share(client: client))

        #expect(line == "Safari — \"GitHub\"   ssh \(address) (via this Mac)")
    }

    // The SSH user sets SSH_CONNECTION, the reported label's source: a
    // remote viewer can claim to be this Mac, and a program on this Mac
    // can claim to be the laptop.
    @Test(
        "a loopback label isn't marked as this Mac unless it's verified",
        arguments: ["127.0.0.1", "::1"])
    func reportedLoopbackNotMarked(client: String) {
        let line = MenuText.shareLine(Self.share(client: .reported(client)))

        #expect(line == "Safari — \"GitHub\"   ssh \(client) (unverified)")
    }

    @Test("a reported client is marked unverified")
    func reportedMarked() {
        let line = MenuText.shareLine(Self.share(client: .reported("10.0.0.12")))

        #expect(line == "Safari — \"GitHub\"   ssh 10.0.0.12 (unverified)")
    }

    @Test("a blank title shows as (untitled)", arguments: ["", "  ", "\u{1B}\u{200B}"])
    func untitled(title: String) {
        let line = MenuText.shareLine(Self.share(title: title))

        #expect(line == "Safari — \"(untitled)\"   ssh 10.0.0.12")
    }

    @Test("control and bidi characters from other apps are made inert")
    func hostileText() {
        let share = Self.share(
            appName: "Sa\u{202E}fari", title: "Git\u{1B}[2JHub",
            client: .reported("10.0.0.12\u{1B}[2J"))

        #expect(
            MenuText.shareLine(share) == "Safari — \"Git[2JHub\"   ssh 10.0.0.12[2J (unverified)")
    }

    @Test("app names are cut to 30 cells")
    func appWidth() {
        let fits = String(repeating: "a", count: 30)
        let long = String(repeating: "a", count: 31)

        #expect(MenuText.shareLine(Self.share(appName: fits)).hasPrefix(fits + " — "))
        let cut = String(repeating: "a", count: 29) + "… — "
        #expect(MenuText.shareLine(Self.share(appName: long)).hasPrefix(cut))
    }

    @Test("titles are cut to 40 cells")
    func titleWidth() {
        let long = String(repeating: "t", count: 41)
        let cut = String(repeating: "t", count: 39) + "…"

        let line = MenuText.shareLine(Self.share(title: long))

        #expect(line == "Safari — \"\(cut)\"   ssh 10.0.0.12")
    }

    @Test("SSH client labels are cut to 45 cells, before their mark")
    func clientWidth() {
        let long = String(repeating: "1", count: 46)
        let cut = String(repeating: "1", count: 44) + "…"

        let line = MenuText.shareLine(Self.share(client: .reported(long)))

        #expect(line == "Safari — \"GitHub\"   ssh \(cut) (unverified)")
    }
}
