import AppKit
import SashwireCore
import Testing

@testable import SashwireAppCore
@testable import SashwireMac

@Suite("Setup window")
@MainActor
struct SetupWindowTests {
    private static let page = SetupSteps.page(
        for: SetupFacts(
            screenRecording: .missing, reach: .noApps, input: .available, deferred: [],
            remoteLogin: .off, commandLineTool: .notInstalled, settingsOpened: [],
            notice: .empty,
            host: HostFacts(
                userName: "v", localHostName: nil, homeDirectory: "/Users/v",
                bundlePath: "/Applications/Sashwire.app", processID: 1,
                controlPermission: .accessibility)))

    // Every line of text in `view`.
    private static func labels(in view: NSView) -> [NSTextField] {
        view.subviews.flatMap { labels(in: $0) + [$0 as? NSTextField].compactMap(\.self) }
    }

    // A vibrant view that fades is blended differently from one at rest:
    // text would change its brightness as an animated page change ends.
    @Test("the page's text isn't blended into what is behind the window")
    func textIsPlain() throws {
        _ = NSApplication.shared
        let controller = SetupWindowController()
        controller.update(Self.page)

        let window = NSApplication.shared.windows.first { $0.delegate === controller }
        let labels = Self.labels(in: try #require(window?.contentView))

        #expect(!labels.isEmpty)
        #expect(labels.allSatisfy { !$0.effectiveAppearance.allowsVibrancy })
    }
}
