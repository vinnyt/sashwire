import Testing

@testable import SashwireAppCore

private let helper = "/Applications/Sashwire.app/Contents/Helpers/sashwire"
private let otherCopy = "/Users/v/Applications/Sashwire.app/Contents/Helpers/sashwire"

// A helper path a shell would split at the space and end the quote at
// the apostrophe, and its one shell word.
private let awkwardHelper = "/Applications/My Apps/Ca'se.app/Contents/Helpers/sashwire"
private let awkwardWord = #"'/Applications/My Apps/Ca'\''se.app/Contents/Helpers/sashwire'"#

// The helper of a copy opened where it was downloaded: macOS runs it
// from a temporary, read-only copy that goes away (App Translocation).
private let translocatedHelper =
    "/private/var/folders/x1/abc123/T/AppTranslocation/6A1D9C2E-0F3B-4C5D-8E7F-9A0B1C2D3E4F"
    + "/d/Sashwire.app/Contents/Helpers/sashwire"

// The helper of a copy opened on a disk image.
private let diskImageHelper = "/Volumes/Sashwire/Sashwire.app/Contents/Helpers/sashwire"

// Whatever is at /usr/local/bin/sashwire: a copy that can't install the
// tool links nothing over any of it.
private let anyExisting: [ToolPathState] = [
    .missing, .link(pointingTo: translocatedHelper), .link(pointingTo: diskImageHelper),
    .link(pointingTo: helper), .link(pointingTo: otherCopy), .otherFile,
]

// Homebrew's working link into its own copy of Sashwire.
private let homebrewOwn = HomebrewLink.working(
    .link(pointingTo: "../Cellar/sashwire/0.1.0/bin/sashwire"))

// A copy that can't install the tool: its helper, what its volume reads
// as, and why it can't. The label names the case in test output.
struct UnlinkableCopy: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let helper: String
    let volume: VolumeAccess
    let problem: ToolInstallProblem
}

private let unlinkable = [
    UnlinkableCopy(
        testDescription: "translocated", helper: translocatedHelper, volume: .writable,
        problem: .needsMove),
    UnlinkableCopy(
        testDescription: "on a disk image", helper: diskImageHelper, volume: .readOnly,
        problem: .needsMove),
    UnlinkableCopy(
        testDescription: "helper missing", helper: helper, volume: .unknown,
        problem: .helperMissing),
]

// What the plan sees at /usr/local/bin/sashwire and at Homebrew's link,
// and the step it should choose. The label names the case in test
// output.
struct ToolSituation: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let existing: ToolPathState
    let homebrew: HomebrewLink
    let expected: ToolInstallStep

    init(
        _ label: String, _ existing: ToolPathState, homebrew: HomebrewLink = .missing,
        _ expected: ToolInstallStep
    ) {
        testDescription = label
        self.existing = existing
        self.homebrew = homebrew
        self.expected = expected
    }
}

private let situations = [
    ToolSituation("a link to this copy", .link(pointingTo: helper), .alreadyInstalled),

    // A link to this copy, which can stay, is installed whatever Homebrew
    // did.
    ToolSituation(
        "a link to this copy, beside Homebrew's", .link(pointingTo: helper), homebrew: homebrewOwn,
        .alreadyInstalled),
    ToolSituation(
        "Homebrew's link and nothing here", .missing, homebrew: homebrewOwn, .homebrewInstalled),
    ToolSituation(
        "Homebrew's link and another copy's", .link(pointingTo: otherCopy), homebrew: homebrewOwn,
        .homebrewInstalled),

    // The cask links its helper by its path in Applications; this copy
    // is that one, and it can stay.
    ToolSituation(
        "Homebrew's link into this copy", .missing,
        homebrew: .working(.link(pointingTo: helper)), .homebrewInstalled),
    ToolSituation(
        "Homebrew's file, not a link", .missing, homebrew: .working(.otherFile),
        .homebrewInstalled),
    ToolSituation(
        "a link to another copy of Sashwire", .link(pointingTo: otherCopy), .link(.replace)),

    // The way back from a link made to a translocated copy before
    // Sashwire refused one: a copy that can stay replaces it.
    ToolSituation(
        "a link into a translocated copy", .link(pointingTo: translocatedHelper), .link(.replace)),

    // Only a helper inside a bundle named exactly Sashwire.app counts.
    ToolSituation(
        "a link into an app whose name ends in Sashwire",
        .link(pointingTo: "/Applications/NotSashwire.app/Contents/Helpers/sashwire"), .blocked),
    ToolSituation(
        "a link to another program", .link(pointingTo: "/opt/tools/bin/sashwire"), .blocked),
    ToolSituation("a file or folder", .otherFile, .blocked),
    ToolSituation("nothing there", .missing, .link(.create)),
]

