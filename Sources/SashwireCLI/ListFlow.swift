import SashwireCore

/// `sashwire list`: connects to Sashwire.app, asks for its windows and
/// prints them with `ListText`, one per line.
///
///     connect -> hello -> listRequest -> listReply -> print
///
/// The link is closed on every path once it is open. Every failure ends
/// the run through `CLIRunner.outcome(for:)`.
struct ListFlow {
    private let environment: CLIEnvironment

    /// A list run in `environment`.
    init(environment: CLIEnvironment) {
        self.environment = environment
    }

    /// The windows as text, or the failure that stopped the run.
    func run() async -> CLIOutcome {
        do throws(CLIFailure) {
            let apps = try await windows()
            return CLIOutcome(
                exitCode: .success,
                standardOutput: ListText.render(apps),
                standardError: ""
            )
        } catch {
            return CLIRunner.outcome(for: error)
        }
    }

    // The app's list of windows. The link is closed whatever happens.
    private func windows() async throws(CLIFailure) -> [AppEntry] {
        let link = AppLink(try await Connector(environment: environment).connect())
        let listed: Result<[AppEntry], CLIFailure>
        do throws(CLIFailure) {
            listed = .success(try await Self.list(over: link))
        } catch {
            listed = .failure(error)
        }

        await link.close()
        return try listed.get()
    }

    // Shakes hands, then asks for the list.
    private static func list(over link: AppLink) async throws(CLIFailure) -> [AppEntry] {
        try await link.handshake()
        return try await link.windows()
    }
}
