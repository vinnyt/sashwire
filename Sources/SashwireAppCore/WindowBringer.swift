import SashwireCore

// What every share's `WindowBringer` uses: Accessibility's reads of why a
// window isn't on screen and its writes that bring it here, where a
// window is now, the record of brought windows, which every share of a
// server must share, how to wait, and the log.
struct BringDependencies: Sendable {
    let places: any PlaceReading
    let bringing: any WindowBringing
    let reader: any WindowFrameReading
    let windows: BroughtWindows
    let sleeper: any PollSleeper
    let log: any SessionLog
}

// A window to share, on the Mac's screen: where it is, and what bringing
// it there changed.
struct Brought: Sendable {
    let snapshot: WindowSnapshot
    let change: BroughtChange
}

// Brings a window that isn't on the Mac's screen there before it is
// shared, and sends it back once its last share ends (`BroughtWindows`).
//
// A window in the Dock is taken out of it. A hidden app's window has its
// app unhidden, then is taken out of the Dock if it is minimised there.
// The bringer then waits for the window on screen: it reads where the
// window is, then again every `onScreenWait`, up to `onScreenTries` more
// times, so a window gets 2 s to come. A window on screen is read once,
// and nothing changes.
//
// Sending back undoes the change the other way round: the window goes
// back to the Dock first, then its app is hidden. It runs in a task of
// its own, which a cancelled caller doesn't cancel, and tries up to
// `sendBackTries` times, `sendBackWait` apart, each time only what no
// share stands in the way of. A bring that is refused sends back what it
// changed the same way first.
struct WindowBringer: Sendable {
    // How many more times the wait reads where a window brought here is,
    // and how long it waits before each: 2 s in all.
    static let onScreenTries = 20
    static let onScreenWait: Duration = .milliseconds(100)

    // How many times sending back tries, and how long it waits between
    // tries: as many, as far apart, as putting a fitted window back
    // (`WindowFitter.restoreTries`).
    static let sendBackTries = 3
    static let sendBackWait: Duration = .milliseconds(200)

    private let places: any PlaceReading
    private let bringing: any WindowBringing
    private let reader: any WindowFrameReading
    private let windows: BroughtWindows
    private let sleeper: any PollSleeper
    private let log: any SessionLog

    // A bringer that uses what every share's bringer uses.
    init(using dependencies: BringDependencies) {
        places = dependencies.places
        bringing = dependencies.bringing
        reader = dependencies.reader
        windows = dependencies.windows
        sleeper = dependencies.sleeper
        log = dependencies.log
    }

    // Brings `window` onto the Mac's screen, as its place says, waits for
    // it there, and counts its share in. Returns where it is and what was
    // changed. A refusal sends back what was changed first, and counts no
    // share.
    func bring(_ window: CatalogWindow) async throws(Refusal) -> Brought {
        let target = FocusTarget(pid: window.appPID, windowID: window.id)
        let change = try await act(on: window, target: target)
        let snapshot: WindowSnapshot
        do throws(Refusal) {
            snapshot = try await onScreen(window)
        } catch {
            await giveBack(change, of: target)
            throw error
        }

        windows.join(target, change: change)
        return Brought(snapshot: snapshot, change: change)
    }

    // Counts a share of `target`'s window gone, and sends back what the
    // window's last share, or its app's, leaves to send back. Logs when
    // every try fails; then forgets it either way, unless a share started
    // meanwhile, whose leave sends it back later.
    func leave(_ target: FocusTarget) async {
        let change = windows.leave(target)
        guard !change.isEmpty else {
            return
        }

        // In a task of its own, as `WindowFitter.restore` does, so the waits
        // between tries hold for a share that stops itself, and for a bring
        // whose wait was cancelled.
        let isBack = await Task { await sendBack(change, of: target) }.value
        if !isBack {
            log.record(.windowNotSentBack(windowID: target.windowID))
        }
        windows.forget(change, of: target)
    }

