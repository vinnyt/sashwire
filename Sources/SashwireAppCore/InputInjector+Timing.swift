// How long a press waits for its window.
extension InputInjector {
    /// How many times the window is checked after it is raised.
    static let focusChecks = 10

    /// The wait before each check after the raise.
    static let focusInterval: Duration = .milliseconds(20)

    /// The longest a press waits for its window, from its first check.
    static let focusBudget: Duration = .milliseconds(300)
}
