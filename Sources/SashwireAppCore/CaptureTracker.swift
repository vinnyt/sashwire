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
    /// release (`TrackerWakeup.signalPress()`): about 30, 100 and 250 ms
    /// after it, by when a menu it opened, or a panel or sheet it opened
    /// or closed, has likely come or gone.
    static let followUps: [Duration] = [
        .milliseconds(30), .milliseconds(70), .milliseconds(150),
    ]

    private let windowID: UInt32
    private let reader: any WindowFrameReading
    private let sleeper: any PollSleeper

    /// A tracker of window `windowID` that reads it with `reader` and
    /// waits with `sleeper`.
    public init(windowID: UInt32, reader: any WindowFrameReading, sleeper: any PollSleeper) {
        self.windowID = windowID
        self.reader = reader
        self.sleeper = sleeper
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
    /// late. A press's wake (`TrackerWakeup.signalPress()`) brings reads
    /// `followUps` later instead, without dropping those still to come for
    /// a plain wake. While a read finds a menu of the app open
    /// (`OpenMenus`), the next comes `menuInterval` later, and while one
    /// stays open from one read to the next, the panel or sheet isn't
    /// asked for again: it is as the last read found it, since the app is
    /// tracking its menu. A new configuration goes to `apply`; a closed
    /// window ends `sink` with `.windowClosed`, one on another display
    /// with `.leftDisplay`, and a read or a wait that fails with
    /// `.failed`. Cancelling, even during a read or an apply, returns
    /// without applying anything more or ending `sink`: the session that
    /// cancelled stops capture itself.
    public func run(
        from config: CaptureConfig,
        pane: @escaping @Sendable () async -> PixelSize,
        panel: @escaping @Sendable () async -> PanelMatch? = { nil },
        apply: @escaping @Sendable (CaptureConfig) async -> Void,
        sink: FrameSink,
        wakes: TrackerWakeup = TrackerWakeup()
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
                sink.end(.windowClosed)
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

    // When the next reads are due: the last read, and the follow-ups of a
    // press still to come.
    private struct Pace {
        var last: Reading?
        var followUps: [Duration] = []

        // The wait before the next read: the next follow-up's, if any, at
        // most `menuInterval` while a menu is open.
        var wait: Duration {
            let isMenuOpen = last?.isMenuOpen ?? false
            let rate = isMenuOpen ? CaptureTracker.menuInterval : CaptureTracker.interval
            return followUps.first.map { min($0, rate) } ?? rate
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

        // A press that came as the wait passed: read now, and after it. A
        // plain wake's read leaves the follow-ups to come.
        if wakes.takePress() {
            pace.followUps = Self.followUps
        } else if wait == .slept {
            pace.followUps = Array(pace.followUps.dropFirst())
        }
        let reading: Reading
        do {
            reading = try await read(after: pace.last, reads)
        } catch {
            return Task.isCancelled ? .cancelled : .failed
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

    // Reads the window, then, unless a menu stays open since the `last`
    // read, the panel or sheet shown with it.
    private func read(after last: Reading?, _ reads: Reads) async throws(CatalogError)
        -> Reading
    {
        let snapshot = try await reader.snapshot(windowID: windowID)
        let reading = Reading(snapshot: snapshot, panel: last?.panel)
        if let last, last.isMenuOpen, reading.isMenuOpen {
            return reading
        }

        // None, and no read, once the window is gone.
        let shown = snapshot == nil ? nil : await reads.panel()
        return Reading(snapshot: snapshot, panel: shown)
    }

    // Waits until a read is due. A press's wake starts the follow-ups
    // instead: the first read comes the first of them later.
    private func waitForRead(_ pace: inout Pace, _ wakes: TrackerWakeup) async -> Wait {
        while true {
            let wait = await nextRead(after: pace.wait, wakes)
            guard wait == .woken, wakes.takePress() else {
                return wait
            }
            pace.followUps = Self.followUps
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
