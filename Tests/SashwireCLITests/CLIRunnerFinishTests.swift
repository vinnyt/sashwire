import SashwireTestSupport
import Testing

@testable import SashwireCLI

@Suite("CLI runner: printing the outcome")
struct CLIRunnerFinishTests {
    static let listed = CLIOutcome(
        exitCode: .success, standardOutput: "42\tSafari\tGitHub\n", standardError: "")

    static let refused = CLIOutcome(
        exitCode: .failure, standardOutput: "", standardError: "sashwire: Off\n")

    static let outputFailed = "sashwire: couldn't write the output.\n"

    @Test("the outcome is printed to its streams and its exit code kept")
    func printsOutcome() async {
        let streams = FakeStreams()

        let code = await CLIRunner.finish(Self.listed, to: streams)

        #expect(code == .success)
        #expect(streams.written == [.init(.output, "42\tSafari\tGitHub\n"), .init(.error, "")])
    }

    @Test(
        "output nobody reads, or a stream not ready for it, keeps the exit code",
        arguments: [OutputDelivery.readerGone, .notReady])
    func unreadOutputKeepsCode(delivery: OutputDelivery) async {
        let streams = FakeStreams(output: delivery)

        let code = await CLIRunner.finish(Self.listed, to: streams)

        #expect(code == .success)
        #expect(streams.written.last == .init(.error, ""))
    }

    @Test("output that fails to write fails the run and says so")
    func failedOutputFails() async {
        let streams = FakeStreams(output: .failed)

        let code = await CLIRunner.finish(Self.listed, to: streams)

        #expect(code == .failure)
        #expect(streams.written.last == .init(.error, Self.outputFailed))
    }

    @Test("the note follows the outcome's own error text")
    func noteFollowsError() async {
        let streams = FakeStreams(output: .failed)

        let code = await CLIRunner.finish(Self.refused, to: streams)

        #expect(code == .failure)
        #expect(streams.written.last == .init(.error, "sashwire: Off\n" + Self.outputFailed))
    }

    @Test(
        "an error text that can't be written changes nothing",
        arguments: [
            OutputDelivery.readerGone, .notReady, .failed,
        ])
    func errorStreamFailureIgnored(delivery: OutputDelivery) async {
        let streams = FakeStreams(error: delivery)

        #expect(await CLIRunner.finish(Self.listed, to: streams) == .success)
        #expect(await CLIRunner.finish(Self.refused, to: streams) == .failure)
    }
}
