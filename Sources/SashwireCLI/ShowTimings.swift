import Foundation

/// Durations of one kind over a period: how many, their sum and the
/// longest.
public struct DurationStats: Equatable, Sendable {
    /// How many durations were added.
    public private(set) var samples = 0

    /// Their sum.
    public private(set) var total = Duration.zero

    /// The longest; zero when none was added.
    public private(set) var max = Duration.zero

    /// The shortest; zero when none was added.
    public private(set) var min = Duration.zero

    /// None yet.
    public init() {}

    /// Whether none was added.
    public var isEmpty: Bool {
        samples == 0
    }

    /// The average; zero when none was added.
    public var mean: Duration {
        isEmpty ? .zero : total / samples
    }

    /// Adds `duration`.
    public mutating func add(_ duration: Duration) {
        min = isEmpty ? duration : Swift.min(min, duration)
        samples += 1
        total += duration
        max = Swift.max(max, duration)
    }
}

/// What a session's pane did over one period, for the timing log. Numbers
/// only: never keys, titles or pixels.
///
/// Its `line` is kept on disk, so it holds times but no count of inputs,
/// key presses or round trips: those would show how many keys were typed,
/// such as a password's length. The stats keep their counts only for
/// their averages.
public struct TimingSummary: Equatable, Sendable {
    // Bytes in a megabyte, as the line counts them.
    private static let bytesPerMegabyte = 1_000_000.0

    // Attoseconds in a second and in a millisecond.
    private static let attosecondsPerSecond = 1e18
    private static let attosecondsPerMillisecond = 1e15

    // Milliseconds in a second.
    private static let millisecondsPerSecond = 1000.0

    /// How long the period lasted.
    public let period: Duration

    /// Frames drawn.
    public let framesDrawn: Int

    /// Frames this command skipped: replaced by a newer one before it drew
    /// them.
    public let skippedHere: Int

    /// Frames the app numbered but never sent.
    public let skippedByApp: Int

    /// The last frame drawn's width, in pixels; nil when none was.
    public let lastWidth: Int?

    /// The last frame drawn's height, in pixels; nil when none was.
    public let lastHeight: Int?

    /// Bytes written to draw frames.
    public let bytesSent: Int

    /// Encoding each frame drawn: converting, compressing and wrapping it.
    public let encode: DurationStats

    /// Writing each frame drawn to the terminal.
    public let write: DurationStats

    /// How long frames waited in the inbox before the session took them.
    public let frameWait: DurationStats

    /// How long input from the terminal (keys, mouse and focus reports)
    /// waited in the inbox before the session took it.
    public let inputWait: DurationStats

    /// From a key press reaching Sashwire to the end of the write of the
    /// first frame that arrived after the key went to the app: how long
    /// typing takes to show.
    public let keyToPicture: DurationStats

    /// From a status question written to the terminal to its answer read:
    /// the way to the terminal and back, including any time the SSH
    /// client holds what the terminal sends.
    public let roundTrip: DurationStats

    /// How far apart the answers to a pair of status questions were
    /// read; zero when one read held both.
    public let pairGaps: DurationStats

