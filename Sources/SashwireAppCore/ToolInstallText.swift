/// What Install Command-Line Tool… tells the person at the Mac: a title,
/// a body and, after an install, a line to copy.
public struct ToolInstallMessage: Equatable, Sendable {
    /// The alert's title.
    public let title: String

    /// The alert's text, under the title.
    public let body: String

    /// A line shown under the body, with a button that copies it; nil when
    /// there is none.
    public let copyLine: String?
}

/// The text of Install Command-Line Tool…'s alerts. It appears only in
/// AppKit alerts, never in a terminal.
public enum ToolInstallText {
    /// The button that copies a message's line.
    public static let copyLineTitle = "Copy Line"

    /// The button that dismisses a message.
    public static let okTitle = "OK"

    // The line that puts the link's folder on the PATH of a command run
    // straight from `ssh`, which reads ~/.zshenv but no login files.
    // Sashwire never adds it itself.
    private static let zshenvLine = #"export PATH="/usr/local/bin:$PATH""#

    private static let manualPrefix = "sudo ln -s "
    private static let manualSuffix = " " + ToolInstallPaths.link

    // The link is made.
    static let installed = ToolInstallMessage(
        title: "Command-line tool installed",
        body: "Run sashwire after you ssh in to this Mac. For one-line commands such as "
            + #""ssh <this Mac> sashwire", add this line to ~/.zshenv on this Mac:"#,
        copyLine: zshenvLine)

    // The link already points to this copy.
    static let alreadyInstalled = ToolInstallMessage(
        title: "The command-line tool is already installed",
        body: "/usr/local/bin/sashwire points to this copy of Sashwire.",
        copyLine: nil)

    // Homebrew's link is there, so /usr/local/bin is left alone.
    static let homebrewInstalled = ToolInstallMessage(
        title: "Homebrew installed the command-line tool",
        body: "/opt/homebrew/bin/sashwire is already there, so Sashwire left /usr/local/bin alone.",
        copyLine: nil)

    // Something Sashwire didn't make is at the link's path.
    static let blocked = ToolInstallMessage(
        title: "Something else is at /usr/local/bin/sashwire",
        body: "Sashwire didn't replace it. Move or delete it, then try again.",
        copyLine: nil)

    // A copy running from a disk image or a temporary copy macOS made.
    // The running copy stays put until it quits, so it says to quit and
    // open the one in Applications. Only a Finder drag turns translocation
    // off: `mv` in Terminal keeps what makes macOS translocate the app.
    // From a disk image the drag copies, from Downloads it moves, so the
    // words fit either.
    private static let moveBody =
        "Sashwire is running from a disk image or from a temporary copy macOS made, so the "
        + "sashwire command would stop working once that copy is gone. Quit Sashwire. In "
        + "Finder, drag Sashwire to Applications, open it from there and choose "
        + MenuActions.installToolTitle + " in its menu."

    // A copy whose helper can't be read, as when it is missing.
    private static let missingBody =
        "Sashwire couldn't find the command-line tool inside this copy. Reinstall Sashwire."

    // Why this copy can't install the tool, and what to do. Setup's tool
    // step and Ready show the same body.
    static func unavailable(_ problem: ToolInstallProblem) -> ToolInstallMessage {
        switch problem {
        case .needsMove:
            ToolInstallMessage(
                title: "Open Sashwire from Applications first", body: moveBody, copyLine: nil)
        case .helperMissing:
            ToolInstallMessage(
                title: "Sashwire's command-line tool is missing", body: missingBody,
                copyLine: nil)
        }
    }

    // macOS refused the password or the command failed. The command it
    // suggests names `helper` as one shell word.
    static func failed(helper: String) -> ToolInstallMessage {
        ToolInstallMessage(
            title: "Sashwire couldn't install the command-line tool",
            body: "macOS refused to make the link. Try again, or make it yourself: "
                + manualPrefix + ToolInstallCommand.shellWord(helper) + manualSuffix,
            copyLine: nil)
    }
}
