import SashwireAppCore

/// An `AboutWindowShowing` that records every page it shows and every
/// time it is brought forward. A test acts as the person would with
/// `send(_:)`.
@MainActor
public final class FakeAboutWindow: AboutWindowShowing {
    /// Every page `present` was given, in order.
    public private(set) var presented: [AboutPage] = []

    /// How many times `bringForward()` was called.
    public private(set) var forwardCount = 0

    // Where events go: the handler given to the last `present`.
    private var events: (@MainActor (AboutWindowEvent) -> Void)?

    /// A window that hasn't shown anything yet.
    public init() {}

    /// Records the page, and keeps `events` for `send(_:)`.
    public func present(
        _ page: AboutPage, events: @escaping @MainActor (AboutWindowEvent) -> Void
    ) {
        presented.append(page)
        self.events = events
    }

    /// Counts the call.
    public func bringForward() {
        forwardCount += 1
    }

    /// Sends `event` as the person would: a chosen link, or closing the
    /// window. Does nothing before the first `present`.
    public func send(_ event: AboutWindowEvent) {
        events?(event)
    }
}

/// Builds the About window when asked: always the same `FakeAboutWindow`,
/// counting each time it was asked.
@MainActor
public final class FakeAboutWindowMaker {
    /// The window every `make()` returns.
    public let window = FakeAboutWindow()

    /// How many times `make()` was called.
    public private(set) var made = 0

    /// A maker that hasn't built anything yet.
    public init() {}

    /// Counts the call and returns `window`.
    public func make() -> any AboutWindowShowing {
        made += 1
        return window
    }
}
