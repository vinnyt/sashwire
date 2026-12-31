// Entry point for the `sashwire` command. Only wiring lives here; the
// behaviour is in SashwireCLI.CLIRunner, which is unit-tested.

import Foundation
import SashwireCLI

// The environment variable the CLI reads: where the SSH session comes
// from, a display label for Sashwire.app's menu. Debug builds also read
// the splits switch below.
private let sshConnectionVariable = "SSH_CONNECTION"

#if DEBUG
    // Dev builds only: release builds can't turn splits on.
    private let splitsVariable = "SASHWIRE_DEV_SPLITS"
    let splits = SplitsSwitch(devValue: ProcessInfo.processInfo.environment[splitsVariable])
#else
    let splits = SplitsSwitch.off
#endif

let environment = CLIEnvironment(
    transport: SocketTransport(),
    runner: ProcessRunner(),
    sleeper: ClockSleeper(),
    answerTimer: ClockSleeper(),
    questionTimer: ClockSleeper(),
    questionLead: RandomQuestionLead(),
    stopwatch: ContinuousStopwatch(),
    timingLog: OSLogTimingLog(),
    terminal: StandardTerminal(),
    sshConnection: ProcessInfo.processInfo.environment[sshConnectionVariable],
    resolvedExecutable: Bundle.main.executableURL?.resolvingSymlinksInPath().path,
    userID: getuid(),
    splits: splits
)
let arguments = Array(CommandLine.arguments.dropFirst())
let outcome = await CLIRunner.run(arguments, environment: environment)
// Never FileHandle.write: it aborts the process when the terminal is gone.
let exitCode = await CLIRunner.finish(outcome, to: ProcessStreams())
exit(exitCode.rawValue)
