import Foundation
import Testing

// A signal's disposition in a form tests can compare: sigaction has no `==`.
struct SignalDisposition: Equatable {
    // The handler's address: 0 for SIG_DFL, 1 for SIG_IGN.
    var handler: UInt
    var mask: sigset_t
    var flags: Int32

    // The address SIG_IGN has as a `handler`.
    static let ignored = unsafeBitCast(SIG_IGN, to: UInt.self)

    // The disposition of `signal` now.
    init(of signal: Int32) throws {
        var action = sigaction()
        try #require(sigaction(signal, nil, &action) == 0)
        self.init(action)
    }

    init(_ action: sigaction) {
        handler = unsafeBitCast(action.__sigaction_u.__sa_handler, to: UInt.self)
        mask = action.sa_mask
        flags = action.sa_flags
    }
}

// Sets the disposition of `signal` to `action` and returns the one it
// replaced, for the caller to put back.
func replaceDisposition(of signal: Int32, with action: sigaction) throws -> sigaction {
    var replacement = action
    var replaced = sigaction()
    try #require(sigaction(signal, &replacement, &replaced) == 0)
    return replaced
}

// Sets the disposition of `signal` back to `action`: a test's cleanup.
func restoreDisposition(of signal: Int32, to action: sigaction) {
    var restored = action
    #expect(sigaction(signal, &restored, nil) == 0)
}

// A disposition no watcher makes: the default action, with a mask and
// flags, so a test can tell it was put back exactly. It runs no handler,
// so the signal never interrupts other tests' system calls.
func markedDefaultDisposition() -> sigaction {
    var action = sigaction()
    action.__sigaction_u.__sa_handler = SIG_DFL
    sigemptyset(&action.sa_mask)
    sigaddset(&action.sa_mask, SIGUSR2)
    action.sa_flags = SA_RESTART
    return action
}
