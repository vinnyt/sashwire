import Testing

@testable import SashwireAppCore

@Suite("Relaunch plan")
struct RelaunchPlanTests {
    // Waits up to 300 × 0.1 s for process $1 to exit, then opens bundle $2
    // in the background, as the CLI does.
    @Test("the wait script is fixed text")
    func scriptExact() {
        let expected =
            #"i=0; while kill -0 "$1" 2>/dev/null; do i=$((i + 1)); "#
            + #"if [ "$i" -ge 300 ]; then exit 1; fi; /bin/sleep 0.1; done; "#
            + #"exec /usr/bin/open -g "$2""#

        #expect(RelaunchPlan.waitScript == expected)
    }

    @Test("the command runs the script with the process ID and bundle as arguments")
    func commandExact() {
        let command = RelaunchPlan.command(
            processID: 4321, bundlePath: "/Users/v/Applications/Sashwire.app")

        #expect(
            command == [
                "/bin/sh", "-c", RelaunchPlan.waitScript, "sashwire-reopen", "4321",
                "/Users/v/Applications/Sashwire.app",
            ]
        )
    }

    // Quotes, spaces, `$` and backticks in the path never reach the
    // script's text.
    @Test("the bundle path is passed verbatim, never spliced into the script")
    func pathIsAnArgument() throws {
        let path = #"/Users/v/My 'Apps' "$(id)" `id`/Sashwire.app"#

        let command = try #require(RelaunchPlan.command(processID: 4321, bundlePath: path))

        #expect(command.last == path)
        #expect(command[2] == RelaunchPlan.waitScript)
    }

    // A debug build runs outside any bundle; there's nothing to reopen.
    @Test(
        "there is no command unless Sashwire runs from an app bundle",
        arguments: ["/Users/v/dev/.build/debug", "/Users/v/Sashwire.app/"]
    )
    func needsABundle(bundlePath: String) {
        #expect(RelaunchPlan.command(processID: 4321, bundlePath: bundlePath) == nil)
    }

    // `open` would read a path starting with "-" as an option.
    @Test(
        "there is no command unless the bundle path is absolute",
        arguments: ["Applications/Sashwire.app", "-aSashwire.app"]
    )
    func needsAnAbsolutePath(bundlePath: String) {
        #expect(RelaunchPlan.command(processID: 4321, bundlePath: bundlePath) == nil)
    }
}
