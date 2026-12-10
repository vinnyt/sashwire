import Foundation
import SashwireCore

/// What the person asked the `sashwire` command to do.
public enum CLICommand: Equatable, Sendable {
    /// No arguments: open the interactive window picker.
    case interactive

    /// `--version`: print the version banner.
    case version

    /// `list`: print every window that can be shown, one per line.
    case list

    /// `show <app name | window id>`: show one window.
    case show(ShowTarget)

    /// `show` with nothing after it.
    case missingTarget

    /// `launch <app name>`: start an installed app and say how many
    /// windows it has.
    case launch(String)

    /// `launch` with nothing after it.
    case missingLaunchTarget

    /// An argument we don't recognise. Reported, never silently ignored.
    case unknown(String)

    static let listWord = "list"
    static let showWord = "show"
    static let launchWord = "launch"

    private static let versionFlag = "--version"

    /// Joins the words after `show` or `launch`, so `show Google Chrome`
    /// needs no quotes.
    private static let wordSeparator = " "

    /// A window id is 1 to 10 ASCII digits, as `sashwire list` prints it
    /// (`UInt32.max` has 10).
    private static let maxWindowIDDigits = 10
    private static let asciiDigits = UInt8(ascii: "0")...UInt8(ascii: "9")

    /// Parses the arguments after the program name.
    public static func parse(_ arguments: [String]) -> CLICommand {
        guard let first = arguments.first else {
            return .interactive
        }

        let rest = Array(arguments.dropFirst())
        switch first {
        case versionFlag:
            return withoutArguments(.version, rest)

        case listWord:
            return withoutArguments(.list, rest)

        case showWord:
            return parseShow(rest)

        case launchWord:
            return parseLaunch(rest)

        default:
            return .unknown(first)
        }
    }

    /// One-line version text, e.g. `sashwire 0.1.0-dev (protocol 1)`.
    public static var versionBanner: String {
        "sashwire \(SashwireVersion.release) (protocol \(SashwireVersion.protocolVersion))"
    }

    // `--version` and `list` take no arguments; the first extra one is
    // reported.
    private static func withoutArguments(_ command: CLICommand, _ rest: [String]) -> CLICommand {
        guard let extra = rest.first else {
            return command
        }

        return .unknown(extra)
    }

    // The words are joined and trimmed, so `show ""` has no target and
    // `show " 42"` is window 42. A target that reads as a window id is one;
    // anything else, including a number too large for an id, is an app name.
    private static func parseShow(_ rest: [String]) -> CLICommand {
        let target = joined(rest)
        guard !target.isEmpty else {
            return .missingTarget
        }

        if let windowID = windowID(target) {
            return .show(.windowID(windowID))
        }

        return .show(.appName(target))
    }

    // The app name after `launch`, joined and trimmed as `show`'s target.
    private static func parseLaunch(_ rest: [String]) -> CLICommand {
        let name = joined(rest)
        guard !name.isEmpty else {
            return .missingLaunchTarget
        }

        return .launch(name)
    }

    // The words after a command, joined by spaces and trimmed.
    private static func joined(_ rest: [String]) -> String {
        rest.joined(separator: wordSeparator).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // `target` as a window id: 1 to 10 ASCII digits that fit `UInt32`.
    // `UInt32(_:)` alone would also take "+42", "-0" and "00000000042".
    private static func windowID(_ target: String) -> UInt32? {
        let bytes = target.utf8
        guard bytes.count <= maxWindowIDDigits, bytes.allSatisfy(asciiDigits.contains) else {
            return nil
        }

        return UInt32(target)
    }
}

/// The window `sashwire show` should show.
public enum ShowTarget: Equatable, Sendable {
    /// The window with this id, as `sashwire list` prints it.
    case windowID(UInt32)

    /// The first window of the app with this name, in any case.
    case appName(String)
}
