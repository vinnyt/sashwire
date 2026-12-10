/// The signing identities of Sashwire's two programs, and the code
/// requirements each checks the other against.
///
/// Contributors signing with their own Developer ID change `teamID` and
/// the two requirements here together with `TEAM_ID` in
/// `scripts/build_app.py`, whose tests check that both files agree.
public enum CodeRequirements {
    /// The Apple Developer Team ID that signs Sashwire.app and the CLI.
    public static let teamID = "6M4Q9X8ZTT"

    /// Sashwire.app's bundle and signing identifier.
    public static let appIdentifier = "org.vinnyt.sashwire"

    /// The `sashwire` CLI's signing identifier.
    public static let cliIdentifier = "org.vinnyt.sashwire.cli"

    // Each requirement is one line of text, written as a multi-line raw
    // literal so it stays within the length limit. Each line but the last
    // ends in `\#`, a line continuation: no line break. The build script's
    // tests join the lines the same way and compare the result verbatim.
    //
    // Both require Apple's chain to a Developer ID Application certificate
    // (the leaf's field 1.2.840.113635.100.6.1.13, which the team's Apple
    // Development certificate lacks) of Sashwire's team. The CLI's also
    // refuses the entitlements that let a debugger or another library into
    // it despite the hardened runtime; the build signs it with none.

    /// The requirement Sashwire.app checks a connecting CLI against.
    public static let cli = #"""
        anchor apple generic \#
        and certificate leaf[field.1.2.840.113635.100.6.1.13] \#
        and certificate leaf[subject.OU] = "6M4Q9X8ZTT" \#
        and identifier "org.vinnyt.sashwire.cli" \#
        and !(entitlement["com.apple.security.get-task-allow"] exists) \#
        and !(entitlement["com.apple.security.cs.disable-library-validation"] exists) \#
        and !(entitlement["com.apple.security.cs.allow-dyld-environment-variables"] exists)
        """#

    /// The requirement the CLI checks the socket's listener against.
    public static let app = #"""
        anchor apple generic \#
        and certificate leaf[field.1.2.840.113635.100.6.1.13] \#
        and certificate leaf[subject.OU] = "6M4Q9X8ZTT" \#
        and identifier "org.vinnyt.sashwire"
        """#
}