    /// The summary as one line, for example:
    ///
    ///     5.0 s: frames drawn 2, skipped here 4, skipped by app 12,
    ///     last 1512×980 px, sent 18.4 MB; encode avg 41 ms, max 42 ms;
    ///     write avg 130 ms, max 160 ms; input wait avg 95 ms, max 95 ms;
    ///     key to picture avg 130 ms, max 130 ms;
    ///     terminal round trips min 20 ms, avg 24 ms, max 31 ms;
    ///     answer pair gaps min 9 ms, max 21 ms
    ///
    /// (on one line). Parts with nothing to report are left out.
    public var line: String {
        var line =
            "\(Self.seconds(period)) s: frames drawn \(framesDrawn), skipped here \(skippedHere), "
            + "skipped by app \(skippedByApp)"
        if let lastWidth, let lastHeight {
            line += ", last \(lastWidth)×\(lastHeight) px"
        }
        line += ", sent \(String(format: "%.1f", Double(bytesSent) / Self.bytesPerMegabyte)) MB"

        if framesDrawn > 0 {
            line += "; encode \(Self.spread(encode)); write \(Self.spread(write))"
        }
        if !frameWait.isEmpty {
            line += "; frame wait \(Self.spread(frameWait))"
        }
        if !inputWait.isEmpty {
            line += "; input wait \(Self.spread(inputWait))"
        }
        if !keyToPicture.isEmpty {
            line += "; key to picture \(Self.spread(keyToPicture))"
        }
        if !roundTrip.isEmpty {
            line +=
                "; terminal round trips min \(Self.milliseconds(roundTrip.min)) ms, "
                + Self.spread(roundTrip)
        }
        if !pairGaps.isEmpty {
            line +=
                "; answer pair gaps min \(Self.milliseconds(pairGaps.min)) ms, "
                + "max \(Self.milliseconds(pairGaps.max)) ms"
        }
        return line
    }

    // `stats`' average and longest, as `avg 41 ms, max 42 ms`.
    private static func spread(_ stats: DurationStats) -> String {
        "avg \(milliseconds(stats.mean)) ms, max \(milliseconds(stats.max)) ms"
    }

    // `duration` in seconds to one decimal place, as `5.0`.
    private static func seconds(_ duration: Duration) -> String {
        let (seconds, attoseconds) = duration.components
        return String(format: "%.1f", Double(seconds) + Double(attoseconds) / attosecondsPerSecond)
    }

    // `duration` in whole milliseconds, rounded to nearest.
    private static func milliseconds(_ duration: Duration) -> Int {
        let (seconds, attoseconds) = duration.components
        let value =
            Double(seconds) * millisecondsPerSecond + Double(attoseconds)
            / attosecondsPerMillisecond
        return Int(value.rounded())
    }
}

/// Adds up a session's frames and waits over periods of `interval`, and
/// says when a period's summary is due for the timing log.
///
///     loop: taken(event) -> frameDrawn(…) for each frame written
///           -> dueSummary(now) -> log it, if any
///     key press sent to the app: keySent(read, sent)
///     end:  frameDrawn(…) for each frame written -> finalSummary(now)
///           -> log it, if any
///
/// A key press is answered by the first frame that reached the inbox after
/// the key went to the app; its time runs from the key's read to the end
/// of that frame's write:
///
///     key read ── key sent ── frame arrives ── frame written
///        |<───────────── key to picture ─────────────>|
///
/// Each key counts on its own, so several typed before one picture are
/// several samples. A key with no frame arriving within `keyWindow`
/// changed nothing on screen, most likely, and is dropped, so a later,
/// unrelated change isn't taken for its answer. The window is on the
/// frame's arrival, not its write, so a slow write counts in full.
struct ShowTimings {
    /// How long a period lasts at least.
    static let interval: Duration = .seconds(5)

    /// How long after a key goes to the app its picture must arrive, or the
    /// key is dropped.
    static let keyWindow: Duration = .seconds(1)

    /// Most keys that wait for a picture; the oldest are dropped first.
    /// Far more than are typed in `keyWindow`.
    static let maxWaitingKeys = 64

    // A key press sent to the app and not yet answered: when its bytes
    // reached the inbox, and when it went to the app.
    private struct WaitingKey {
        let readAt: Duration
        let sentAt: Duration
    }

    // What the current period added up.
    private struct Period {
        var framesDrawn = 0
        var lastWidth: Int?
        var lastHeight: Int?
        var bytesSent = 0
        var encode = DurationStats()
        var write = DurationStats()
        var frameWait = DurationStats()
        var inputWait = DurationStats()
        var keyToPicture = DurationStats()
        var roundTrip = DurationStats()
        var pairGaps = DurationStats()
    }

