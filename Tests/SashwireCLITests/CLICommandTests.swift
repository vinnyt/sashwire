import Testing

@testable import SashwireCLI

@Suite("CLI argument parsing")
struct CLICommandTests {
    @Test("no arguments opens the interactive picker")
    func noArguments() {
        #expect(CLICommand.parse([]) == .interactive)
    }

    @Test("--version asks for the version")
    func versionFlag() {
        #expect(CLICommand.parse(["--version"]) == .version)
    }

    @Test("an unknown argument is reported, not ignored")
    func unknownArgument() {
        #expect(CLICommand.parse(["--bogus"]) == .unknown("--bogus"))
    }

    @Test("an argument after --version is reported, not ignored")
    func versionExtraArgument() {
        #expect(CLICommand.parse(["--version", "extra"]) == .unknown("extra"))
    }

    @Test(
        "list and show parse to their commands",
        arguments: [
            (["list"], CLICommand.list),
            (["show", "42"], .show(.windowID(42))),
            (["show", "Google", "Chrome"], .show(.appName("Google Chrome"))),
            (["show", "4294967296"], .show(.appName("4294967296"))),
            (["show"], .missingTarget),
            (["show", ""], .missingTarget),
            (["show", "  "], .missingTarget),
            (["show", " 42"], .show(.windowID(42))),
            (["show", "0042"], .show(.windowID(42))),
            (["show", "+42"], .show(.appName("+42"))),
            (["show", "-0"], .show(.appName("-0"))),
            (["show", "00000000042"], .show(.appName("00000000042"))),
            (["list", "x"], .unknown("x")),
            (["launch", "Notes"], .launch("Notes")),
            (["launch", "Google", "Chrome"], .launch("Google Chrome")),
            (["launch", " Xcode-beta "], .launch("Xcode-beta")),
            (["launch", "42"], .launch("42")),
        ]
    )
    func subcommands(commandLine: [String], expected: CLICommand) {
        #expect(CLICommand.parse(commandLine) == expected)
    }

    @Test("launch with no name is a usage error", arguments: [["launch"], ["launch", " "]])
    func missingName(commandLine: [String]) {
        #expect(CLICommand.parse(commandLine) == .missingLaunchTarget)
    }

    @Test("version banner names the tool and its release")
    func versionBanner() {
        #expect(CLICommand.versionBanner == "sashwire 1.1.1-dev (protocol 1)")
    }
}
