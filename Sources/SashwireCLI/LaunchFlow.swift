import SashwireCore

/// `sashwire launch <app>`: connects to Sashwire.app, asks for the
/// installed apps, picks the one the query names (`LaunchMatch`), starts
/// it and says how many windows it has.
///
///     connect -> hello -> appsRequest -> appsReply -> match
///       one      -> launch -> launchReply -> "Started Notes (2 windows)."
///       no match -> "no installed app matches 'xyz'."
///       several  -> the candidates, on standard error
///
/// Each of the app's answers, its hello, the installed apps and the
/// launch, has `AnswerLimit`'s time to come. It never touches the
/// terminal. The link is closed on every path once it is open. Every
/// failure ends the run through `CLIRunner`.
struct LaunchFlow {
    // Most candidates listed when the query matches several apps.
    private static let maxCandidates = 10

    // Most cells the typed query takes in a message, as in `CLIFailure`.
    private static let queryCells = 200

    private static let candidateIndent = "  "
    private static let columnGap = "  "
    private static let lineEnd = "\n"

    private let environment: CLIEnvironment

    /// A launch run in `environment`.
    init(environment: CLIEnvironment) {
        self.environment = environment
    }

    /// Starts the installed app `query` names and says so, or the failure
    /// that stopped the run.
    func run(_ query: String) async -> CLIOutcome {
        do throws(CLIFailure) {
            return try await launched(query)
        } catch {
            return CLIRunner.outcome(for: error)
        }
    }

    /// `Started ⟨name⟩ (2 windows).`, with the app's name fitted.
    static func started(_ name: String, windows: Int) -> String {
        let fittedName = TerminalText.fitted(name, toCells: ListText.appCells)
        let noun = windows == 1 ? "window" : "windows"
        return "Started \(fittedName) (\(windows) \(noun))."
    }

    /// `'⟨query⟩' matches 3 apps:`, with the query fitted.
    static func ambiguous(_ query: String, count: Int) -> String {
        "'\(TerminalText.fitted(query, toCells: queryCells))' matches \(count) apps:"
    }

    /// `  …and 4 more`: how many candidates were left out.
    static func more(_ count: Int) -> String {
        "  …and \(count) more"
    }

    // The run's outcome. The link is closed whatever happens.
    private func launched(_ query: String) async throws(CLIFailure) -> CLIOutcome {
        let link = AppLink(try await Connector(environment: environment).connect())
        let limit = AnswerLimit(timer: environment.answerTimer)
        let outcome: Result<CLIOutcome, CLIFailure>
        do throws(CLIFailure) {
            outcome = .success(try await Self.launch(query, over: link, within: limit))
        } catch {
            outcome = .failure(error)
        }

        await link.close()
        return try outcome.get()
    }

    // Shakes hands, lists the installed apps and starts the one `query`
    // names, each answer coming within `limit`. Several matches list
    // candidates and start nothing.
    private static func launch(
        _ query: String,
        over link: AppLink,
        within limit: AnswerLimit
    ) async throws(CLIFailure) -> CLIOutcome {
        try await link.handshake()
        let apps = try await limit.answer(from: link) { () throws(CLIFailure) in
            try await link.installedApps()
        }
        switch LaunchMatch.match(query, in: apps) {
        case .found(let app):
            let entry = try await limit.answer(from: link) { () throws(CLIFailure) in
                try await link.launch(app.target)
            }
            return CLIOutcome(
                exitCode: .success,
                standardOutput: started(entry.name, windows: entry.windows.count) + lineEnd,
                standardError: ""
            )

        case .noMatch:
            throw .noInstalledApp(query)

        case .several(let apps):
            return CLIRunner.outcome(reporting: candidates(query, apps))
        }
    }

    // The ambiguous line, the first `maxCandidates` candidates, then how
    // many more there are.
    private static func candidates(_ query: String, _ apps: [InstalledApp]) -> String {
        var lines = [ambiguous(query, count: apps.count)]
        lines += apps.prefix(maxCandidates).map(candidate)
        if apps.count > maxCandidates {
            lines.append(more(apps.count - maxCandidates))
        }

        return lines.joined(separator: lineEnd)
    }

    // `  Xcode  Xcode-beta.app  /Applications`, the name and file name
    // fitted as `sashwire list` fits app names.
    private static func candidate(_ app: InstalledApp) -> String {
        let name = TerminalText.fitted(app.name, toCells: ListText.appCells)
        let fileName = TerminalText.fitted(app.fileName, toCells: ListText.appCells)
        return candidateIndent
            + [name, fileName, app.folder.displayPath].joined(separator: columnGap)
    }
}
