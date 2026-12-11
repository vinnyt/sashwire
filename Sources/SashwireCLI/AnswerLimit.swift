import SashwireCore

/// The longest `sashwire` waits for each answer from Sashwire.app until it
/// takes over the terminal: the app's hello as the connection is checked,
/// the window list `sashwire list` prints and `sashwire show` finds its
/// window in, and `sashwire launch`'s installed apps and launch. Once it
/// has the terminal, no answer from the app is limited.
///
///     request ── answered in time ─────────────────────> the answer
///        └─ `duration` passes -> close the link -> `.noAnswer`
///
/// The app limits its own waits: its slowest answer, a launch, takes at
/// most about 20 s, 10 s for the app to open and 10 s for its first window
/// (`LaunchRunner` in SashwireAppCore). `duration` is a little above that,
/// so only an app that is stuck runs it out.
///
/// A socket read doesn't end when its task is cancelled; closing the link
/// ends it. So once the time is up the link is closed, and the request
/// ends as `.noAnswer` however its read then ends. Signals are left alone
/// meanwhile, so Ctrl-C ends the command as it always has.
struct AnswerLimit: Sendable {
    /// How long each answer may take.
    static let duration: Duration = .seconds(30)

    private let timer: any Sleeper

    /// A limit timed by `timer`.
    init(timer: any Sleeper) {
        self.timer = timer
    }

    /// What `request`, asked over `link`, gives, if it ends within
    /// `duration`. Otherwise `link` is closed, which ends the request, and
    /// this throws `.noAnswer`; so it does when the time runs out just as
    /// the answer comes.
    func answer<Value>(
        from link: AppLink, _ request: () async throws(CLIFailure) -> Value
    ) async throws(CLIFailure) -> Value {
        let expiry = closing(link)
        let answer: Result<Value, CLIFailure>
        do throws(CLIFailure) {
            answer = .success(try await request())
        } catch {
            answer = .failure(error)
        }

        expiry.cancel()
        let expired = await expiry.value
        guard !expired else {
            throw .noAnswer
        }

        return try answer.get()
    }

    // A task that closes `link` once `duration` has passed, giving whether
    // it did. A sleep that throws, as when the answer came first and the
    // task was cancelled, closes nothing.
    private func closing(_ link: AppLink) -> Task<Bool, Never> {
        let timer = timer
        return Task {
            do {
                try await timer.sleep(for: Self.duration)
            } catch {
                return false
            }

            await link.close()
            return true
        }
    }
}
