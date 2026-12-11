import SashwireCore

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
/// `end()` ends fitting for good: after it the window gets no write but
/// one already under way. `restore()` ends fitting too, waits for a fit
/// running, then puts the window back where and as large as it was
/// before the first fit changed it, even if it was moved by hand since. A
/// window never changed is left alone; one that has gone needs nothing.
actor WindowFitter {
    private let target: FocusTarget
    private let display: DisplayInfo
    private let resizer: any WindowResizing
    private let wakeup: TrackerWakeup

    // The window's frame before the first fit changed it; nil until then,
    // and once put back.
    private var original: Rect?

    // The pane the next fit is for, once the one running returns.
    private var waiting: PixelSize?

    // The task running fits while any wait; nil when none does.
    private var running: Task<Void, Never>?

    // Set once the window turned out to be of a fixed size.
    private var isFixed = false

    // Set by `restore()`: no fit starts after.
    private var isStopped = false

    /// A fitter of `target`'s window on `display` through `resizer`, that
    /// wakes the share's tracker through `wakeup`.
    init(
        target: FocusTarget, display: DisplayInfo, resizer: any WindowResizing,
        wakeup: TrackerWakeup
    ) {
        self.target = target
        self.display = display
        self.resizer = resizer
        self.wakeup = wakeup
    }

    /// Fits the window to `pane` once the fit running, if any, returns.
    /// Returns at once.
    func fit(to pane: PixelSize) {
        guard !isFixed, !isStopped else {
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

    /// Ends fitting, waits for the fit running, then puts the window back
    /// as it was before the first fit changed it.
    func restore() async {
        end()
        await running?.value
        guard let original else {
            return
        }

        self.original = nil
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
    // given a frame isn't moved in. A window
    // in full screen counts as one of a fixed size. One whose sizing
    // Accessibility couldn't tell is left until the next fit asks again.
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

        original = original ?? read.frame
        let write = await resizer.setFrame(wanted, of: target)
        if !isStopped, case .frame(let taken) = write,
            let placed = PaneFit.placed(taken, on: display), placed != taken
        {
            _ = await resizer.setOrigin(placed.origin, of: target)
        }
        wakeup.signal()
    }
}
