/// Where the CLI's SSH session comes from, sent before `show` so the menu
/// can label the session.
///
/// A display label only, never a security input: the CLI reports it and
/// could report anything. The wire checks only its length, so every
/// display path sanitises it: the menu shows it through `MenuText`, and
/// the terminal through `TerminalText.fitted(_:toCells:)`.
public struct ClientInfo: Codable, Equatable, Sendable {
    // Longest client address kept from SSH_CONNECTION, in characters. An
    // IPv6 address with a zone index fits easily.
    private static let maxClientCharacters = 64

    // What an IPv4 or IPv6 address, with an optional `%zone`, is made of.
    private static let clientCharacters = Set(
        "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz.:%".unicodeScalars)

    /// The SSH client's address, such as `10.0.0.12`, or nil when unknown.
    public let sshClient: String?

    /// Client info naming `sshClient`.
    public init(sshClient: String?) {
        self.sshClient = sshClient
    }

    /// Client info from the session's `SSH_CONNECTION` value, which is
    /// `"<client address> <client port> <server address> <server port>"`.
    ///
    /// Keeps the first field only if it is 1 to 64 characters of letters,
    /// digits, `.`, `:` and `%`; otherwise `sshClient` is nil. For example,
    /// `"10.0.0.12 52144 10.0.0.2 22"` gives `10.0.0.12`.
    public init(sshConnection: String?) {
        let field = sshConnection?.split(separator: " ", omittingEmptySubsequences: false).first
        sshClient = field.flatMap(Self.address)
    }

    // `field` as a client address, or nil if it doesn't look like one.
    private static func address(_ field: Substring) -> String? {
        let scalars = field.unicodeScalars
        guard (1...maxClientCharacters).contains(scalars.count),
            scalars.allSatisfy(clientCharacters.contains)
        else {
            return nil
        }

        return String(field)
    }
}

extension ClientInfo: JSONPayload {
    func validate() throws(WireError) {
        if let sshClient {
            try WireLimits.checkLength(sshClient, .clientInfo)
        }
    }
}
