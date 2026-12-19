import SashwireCore

/// Follows a shared window while it is captured: a display capture
/// filtered to an app doesn't stop when the window closes or moves.
public struct CaptureTracker: Sendable {
    /// How often the window is read.
    public static let interval: Duration = .seconds(1)

    /// How often it is read while its app has a menu open, so a submenu,
    /// or the menu closing, is followed within a tenth of a second.
    static let menuInterval: Duration = .milliseconds(100)

    /// The waits before the reads that follow a posted button press or
    /// release (`ReadRequest`): about 30, 100 and 250 ms after it, by when
    /// a menu it opened, or a panel or sheet it opened or closed, has
    /// likely come or gone.
    static let followUps: [Duration] = [
        .milliseconds(30), .milliseconds(70), .milliseconds(150),
    ]

    /// The wait before the read that follows the one at once after a
    /// posted key up (`ReadRequest.keyUp`).
    static let keyFollowUp: Duration = .milliseconds(250)

    private let windowID: UInt32
    private let reader: any WindowFrameReading
    private let sleeper: any PollSleeper
    private let clock: any InputClock

    /// A tracker of window `windowID` that reads it with `reader`, waits
    /// with `sleeper` and tells the time by `clock`.
    public init(
        windowID: UInt32, reader: any WindowFrameReading, sleeper: any PollSleeper,
        clock: any InputClock
    ) {
        self.windowID = windowID
        self.reader = reader
        self.sleeper = sleeper
        self.clock = clock
    }

    /// Tracks the window, captured as `config`, until its capture ends or
    /// the task is cancelled. The tracker alone reconfigures the capture,
    /// so it always knows how the window is captured.
    ///
    /// Every `interval`, or at once when `wakes` is signalled (as after a
    /// resize), it reads the window with its app's windows, the panel or
    /// sheet shown with it (`panel`, read only while the window is there)
    /// and the pane, then acts on `CaptureTracking.action`: a panel or
    /// sheet joins the picture up to an `interval` late, and leaves it as
    /// late. A request (`ReadRequest`) brings reads sooner: a button's
    /// press or release reads `followUps` later instead, and a key's up at
    /// once and `keyFollowUp` later. A plain wake between follow-ups reads
    /// at once; the follow-ups still to come then run from that read.
    /// While a read finds a menu that counts open
    /// (`CaptureTracking.menus(at:with:)`), the next comes `menuInterval`
    /// later. The panel or sheet isn't asked for while a menu that counts
    /// shows, since the app is tracking its menu, nor by a press's
    /// follow-ups: it is as the last read found it, though it is asked for
    /// again once an `interval` passed on `clock` since it last was and
    /// since such reads began, so a menu kept open can't hide it, however
    /// often reads come. A new configuration goes to `apply`; a closed
    /// window ends `sink` with `.leftScreen` if `away` says it is off
    /// screen, else with `.windowClosed`, one on another display with
    /// `.leftDisplay`, and a wait that fails, or a read that fails other
    /// than right after one that found a menu open, with `.failed`: a read
    /// that fails then is tried again an `interval` later. Cancelling, even
    /// during a read or an apply, returns without applying anything more or
    /// ending `sink`: the session that cancelled stops capture itself.
    public func run(
        from config: CaptureConfig,
        pane: @escaping @Sendable () async -> PixelSize,
        panel: @escaping @Sendable () async -> PanelMatch? = { nil },
        apply: @escaping @Sendable (CaptureConfig) async -> Void,
        sink: FrameSink,
        wakes: TrackerWakeup = TrackerWakeup(),
        away: @escaping @Sendable () async -> Bool = { false }
    ) async {
        let reads = Reads(pane: pane, panel: panel)
        var current = config
        var pace = Pace()
        while true {
            switch await tick(current, &pace, reads: reads, wakes: wakes) {
            case .cancelled:
                return
            case .failed:
                sink.end(.failed)
                return
            case .act(.unchanged):
                continue
            case .act(.reconfigure(let next)):
                await apply(next)
                current = next
                guard !Task.isCancelled else {
                    return
                }
            case .act(.closed):
                // Gone from the reads: off screen (the Dock, a hidden app,
                // another Space) or closed.
                let isAway = await away()
                guard !Task.isCancelled else {
                    return
                }

                sink.end(isAway ? .leftScreen : .windowClosed)
                return
            case .act(.leftDisplay):
                sink.end(.leftDisplay)
                return
            }
        }
    }

    // How waiting for the next read ended.
    private enum Wait {
        // Time to read: the wait passed.
        case slept

        // Time to read: a wake came.
        case woken

        // The task was cancelled.
        case cancelled

        // The sleep failed.
        case failed
    }

    // What one tick found.
    private enum Tick {
        // The task was cancelled: return quietly.
        case cancelled

        // Waiting or reading failed.
        case failed

        // The window was read: act on this.
        case act(TrackingAction)
    }

    // What `run` reads besides the window.
    private struct Reads {
        let pane: @Sendable () async -> PixelSize
        let panel: @Sendable () async -> PanelMatch?
    }

    // What a read found: the window (nil: gone) and the panel or sheet
    // shown with it.
    private struct Reading {
        let snapshot: WindowSnapshot?
        let panel: PanelMatch?

        // Whether the app has a menu open that counts.
        var isMenuOpen: Bool {
            snapshot.map { !CaptureTracking.menus(at: $0, with: panel).isEmpty } ?? false
        }
    }

