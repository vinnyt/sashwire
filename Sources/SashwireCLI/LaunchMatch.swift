import SashwireCore

/// Which installed app `sashwire launch <app>` means.
///
/// Three tiers, each ignoring case:
///
///     1. the file name without `.app` is the query  ("xcode-beta" -> Xcode-beta.app)
///     2. the name is the query                       ("code" -> Code, not Codex)
///     3. the name or the file name starts with it    ("not" -> Notes)
///
/// One match in a tier wins. Several in a tier are ambiguous, so the
/// person can type more. A tier with no match passes to the next.
enum LaunchMatch {
    private static let appSuffix = ".app"

    /// The app in `apps` that `query` names, in the order of the tiers.
    /// Candidates keep the order of `apps`.
    static func match(_ query: String, in apps: [InstalledApp]) -> LaunchMatchResult {
        let wanted = query.lowercased()
        let tiers: [(InstalledApp) -> Bool] = [
            { stem(of: $0) == wanted },
            { $0.name.lowercased() == wanted },
            { starts($0, with: wanted) },
        ]

        for tier in tiers {
            let matches = apps.filter(tier)
            if matches.count > 1 {
                return .several(matches)
            }
            if let only = matches.first {
                return .found(only)
            }
        }
        return .noMatch
    }

    // Whether the app's name or file name starts with `wanted`, ignoring
    // case. `wanted` is in lower case.
    private static func starts(_ app: InstalledApp, with wanted: String) -> Bool {
        app.name.lowercased().hasPrefix(wanted) || app.fileName.lowercased().hasPrefix(wanted)
    }

    // The app's file name in lower case, without `.app`.
    private static func stem(of app: InstalledApp) -> String {
        let fileName = app.fileName.lowercased()
        guard fileName.hasSuffix(appSuffix) else {
            return fileName
        }

        return String(fileName.dropLast(appSuffix.count))
    }
}

/// What `LaunchMatch.match(_:in:)` found.
enum LaunchMatchResult: Equatable {
    /// Exactly one app, in the first tier that matched any.
    case found(InstalledApp)

    /// No app in any tier.
    case noMatch

    /// More than one app in the first tier that matched any.
    case several([InstalledApp])
}