    // Takes `window` out of the Dock, or unhides its app and then takes it
    // out of the Dock if it is minimised, as its place says, and returns
    // what was changed. A step that fails is refused once the steps before
    // it are sent back. A window on another Space isn't brought here: it
    // is refused as not on screen, and nothing changes.
    private func act(on window: CatalogWindow, target: FocusTarget) async throws(Refusal)
        -> BroughtChange
    {
        switch window.place {
        case nil:
            return []
        case .dock:
            return try await unminimise(target, after: [])
        case .hiddenApp:
            guard await bringing.unhide(pid: target.pid) == .succeeded else {
                throw Refusal(reply: SessionReplies.notBroughtHere)
            }
            guard await places.minimisedState(of: target) == .minimised else {
                return .unhidApp
            }
            return try await unminimise(target, after: .unhidApp)
        case .otherSpace:
            throw Refusal(reply: SessionReplies.noSuchWindow(target.windowID))
        }
    }

    // Takes `target`'s window out of the Dock, after the steps that made
    // `done`, and returns both. When it fails, sends `done` back, then
    // refuses.
    private func unminimise(_ target: FocusTarget, after done: BroughtChange) async throws(Refusal)
        -> BroughtChange
    {
        guard await bringing.unminimise(target) == .succeeded else {
            await giveBack(done, of: target)
            throw Refusal(reply: SessionReplies.notBroughtHere)
        }
        return done.union(.unminimised)
    }

    // Where `window` is once it is on screen. One on screen is read once;
    // one brought here is read again every `onScreenWait`, up to
    // `onScreenTries` more times. A window on screen that isn't found is
    // refused as no such window; one brought here that doesn't come, or
    // whose wait is cut short, as not brought here.
    private func onScreen(_ window: CatalogWindow) async throws(Refusal) -> WindowSnapshot {
        let tries = window.isOnScreen ? 0 : Self.onScreenTries
        for attempt in 0...tries {
            if attempt > 0 {
                do {
                    try await sleeper.sleep(for: Self.onScreenWait)
                } catch {
                    throw Refusal(reply: SessionReplies.notBroughtHere)
                }
            }
            if let snapshot = try await read(window.id) {
                return snapshot
            }
        }

        guard !window.isOnScreen else {
            throw Refusal(reply: SessionReplies.noSuchWindow(window.id))
        }
        throw Refusal(reply: SessionReplies.notBroughtHere)
    }

    // Where window `windowID` is; nil when it isn't on screen. A read that
    // fails is refused.
    private func read(_ windowID: UInt32) async throws(Refusal) -> WindowSnapshot? {
        do throws(CatalogError) {
            return try await reader.snapshot(windowID: windowID)
        } catch {
            throw Refusal(reply: SessionReplies.placing(error))
        }
    }

    // Sends back what a refused bring changed, as a share that joined and
    // left at once: a share of the window, or of its app, that started
    // meanwhile stands in the way, keeps the change, and sends it back
    // when it ends. No share stays counted.
    private func giveBack(_ change: BroughtChange, of target: FocusTarget) async {
        guard !change.isEmpty else {
            return
        }

        windows.join(target, change: change)
        await leave(target)
    }

    // Sends `change` of `target`'s window back: up to `sendBackTries`
    // times, `sendBackWait` apart, each time only what no share stands in
    // the way of now. True once nothing is left to send back.
    private func sendBack(_ change: BroughtChange, of target: FocusTarget) async -> Bool {
        var left = change
        for attempt in 1...Self.sendBackTries {
            if attempt > 1 {
                try? await sleeper.sleep(for: Self.sendBackWait)
            }
            left = windows.sendable(left, of: target)
            if !left.isEmpty {
                left = await sendBackOnce(left, of: target)
            }
            if left.isEmpty {
                return true
            }
        }
        return false
    }

    // One try at sending `change` back: the window to the Dock, then its
    // app hidden. A window that won't go back to the Dock doesn't keep its
    // app showing. Returns what failed.
    private func sendBackOnce(_ change: BroughtChange, of target: FocusTarget) async
        -> BroughtChange
    {
        var failed = change
        if change.contains(.unminimised), await bringing.minimise(target) == .succeeded {
            failed.remove(.unminimised)
        }
        if change.contains(.unhidApp), await bringing.hide(pid: target.pid) == .succeeded {
            failed.remove(.unhidApp)
        }
        return failed
    }
}