// What Install Command-Line Tool… decides from what is at
// /usr/local/bin/sashwire, the commands it runs as root, and what it says.
@Suite("Tool install")
struct ToolInstallTests {
    @Test("the plan", arguments: situations)
    func plan(_ situation: ToolSituation) {
        let step = ToolInstallPlan.step(
            helper: helper, volume: .writable, existing: situation.existing,
            homebrew: situation.homebrew)

        #expect(step == situation.expected)
    }

    // A link to a translocated copy breaks once macOS removes it, so even
    // one that already points there doesn't count as installed.
    @Test("a copy macOS translocated has to move first, whatever is there", arguments: anyExisting)
    func translocated(existing: ToolPathState) {
        let step = ToolInstallPlan.step(
            helper: translocatedHelper, volume: .writable, existing: existing, homebrew: .missing)

        #expect(step == .unavailable(.needsMove))
    }

    @Test(
        "a copy on a read-only volume, such as a disk image, has to move first, whatever is there",
        arguments: anyExisting)
    func readOnlyVolume(existing: ToolPathState) {
        let step = ToolInstallPlan.step(
            helper: diskImageHelper, volume: .readOnly, existing: existing, homebrew: .missing)

        #expect(step == .unavailable(.needsMove))
    }

    // Its volume reads as unknown only when the helper can't be read, as
    // when it is missing from a damaged copy.
    @Test(
        "a copy whose helper can't be read is missing it, whatever is there", arguments: anyExisting
    )
    func helperMissing(existing: ToolPathState) {
        let step = ToolInstallPlan.step(
            helper: helper, volume: .unknown, existing: existing, homebrew: .missing)

        #expect(step == .unavailable(.helperMissing))
    }

    // Homebrew's working link into its own copy, not this one, keeps
    // working wherever this copy runs.
    @Test(
        "Homebrew's link into its own copy is installed beside a copy that can't install the tool",
        arguments: unlinkable, anyExisting)
    func homebrewBesideUnlinkable(copy: UnlinkableCopy, existing: ToolPathState) {
        let step = ToolInstallPlan.step(
            helper: copy.helper, volume: copy.volume, existing: existing, homebrew: homebrewOwn)

        #expect(step == .homebrewInstalled)
    }

    // The cask links the helper inside its own copy, so a link into this
    // copy fails with it: a damaged cask copy says its tool is missing.
    @Test(
        "Homebrew's link into this very copy doesn't count while it can't install the tool",
        arguments: unlinkable, anyExisting)
    func homebrewIntoUnlinkable(copy: UnlinkableCopy, existing: ToolPathState) {
        let step = ToolInstallPlan.step(
            helper: copy.helper, volume: copy.volume, existing: existing,
            homebrew: .working(.link(pointingTo: copy.helper)))

        #expect(step == .unavailable(copy.problem))
    }

    // Only a folder named exactly AppTranslocation is macOS's.
    @Test(
        "a path that only contains the word AppTranslocation links as usual",
        arguments: [
            "/Applications/AppTranslocationTools/Sashwire.app/Contents/Helpers/sashwire",
            "/Users/v/MyAppTranslocation/Sashwire.app/Contents/Helpers/sashwire",
        ])
    func translocationWordOnly(helper: String) {
        let step = ToolInstallPlan.step(
            helper: helper, volume: .writable, existing: .missing, homebrew: .missing)

        #expect(step == .link(.create))
    }

