import SashwireCLI

/// The CLI's `Sleeper` fake: the same clock-free sleeper as
/// `FakePollSleeper`, which records each duration and throws
/// `CancellationError` once its limit of sleeps is used up, so a retry
/// loop that never ends stops instead of spinning.
public typealias FakeSleeper = FakePollSleeper

extension FakePollSleeper: Sleeper {}
