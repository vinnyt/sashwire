import Foundation

/// How the setup window moves from one page to the next. The window's
/// height and the cards' places follow the same movement at the same time,
/// so the cards never slip against the window's edge.
public enum SetupMotion {
    /// How long a page change takes, in seconds.
    public static let duration = 0.6

    // How firmly the movement is pulled to its end; more is quicker.
    private static let pull = 8.0

    /// How much of a movement that takes `duration` seconds is done
    /// `elapsed` seconds in, from 0 to 1. It sets off gently and settles
    /// slowly, as a spring does that is damped just enough not to swing.
    public static func progress(after elapsed: Double, of duration: Double) -> Double {
        guard elapsed < duration else {
            return 1
        }

        guard elapsed > 0 else {
            return 0
        }

        // The spring never quite arrives; dividing makes it end at 1.
        return spring(elapsed / duration) / spring(1)
    }

    private static func spring(_ time: Double) -> Double {
        1 - (1 + pull * time) * exp(-pull * time)
    }
}

/// How a part of a page comes or goes while the setup window moves on to
/// another page.
public enum SetupFade: Equatable, Sendable {
    /// The old form of a part that is on both pages.
    case turningFrom

    /// Its new form. The two always add up to one whole part, so a card
    /// that changes in place doesn't blink.
    case turningInto

    /// A part only the old page has: it makes room at once.
    case leaving

    /// A part only the new page has: it waits until the others moved
    /// aside.
    case arriving

    // When it starts and how long it takes, in seconds.
    private var timing: (delay: Double, duration: Double) {
        switch self {
        case .turningFrom, .turningInto:
            (0, 0.25)
        case .leaving:
            (0, 0.18)
        case .arriving:
            (0.2, 0.3)
        }
    }

    /// How opaque the part is, from 0 to 1, `elapsed` seconds into the
    /// page change.
    public func opacity(after elapsed: Double) -> Double {
        let done = min(1, max(0, (elapsed - timing.delay) / timing.duration))
        switch self {
        case .turningFrom, .leaving:
            return 1 - done
        case .turningInto, .arriving:
            return done
        }
    }
}