    // The path can change between the check and the password prompt, so
    // each command checks it again. Each guard holds for the path as it
    // is when its `test` runs, which narrows the window but doesn't
    // close it:
    //
    // - create: `ln -s` without `-f` fails on a file or a link, but makes
    //   its link inside a folder or a link to one. `test ! -d` refuses
    //   both, and `-h` stops `ln` following a link to a folder that
    //   appears after the test. A real folder made between `test ! -d`
    //   and `ln` still gets the link inside it.
    // - replace: `test -L` acts only while the path is a link, so `-f`
    //   removes the link it found, and `-h` replaces a link to a folder
    //   instead of linking inside it. A file swapped in between `test -L`
    //   and `ln -sfh` is still replaced.
    //
    // On stock macOS only root can write /usr/local/bin.
    @Test("each command checks the path again just before it links")
    func commandsExact() {
        #expect(
            ToolInstallCommand.shell(.create, helper: helper)
                == "/bin/mkdir -p /usr/local/bin && /bin/test ! -d /usr/local/bin/sashwire "
                + "&& /bin/ln -sh '/Applications/Sashwire.app/Contents/Helpers/sashwire' "
                + "/usr/local/bin/sashwire")
        #expect(
            ToolInstallCommand.shell(.replace, helper: helper)
                == "/bin/test -L /usr/local/bin/sashwire && /bin/ln -sfh "
                + "'/Applications/Sashwire.app/Contents/Helpers/sashwire' /usr/local/bin/sashwire")
    }

    @Test("paths are quoted")
    func pathsQuoted() {
        #expect(
            ToolInstallCommand.shell(.create, helper: awkwardHelper)
                == "/bin/mkdir -p /usr/local/bin && /bin/test ! -d /usr/local/bin/sashwire "
                + "&& /bin/ln -sh " + awkwardWord + " /usr/local/bin/sashwire")
        #expect(
            ToolInstallCommand.shell(.replace, helper: awkwardHelper)
                == "/bin/test -L /usr/local/bin/sashwire && /bin/ln -sfh " + awkwardWord
                + " /usr/local/bin/sashwire")

        // Backslashes first, so the ones added before quotes aren't doubled.
        #expect(
            ToolInstallCommand.appleScript(shell: #"echo "a\b""#)
                == #"do shell script "echo \"a\\b\"" with administrator privileges"#)

        // The shell's `'\''` keeps its backslash once AppleScript reads it.
        #expect(
            ToolInstallCommand.appleScript(
                shell: ToolInstallCommand.shell(.create, helper: awkwardHelper))
                == #"do shell script "/bin/mkdir -p /usr/local/bin && "#
                + #"/bin/test ! -d /usr/local/bin/sashwire && /bin/ln -sh "#
                + #"'/Applications/My Apps/Ca'\\''se.app/Contents/Helpers/sashwire' "#
                + #"/usr/local/bin/sashwire" with administrator privileges"#)
    }

    // The tests of the flow compare messages by name; this pins the words.
    @Test("each message says what happened, in the fixed text")
    func messagesExact() {
        #expect(
            ToolInstallText.installed
                == ToolInstallMessage(
                    title: "Command-line tool installed",
                    body: "Run sashwire after you ssh in to this Mac. For one-line commands "
                        + #"such as "ssh <this Mac> sashwire", add this line to ~/.zshenv on "#
                        + "this Mac:",
                    copyLine: #"export PATH="/usr/local/bin:$PATH""#))
        #expect(
            ToolInstallText.alreadyInstalled
                == ToolInstallMessage(
                    title: "The command-line tool is already installed",
                    body: "/usr/local/bin/sashwire points to this copy of Sashwire.",
                    copyLine: nil))
        #expect(
            ToolInstallText.homebrewInstalled
                == ToolInstallMessage(
                    title: "Homebrew installed the command-line tool",
                    body: "/opt/homebrew/bin/sashwire is already there, so Sashwire left "
                        + "/usr/local/bin alone.",
                    copyLine: nil))
        #expect(
            ToolInstallText.blocked
                == ToolInstallMessage(
                    title: "Something else is at /usr/local/bin/sashwire",
                    body: "Sashwire didn't replace it. Move or delete it, then try again.",
                    copyLine: nil))
        #expect(
            ToolInstallText.failed(helper: awkwardHelper)
                == ToolInstallMessage(
                    title: "Sashwire couldn't install the command-line tool",
                    body: "macOS refused to make the link. Try again, or make it yourself: "
                        + "sudo ln -s " + awkwardWord + " /usr/local/bin/sashwire",
                    copyLine: nil))
        #expect(ToolInstallText.copyLineTitle == "Copy Line")
        #expect(ToolInstallText.okTitle == "OK")
    }

    // Only a Finder drag turns translocation off: `mv` in Terminal keeps
    // what makes macOS translocate the app. From a disk image the drag
    // copies, from Downloads it moves, so the words fit either.
    @Test("a copy that can't install the tool is told why and what to do, in the fixed text")
    func unavailableMessagesExact() {
        #expect(
            ToolInstallText.unavailable(.needsMove)
                == ToolInstallMessage(
                    title: "Open Sashwire from Applications first",
                    body: "Sashwire is running from a disk image or from a temporary copy "
                        + "macOS made, so the sashwire command would stop working once that "
                        + "copy is gone. Quit Sashwire. In Finder, drag Sashwire to "
                        + "Applications, open it from there and choose Install Command-Line "
                        + "Tool… in its menu.",
                    copyLine: nil))
        #expect(
            ToolInstallText.unavailable(.helperMissing)
                == ToolInstallMessage(
                    title: "Sashwire's command-line tool is missing",
                    body: "Sashwire couldn't find the command-line tool inside this copy. "
                        + "Reinstall Sashwire.",
                    copyLine: nil))
    }
}