    // Keys not yet answered by a frame, oldest first. They can outlive a
    // period.
    private var waitingKeys: [WaitingKey] = []

    // The stopwatch's reading when the current period started.
    private var start: Duration

    // The inbox's counts when the current period started.
    private var baseline = InboxCounts(replaced: 0, skippedByApp: 0)

    private var period = Period()

    /// Timings whose first period starts at `start`, a stopwatch reading.
    init(start: Duration) {
        self.start = start
    }

    /// Adds the round trip of a status question to the terminal.
    mutating func roundTrip(_ duration: Duration) {
        period.roundTrip.add(duration)
    }

    /// Adds how far apart a pair's answers were read.
    mutating func pairGap(_ gap: Duration) {
        period.pairGaps.add(gap)
    }

    /// Notes a key press read at `readAt` and sent to the app at `sentAt`.
    mutating func keySent(readAt: Duration, sentAt: Duration) {
        waitingKeys.append(WaitingKey(readAt: readAt, sentAt: sentAt))
        if waitingKeys.count > Self.maxWaitingKeys {
            waitingKeys.removeFirst()
        }
    }

    /// Adds `frame`, written to the terminal, and the keys it answers.
    mutating func frameDrawn(_ frame: FrameRecord) {
        period.framesDrawn += 1
        period.lastWidth = frame.width
        period.lastHeight = frame.height
        period.bytesSent += frame.bytes
        period.encode.add(frame.encode)
        period.write.add(frame.write)

        // Keys sent after the frame arrived wait for a later one.
        var stillWaiting: [WaitingKey] = []
        for key in waitingKeys {
            guard key.sentAt < frame.arrivedAt else {
                stillWaiting.append(key)
                continue
            }

            if frame.arrivedAt - key.sentAt <= Self.keyWindow {
                period.keyToPicture.add(frame.writtenAt - key.readAt)
            }
        }
        waitingKeys = stillWaiting
    }

    /// Adds how long `timed` waited, when it is a frame or input from the
    /// terminal.
    mutating func taken(_ timed: TimedEvent) {
        switch timed.event {
        case .frame:
            period.frameWait.add(timed.waited)
        case .input:
            period.inputWait.add(timed.waited)
        default:
            break
        }
    }

    /// The current period's summary once it has lasted `interval`, if
    /// anything happened in it; then a new period starts at `now`, with
    /// `counts` as its baseline. Before `interval`, nil, and nothing
    /// changes.
    mutating func dueSummary(at now: Duration, counts: InboxCounts) -> TimingSummary? {
        guard now - start >= Self.interval else {
            return nil
        }

        let summary = finalSummary(at: now, counts: counts)
        start = now
        baseline = counts
        period = Period()
        return summary
    }

    /// The current period's summary at `now`, however long it lasted; nil
    /// when nothing happened in it.
    func finalSummary(at now: Duration, counts: InboxCounts) -> TimingSummary? {
        let skippedHere = counts.replaced - baseline.replaced
        let skippedByApp = counts.skippedByApp - baseline.skippedByApp
        let happened =
            period.framesDrawn > 0 || !period.frameWait.isEmpty || !period.inputWait.isEmpty
            || !period.roundTrip.isEmpty || !period.pairGaps.isEmpty || skippedHere != 0
            || skippedByApp != 0
        guard happened else {
            return nil
        }

        return TimingSummary(
            period: now - start,
            framesDrawn: period.framesDrawn,
            skippedHere: skippedHere,
            skippedByApp: skippedByApp,
            lastWidth: period.lastWidth,
            lastHeight: period.lastHeight,
            bytesSent: period.bytesSent,
            encode: period.encode,
            write: period.write,
            frameWait: period.frameWait,
            inputWait: period.inputWait,
            keyToPicture: period.keyToPicture,
            roundTrip: period.roundTrip,
            pairGaps: period.pairGaps
        )
    }
}
