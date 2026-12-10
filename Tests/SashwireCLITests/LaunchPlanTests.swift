import SashwireCore
import Testing

@testable import SashwireCLI

@Suite("Launch plan")
struct LaunchPlanTests {
    private static let openByBundleID = ["/usr/bin/open", "-g", "-b", "org.vinnyt.sashwire"]

    @Test("a CLI inside Sashwire.app opens that app first, then the app by bundle id")
    func insideTheApp() {
        let commands = LaunchPlan.commands(
            resolvedExecutable: "/Users/v/Applications/Sashwire.app/Contents/Helpers/sashwire"
        )

        #expect(
            commands == [
                ["/usr/bin/open", "-g", "/Users/v/Applications/Sashwire.app"], Self.openByBundleID,
            ]
        )
    }

    @Test(
        "every command opens the app in the background, so the person at the Mac keeps focus",
        arguments: [
            "/Users/v/Applications/Sashwire.app/Contents/Helpers/sashwire",
            "/Users/v/dev/sashwire/.build/debug/sashwire",
        ]
    )
    func opensInBackground(resolvedExecutable: String) {
        let commands = LaunchPlan.commands(resolvedExecutable: resolvedExecutable)

        #expect(commands.allSatisfy { $0.starts(with: ["/usr/bin/open", "-g"]) })
    }

    @Test("the CLI's place in the app comes from the bundle layout")
    func helperSuffixIsBundleLayout() {
        #expect(LaunchPlan.helperSuffix == BundleLayout.helperPath)
    }

    @Test(
        "a CLI outside an app bundle opens the app by bundle id",
        arguments: [
            "/Users/v/dev/sashwire/.build/debug/sashwire",
            "/usr/local/Contents/Helpers/sashwire",
            nil,
        ] as [String?]
    )
    func outsideTheApp(resolvedExecutable: String?) {
        #expect(
            LaunchPlan.commands(resolvedExecutable: resolvedExecutable) == [Self.openByBundleID])
    }
}