    // When the next reads are due, and what they ask: the last read, the
    // follow-ups still to come, and when the panel or sheet was last asked
    // for.
    private struct Pace {
        var last: Reading?
        var followUps: [Duration] = []

        // Whether `followUps` are a press's, whose reads don't ask for the
        // panel or sheet.
        var followsPress = false

        // When the panel or sheet was last asked for.
        var panelRead: ContinuousClock.Instant?

        // When the current run of reads that hold it began: quiet ones, or
        // ones finding a menu that counts open.
        var heldSince: ContinuousClock.Instant?

        // The wait before the next read: the next follow-up's, if any, at
        // most `menuInterval` while a menu is open.
        var wait: Duration {
            let isMenuOpen = last?.isMenuOpen ?? false
            let rate = isMenuOpen ? CaptureTracker.menuInterval : CaptureTracker.interval
            return followUps.first.map { min($0, rate) } ?? rate
        }

        // Takes `request`: a button's starts the follow-ups over; a key's
        // up adds one, unless some are still to come.
        mutating func take(_ request: ReadRequest) {
            switch request {
            case .press, .release:
                followUps = CaptureTracker.followUps
                followsPress = request == .press
            case .keyUp where followUps.isEmpty:
                followUps = [CaptureTracker.keyFollowUp]
                followsPress = false
            case .keyUp:
                break
            }
        }
    }

    // Waits for the next read, then reads (`read(after:_:)`) and the pane.
    // Cancellation is checked after the reads, so a session that stopped
    // capture meanwhile gets no apply and no end.
    private func tick(
        _ current: CaptureConfig, _ pace: inout Pace, reads: Reads, wakes: TrackerWakeup
    ) async -> Tick {
        let wait = await waitForRead(&pace, wakes)
        switch wait {
        case .slept, .woken:
            break
        case .cancelled:
            return .cancelled
        case .failed:
            return .failed
        }

        // A request that came as the wait passed: read now, and after it.
        // A plain wake's read leaves the follow-ups to come.
        let quiet: Bool
        if let request = wakes.takeRequest() {
            quiet = request == .press
            pace.take(request)
        } else {
            quiet = wait == .slept && pace.followsPress && !pace.followUps.isEmpty
            pace.followUps = wait == .slept ? Array(pace.followUps.dropFirst()) : pace.followUps
        }
        let reading: Reading
        do {
            reading = try await read(&pace, quiet: quiet, reads)
        } catch {
            guard !Task.isCancelled else {
                return .cancelled
            }

            // Once, right after a read that found a menu open: an
            // `interval` later, without the menu, it is tried again.
            guard pace.last?.isMenuOpen ?? false else {
                return .failed
            }
            pace.last = nil
            return .act(.unchanged)
        }

        pace.last = reading
        let paneSize = await reads.pane()
        guard !Task.isCancelled else {
            return .cancelled
        }

        return .act(
            CaptureTracking.action(
                current: current, snapshot: reading.snapshot, pane: paneSize,
                panel: reading.panel))
    }

    // Reads the window, then the panel or sheet shown with it, unless the
    // read is `quiet` (a press's follow-up) or finds a menu that counts
    // open, and less than an `interval` passed since it was asked for or
    // since such reads began, whichever is later. A read with none before
    // it (the first, or the one after a failure) always asks.
    private func read(_ pace: inout Pace, quiet: Bool, _ reads: Reads) async throws(CatalogError)
        -> Reading
    {
        let snapshot = try await reader.snapshot(windowID: windowID)
        let held = Reading(snapshot: snapshot, panel: pace.last?.panel)
        let now = clock.now()
        let since = quiet || held.isMenuOpen ? pace.heldSince ?? now : nil
        pace.heldSince = since
        if pace.last != nil, let since, now - max(since, pace.panelRead ?? since) < Self.interval {
            return held
        }

        // None, and no read, once the window is gone.
        pace.panelRead = now
        let shown = snapshot == nil ? nil : await reads.panel()
        return Reading(snapshot: snapshot, panel: shown)
    }

    // Waits until a read is due. A button's request starts the follow-ups
    // instead: the first read comes the first of them later. A key's up
    // reads at once, with a follow-up.
    private func waitForRead(_ pace: inout Pace, _ wakes: TrackerWakeup) async -> Wait {
        while true {
            let wait = await nextRead(after: pace.wait, wakes)
            guard wait == .woken, let request = wakes.takeRequest() else {
                return wait
            }

            pace.take(request)
            if request == .keyUp {
                return wait
            }
        }
    }

    // Waits `duration` or until `wakes` is signalled, whichever comes
    // first; the other wait is then cancelled. A signal taken as the sleep
    // ended is harmless: the read that follows sees what it signalled.
    private func nextRead(after duration: Duration, _ wakes: TrackerWakeup) async -> Wait {
        await withTaskGroup(of: Wait.self) { group in
            group.addTask { await sleep(for: duration) }
            group.addTask {
                await wakes.wait()
                return Task.isCancelled ? .cancelled : .woken
            }
            let first = await group.next() ?? .cancelled
            group.cancelAll()
            return first
        }
    }

    private func sleep(for duration: Duration) async -> Wait {
        do {
            try await sleeper.sleep(for: duration)
            return .slept
        } catch is CancellationError {
            return .cancelled
        } catch {
            return .failed
        }
    }
}
