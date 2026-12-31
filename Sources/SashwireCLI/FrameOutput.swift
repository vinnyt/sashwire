import Foundation
import SashwireCore

/// A frame written to the terminal: its size in pixels, the bytes that drew
/// it, how long encoding and writing it took, and when it reached the
/// inbox and its write ended (stopwatch readings), which time keys to
/// their picture.
struct FrameRecord: Equatable, Sendable {
    let width: Int
    let height: Int
    let bytes: Int
    let encode: Duration
    let write: Duration
    let arrivedAt: Duration
    let writtenAt: Duration
}

/// A frame being drawn: its size in pixels, and when it reached the inbox
/// and its drawing began (stopwatch readings).
struct FrameDraw: Equatable, Sendable {
    let width: Int
    let height: Int
    let arrivedAt: Duration
    let drawnAt: Duration
}

/// Writes frames, and the status questions that time the terminal's round
/// trip, to the terminal one at a time, each in a task of its own, so the
/// show goes on handling input while they are written. Over SSH a big
/// frame can take a while to write, and a question asked right after it
/// waits for SSH to take the frame; keys typed meanwhile would otherwise
/// wait too.
///
///     start(frame) -> inbox holds frames -> after any write under way,
///         note its start -> write
///         written: record it                  \
///         failed:  post .linkFailed(.terminalLost) -> inbox lets frames out
///     askPair(question, lead) -> (lead) -> ask question 1
///         -> (pairSpacing after question 1's write began) -> ask question 2
///     ask(question) -> inbox holds frames -> after any write before it,
///         note its start, write it (failed: as above) -> lets frames out
///
/// Holding frames keeps the newest one in the inbox, replacing older ones,
/// instead of handing the loop a frame it can't draw yet. A pair's waits,
/// for its lead and between its questions, hold nothing: a frame then is
/// written at once, and one whose write begins between the questions
/// spoils the pair. Every other terminal write waits for `idle()` first,
/// so its escapes never land in the middle of a frame's. A pair still
/// waiting can ask once `idle()` returns, so a write no question may
/// follow, as the cleanup's device-attributes query, calls `stopAsking()`
/// first. Only the show's loop calls in, one call at a time; a pair's
/// own task asks its questions alongside.
actor FrameOutput {
    // When a question's write began, and how many frames' writes had
    // begun by then.
    private struct QuestionStart: Sendable {
        let startedAt: Duration
        let framesBegun: Int
    }

    private let terminal: any TerminalIO
    private let stopwatch: any Stopwatch
    private let timer: any Sleeper

    // The last write started, if any. Set to nil by its own task as it
    // ends, unless a later write has started since.
    private var writing: Task<Void, Never>?

    // How many writes have started; tells a write whether it is the last.
    private var started = 0

    // Frames written since `takeWritten()` last ran, oldest first.
    private var written: [FrameRecord] = []

    // The questions whose writes began since `takeAsked()` last ran,
    // oldest first.
    private var asked: [AskedQuestion] = []

    // How many frames' writes have begun; tells a pair whether one began
    // between its questions.
    private var framesBegun = 0

    // The last pair asked, while it may still wait for its lead or its
    // spacing.
    private var pair: Task<Void, Never>?

    // How many `idle()` calls are waiting for the writes under way.
    private var idleWaiters = 0

    /// Whether an `idle()` call waits for the writes under way. For
    /// tests.
    var hasIdleWaiter: Bool {
        idleWaiters > 0
    }

    /// Writes to `terminal`, timing the writes with `stopwatch` and a
    /// pair's waits with `timer`.
    init(terminal: any TerminalIO, stopwatch: any Stopwatch, timer: any Sleeper) {
        self.terminal = terminal
        self.stopwatch = stopwatch
        self.timer = timer
    }

    /// Starts writing `bytes`, which draw `frame`, once the writes before
    /// it are done; encoding took from its `drawnAt` until now. Returns as
    /// soon as the write has started, with `inbox` holding frames until it
    /// ends.
    func start(_ bytes: Data, drawing frame: FrameDraw, holding inbox: ShowInbox) async {
        let encode = stopwatch.now() - frame.drawnAt
        await inbox.holdFrames()
        await idle()

        // No `await` from here until `writing` is set, so a pair can't
        // queue a question in between.
        let write = nextWrite()
        let begun = stopwatch.now()
        framesBegun += 1
        writing = Task {
            if await self.wrote(bytes, inbox) {
                let writtenAt = self.stopwatch.now()
                self.written.append(
                    FrameRecord(
                        width: frame.width, height: frame.height, bytes: bytes.count,
                        encode: encode, write: writtenAt - begun, arrivedAt: frame.arrivedAt,
                        writtenAt: writtenAt))
            }
            await self.end(write, inbox)
        }
    }

    /// Asks `question` twice, without waiting for either: after `lead`,
    /// question 1, then `RoundTripProbe.pairSpacing` after its write
    /// began, question 2, each as `ask` says. With no lead, question 1 is
    /// queued before this returns. A pair still waiting is cancelled
    /// first. Each question, as its write begins, goes to `takeAsked()`.
    func askPair(_ question: Data, lead: Duration, holding inbox: ShowInbox) async {
        pair?.cancel()
        guard lead > .zero else {
            let first = await ask(question, after: nil, holding: inbox)
            pair = Task { await self.askSecond(question, after: first, inbox) }
            return
        }

        pair = Task {
            do {
                try await self.timer.sleep(for: lead)
            } catch {
                return
            }

            let first = await self.ask(question, after: nil, holding: inbox)
            await self.askSecond(question, after: first, inbox)
        }
    }

    /// Cancels the pair still waiting for its lead or its spacing, if
    /// any: it asks nothing more. A question already queued is still
    /// written. Returns the pair, for a test to wait for it to end; this
    /// doesn't wait, as the pair can wait behind a write that never ends.
    @discardableResult
    func stopAsking() -> Task<Void, Never>? {
        defer { pair = nil }
        pair?.cancel()
        return pair
    }

    /// The questions whose writes began since the last call, oldest
    /// first.
    func takeAsked() -> [AskedQuestion] {
        defer { asked = [] }
        return asked
    }

    // Queues `question` as question 2 of the pair whose question 1 is
    // `first`, once `pairSpacing` has passed since `first`'s write began.
    // Asks nothing if `first` wasn't queued or the pair is cancelled.
    private func askSecond(
        _ question: Data, after first: Task<QuestionStart, Never>?, _ inbox: ShowInbox
    ) async {
        guard let first else {
            return
        }

        let start = await first.value
        let wait = RoundTripProbe.pairSpacing - (stopwatch.now() - start.startedAt)
        if wait > .zero {
            do {
                try await timer.sleep(for: wait)
            } catch {
                return
            }
        }
        _ = await ask(question, after: start, holding: inbox)
    }

    // Writes `question` to the terminal after any write under way, without
    // waiting for either, with `inbox` holding frames until it is
    // written. As its write begins it is noted as question 1, or, after
    // `first`, as question 2: spoiled if a frame's write began since
    // `first`'s. Returns a task that ends then, giving when. Queues
    // nothing, returning nil, once the calling task is cancelled.
    private func ask(
        _ question: Data, after first: QuestionStart?, holding inbox: ShowInbox
    ) async -> Task<QuestionStart, Never>? {
        await inbox.holdFrames()
        guard !Task.isCancelled else {
            await inbox.releaseFrames()
            return nil
        }

        // No `await` from here until `writing` is set: the question is
        // queued behind the write under way, whoever started it.
        let before = writing
        let write = nextWrite()
        let begin = Task {
            await before?.value
            return self.began(after: first)
        }
        writing = Task {
            _ = await begin.value
            _ = await self.wrote(question, inbox)
            await self.end(write, inbox)
        }
        return begin
    }

    // Notes a question whose write begins now, as question 1, or as
    // question 2 after `first`, and returns when, with how many frames'
    // writes have begun.
    private func began(after first: QuestionStart?) -> QuestionStart {
        let start = QuestionStart(startedAt: stopwatch.now(), framesBegun: framesBegun)
        let part: PairPart
        if let first {
            part = first.framesBegun == framesBegun ? .second : .spoiledSecond
        } else {
            part = .first
        }
        asked.append(AskedQuestion(part: part, startedAt: start.startedAt))
        return start
    }

    // Numbers the write about to start.
    private func nextWrite() -> Int {
        started += 1
        return started
    }

    // Writes `bytes`; false when the terminal is gone, as when reading it
    // fails: then the session ends, and leaving it neither asks the
    // terminal for an answer nor waits for one.
    private func wrote(_ bytes: Data, _ inbox: ShowInbox) async -> Bool {
        do {
            try await terminal.write(bytes)
            return true
        } catch {
            await inbox.post(.linkFailed(.terminalLost))
            return false
        }
    }

    // Ends write number `write`: lets frames out from its hold, and marks
    // the output idle unless a later write has started.
    private func end(_ write: Int, _ inbox: ShowInbox) async {
        await inbox.releaseFrames()
        if started == write {
            writing = nil
        }
    }

    /// Returns once no frame or question is being written, or waits to
    /// be. Not for good: a pair still waiting can ask right after, unless
    /// `stopAsking()` came first.
    func idle() async {
        while let writing {
            idleWaiters += 1
            await writing.value
            idleWaiters -= 1
        }
    }

    /// The frames written since the last call, oldest first.
    func takeWritten() -> [FrameRecord] {
        defer { written = [] }
        return written
    }
}
