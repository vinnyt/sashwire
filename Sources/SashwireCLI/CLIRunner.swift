import SashwireCore

/// Process exit codes the `sashwire` command uses.
public enum ExitCode: Int32, Sendable {
    /// Finished normally.
    case success = 0

    /// Failed for a reason other than bad usage.
    case failure = 1

    /// The arguments were wrong (BSD `sysexits.h` EX_USAGE).
    case usage = 64
}

/// Everything one run of the command produces, so tests can check it
/// without spawning a process.
public struct CLIOutcome: Equatable, Sendable {
    /// How the process should exit.
    public let exitCode: ExitCode

    /// Text for standard output.
    public let standardOutput: String

    /// Text for standard error.
    public let standardError: String
}

/// Turns command-line arguments into output and an exit code.
public enum CLIRunner {
    private static let toolName = "sashwire"

    /// Most cells an echoed argument takes.
    private static let argumentCells = 200

    /// The line every usage error ends with.
    private static let usageSummary =
        "usage: \(toolName) [list | show <app name | window id> | launch <app name> | --version]"

    private static let missingLaunchName = "\(CLICommand.launchWord) needs an app name"

    /// Runs the command for the arguments after the program name, reaching
    /// Sashwire.app and the terminal through `environment`. Only the
    /// picker, `list`, `show` and `launch` use it: `--version` and usage
    /// errors never connect.
    public static func run(_ arguments: [String], environment: CLIEnvironment) async -> CLIOutcome {
        switch CLICommand.parse(arguments) {
        case .version:
            return CLIOutcome(
                exitCode: .success,
                standardOutput: CLICommand.versionBanner + "\n",
                standardError: ""
            )

        case .interactive:
            return await ShowFlow.run(.picker, environment: environment)

        case .list:
            return await ListFlow(environment: environment).run()

        case .show(let target):
            return await ShowFlow.run(.window(target), environment: environment)

        case .missingTarget:
            return usageError("\(CLICommand.showWord) needs an app name or a window id")

        case .launch(let name):
            return await LaunchFlow(environment: environment).run(name)

        case .missingLaunchTarget:
            return usageError(missingLaunchName)

        case .unknown(let argument):
            let echoed = TerminalText.fitted(argument, toCells: argumentCells)
            return usageError("unknown argument '\(echoed)'")
        }
    }

    /// Prints `outcome` to `streams` as the process ends, and returns the
    /// code to exit with: the outcome's own, unless its standard output
    /// failed to write for a reason other than nobody reading it or a
    /// non-blocking stream not being ready. Then the output is incomplete,
    /// so the run fails and says so on standard error, as best it can.
    /// Standard error failing changes nothing: there is nowhere left to
    /// say so.
    public static func finish(_ outcome: CLIOutcome, to streams: any StandardStreams) async
        -> ExitCode
    {
        guard await streams.write(outcome.standardOutput, to: .output) == .failed else {
            _ = await streams.write(outcome.standardError, to: .error)
            return outcome.exitCode
        }

        let failed = self.outcome(for: .outputFailed)
        _ = await streams.write(outcome.standardError + failed.standardError, to: .error)
        return failed.exitCode
    }

    /// The outcome of a run that ended with `failure`: no standard output,
    /// `sashwire: <message>` on standard error and `ExitCode.failure`. The
    /// one place a `CLIFailure` becomes output.
    static func outcome(for failure: CLIFailure) -> CLIOutcome {
        self.failure(.failure, failure.message)
    }

    /// The outcome of a run that failed for a reason no `CLIFailure` names,
    /// such as a `sashwire launch` name that matches several apps: as
    /// `outcome(for:)`, with `message` (which may run to several lines)
    /// after the tool's name. Untrusted text in it must be fitted already.
    static func outcome(reporting message: String) -> CLIOutcome {
        failure(.failure, message)
    }

    /// A usage error: `message`, then the usage summary.
    private static func usageError(_ message: String) -> CLIOutcome {
        failure(.usage, message + "\n" + usageSummary)
    }

    /// An outcome with no standard output and one error line.
    private static func failure(_ code: ExitCode, _ message: String) -> CLIOutcome {
        CLIOutcome(
            exitCode: code,
            standardOutput: "",
            standardError: "\(toolName): \(message)\n"
        )
    }
}
