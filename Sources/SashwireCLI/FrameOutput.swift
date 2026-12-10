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
///     start(frame) -> inbox holds frames -> write
///         written: record it                  \
///         failed:  post .linkFailed(.terminalLost) -> inbox lets frames out
///     ask(question) -> inbox holds frames -> after any write before it,
///         note its start, write it (failed: as above) -> lets frames out
///
/// Holding frames keeps the newest one in the inbox, replacing older ones,
/// instead of handing the loop a frame it can't draw yet. Every other
/// terminal write waits for `idle()` first, so its escapes never land in
/// the middle of a frame's. One caller at a time: the show's loop.
actor FrameOutput {
    private let terminal: any TerminalIO
    private let stopwatch: any Stopwatch

    // The last write started, if any. Set to nil by its own task as it
    // ends, unless a later write has started since.
    private var writing: Task<Void, Never>?

    // How many writes have started; tells a write whether it is the last.
    private var started = 0

    // Frames written since `takeWritten()` last ran, oldest first.
    private var written: [FrameRecord] = []

    // When the writes of questions since `takeAsked()` last ran began,
    // oldest first.
    private var asked: [Duration] = []

    // How many `idle()` calls are waiting for the writes under way.
    private var idleWaiters = 0

    /// Whether an `idle()` call waits for the writes under way. For
    /// tests.
    var hasIdleWaiter: Bool {
        idleWaiters > 0
    }

    /// Writes to `terminal`, timing the writes with `stopwatch`.
    init(terminal: any TerminalIO, stopwatch: any Stopwatch) {
        self.terminal = terminal
        self.stopwatch = stopwatch
    }

    /// Starts writing `bytes`, which draw `frame`, once the writes before
    /// it are done; encoding took from its `drawnAt` until now. Returns as
    /// soon as the write has started, with `inbox` holding frames until it
    /// ends.
    func start(_ bytes: Data, drawing frame: FrameDraw, holding inbox: ShowInbox) async {
        let encode = stopwatch.now() - frame.drawnAt
        await idle()
        let write = nextWrite()
        await inbox.holdFrames()
        let begun = stopwatch.now()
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

    /// Writes `question` to the terminal after any write under way, without
    /// waiting for either, with `inbox` holding frames until it is written.
    /// When its write begins goes to `takeAsked()`.
    func ask(_ question: Data, holding inbox: ShowInbox) async {
        let before = writing
        let write = nextWrite()
        await inbox.holdFrames()
        writing = Task {
            await before?.value
            self.asked.append(self.stopwatch.now())
            _ = await self.wrote(question, inbox)
            await self.end(write, inbox)
        }
    }

    /// When the writes of questions since the last call began, oldest
    /// first.
    func takeAsked() -> [Duration] {
        defer { asked = [] }
        return asked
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
    /// be.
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
