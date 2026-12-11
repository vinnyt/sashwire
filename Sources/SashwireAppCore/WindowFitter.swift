import SashwireCore

// What every share's `WindowFitter` uses: Accessibility, and the record
// of shared windows, which every share of a server must share.
struct FitDependencies: Sendable {
    let resizer: any WindowResizing
    let windows: FittedWindows
}

/// Fits a shared window to the pane it is shown in, through Accessibility
/// (`WindowResizing`), and puts it back once sharing stops.
///
/// Each fit reads the window's frame and gives it the one `PaneFit`
/// chooses: the pane's pixels, inside the part of its display windows go
/// in. The app keeps the window within its own minimum and maximum sizes,
/// so the frame it took is read back, and the window moved in again, its
/// size left as it is, when it no longer fits there. After a fit sets a
/// frame, `wakeup` wakes the share's tracker, so the capture follows the
/// window at once (`CaptureTracking`): a window held smaller or larger
/// than the pane is scaled to fit it and letterboxed, as one never
/// resized is. A window whose size can't be set, or one in full screen,
/// is never moved or resized.
///
/// Fits run one at a time, in order. One asked for while another runs
/// waits, and a newer one replaces it, so a burst of pane resizes ends in
/// at most two fits: the one running and the newest.
///
/// Only the first share of a window fits it: a share that starts while
/// another of the same window remains leaves the window as it is, and its
/// picture is scaled to fit its pane (`FittedWindows`).
///
/// `end()` ends fitting for good: after it the window gets no write but
/// one already under way. `restore()` ends fitting too and waits for a
/// fit running. Once the window's last share is restored, the window goes
/// back where and as large as it was before the first fit changed it,
/// even if it was moved by hand since. A window never changed is left
/// alone; one that has gone needs nothing.
actor WindowFitter {
    // Where this share stands among the window's shares (`FittedWindows`).
    private enum Role {
        // Not counted yet: no fit was asked for.
        case unjoined

        // The first share of the window, which fits it.
        case fitting

        // A later share, which leaves the window as the first made it.
        case showing

        // Counted out, once restored.
        case left
    }

    private let target: FocusTarget
    private let display: DisplayInfo
    private let wakeup: TrackerWakeup
    private let resizer: any WindowResizing
    private let windows: FittedWindows

    private var role = Role.unjoined

    // The pane the next fit is for, once the one running returns.
    private var waiting: PixelSize?

    // The task running fits while any wait; nil when none does.
    private var running: Task<Void, Never>?

    // Set once the window turned out to be of a fixed size.
    private var isFixed = false

    // Set by `restore()`: no fit starts after.
    private var isStopped = false

    /// A fitter of `target`'s window on `display`, that wakes the share's
    /// tracker through `wakeup`, using what every share's fitter uses.
    init(
        target: FocusTarget, display: DisplayInfo, wakeup: TrackerWakeup,
        using dependencies: FitDependencies
    ) {
        self.target = target
        self.display = display
        self.wakeup = wakeup
        resizer = dependencies.resizer
        windows = dependencies.windows
    }

    /// Fits the window to `pane` once the fit running, if any, returns, if
    /// this share is the first of the window; the first call counts the
    /// share in. Returns at once.
    func fit(to pane: PixelSize) {
        guard !isStopped else {
            return
        }

        if role == .unjoined {
            role = windows.join(target.windowID) ? .fitting : .showing
        }
        guard role == .fitting, !isFixed else {
            return
        }

        waiting = pane
        guard running == nil else {
            return
        }

        running = Task { await fitWaiting() }
    }

    /// Ends fitting for good: no fit starts after, and a waiting one is
    /// dropped. Returns at once.
    func end() {
        isStopped = true
        waiting = nil
    }

    /// Ends fitting, waits for the fit running, then counts the share out
    /// and, if it was the window's last, puts the window back as it was
    /// before the first fit changed it.
    func restore() async {
        end()
        await running?.value
        guard role == .fitting || role == .showing else {
            return
        }

        role = .left
        guard let original = windows.leave(target.windowID) else {
            return
        }

        _ = await resizer.setFrame(original, of: target)
    }

    // Fits the window to each pane that waits, the newest each time.
    private func fitWaiting() async {
        while let pane = waiting {
            waiting = nil
            await apply(pane)
        }
        running = nil
    }

    // Gives the window the frame that fits `pane`, then moves it in again
    // if the frame the app let it take doesn't fit on the display. Once
    // fitting has ended, a read that answers changes nothing, and a window
    // given a frame isn't moved in. A window in full screen counts as one
    // of a fixed size. One whose sizing Accessibility couldn't tell is left
    // until the next fit asks again.
    private func apply(_ pane: PixelSize) async {
        guard !isFixed, let read = await resizer.frame(of: target), !isStopped else {
            return
        }

        if read.isFullScreen || read.sizing == .fixed {
            isFixed = true
            return
        }

        guard read.sizing == .resizable,
            let wanted = PaneFit.frame(for: pane, window: read.frame, on: display),
            wanted != read.frame
        else {
            return
        }

        windows.keep(read.frame, asOriginalOf: target.windowID)
        let write = await resizer.setFrame(wanted, of: target)
        if !isStopped, case .frame(let taken) = write,
            let placed = PaneFit.placed(taken, on: display), placed != taken
        {
            _ = await resizer.setOrigin(placed.origin, of: target)
        }
        wakeup.signal()
    }
}
