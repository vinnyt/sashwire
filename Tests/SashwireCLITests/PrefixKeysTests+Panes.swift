import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

extension PrefixKeysTests {
    // The pane keys after the prefix with splits on (`SplitsSwitch.on`),
    // and the switch itself. Presses are written as the parser reports
    // them, as in `PrefixKeysTests`.
    @Suite("Prefix keys with splits on", .timeLimit(.minutes(1)))
    struct Panes {
        // ghostty-1.4.0-macos-kitty.tsv "prefix ctrl+], then tab, q and
        // space": press ]+ctrl.
        private static let prefixPress = press(.character("]"), .control)

        private static func press(
            _ key: TerminalKey, _ modifiers: KeyModifiers = [], text: String = ""
        ) -> KeyPress {
            KeyPress(key: key, modifiers: modifiers, action: .press, text: text)
        }

        private static func tap(_ key: TerminalKey, text: String) -> KeyPress {
            KeyPress(key: key, modifiers: [], action: .tap, text: text)
        }

        // A prefix reading `keyboard`'s keys with splits as `splits` says,
        // that Ctrl-] has armed.
        private static func armed(
            _ keyboard: KeyboardProtocol = .kitty, splits: SplitsSwitch = .on
        ) -> PrefixKeys {
            var prefix = PrefixKeys(keyboard: keyboard, splits: splits)
            _ = prefix.decide(prefixPress)
            return prefix
        }

        @Test(
            "an unmodified arrow after the prefix moves focus that way",
            arguments: [
                // ghostty-1.4.0-macos-kitty.tsv "up down, up": press up.
                (NamedKey.up, Direction.up), (.down, .down),
                // ghostty-1.4.0-macos-kitty.tsv "left down, up": press left.
                (.left, .left), (.right, .right),
            ]
        )
        func arrowsMoveFocus(arrow: NamedKey, direction: Direction) {
            var prefix = Self.armed()

            #expect(prefix.decide(Self.press(.named(arrow))) == .pane(.focus(direction)))
            #expect(!prefix.isArmed)
        }

        @Test(
            "o after the prefix moves to the next pane, in either case and with the locks",
            arguments: [
                (KeyboardProtocol.kitty, press(.character("o"), text: "o")),
                (.legacy, tap(.character("o"), text: "o")),
                // Legacy keys can't tell Caps Lock from Shift: O is o.
                (.legacy, tap(.character("O"), text: "O")),
                // Caps Lock on: Kitty names the key o, its text Caps Lock's O.
                (.kitty, press(.character("o"), .capsLock, text: "O")),
                (.kitty, press(.character("o"), .numLock, text: "o")),
            ]
        )
        func oMovesToNext(keyboard: KeyboardProtocol, keyPress: KeyPress) {
            var prefix = Self.armed(keyboard)

            #expect(prefix.decide(keyPress) == .pane(.focusNext))
            #expect(!prefix.isArmed)
        }

        @Test(
            "| after the prefix splits right, and - below",
            arguments: [
                (KeyboardProtocol.legacy, tap(.character("|"), text: "|"), SplitAxis.right),
                // Shift-\, as Kitty names a shifted key by its unshifted one.
                (.kitty, press(.character("\\"), .shift, text: "|"), .right),
                (.kitty, tap(.character("|"), text: "|"), .right),
                (.kitty, press(.character("-"), text: "-"), .below),
                (.legacy, tap(.character("-"), text: "-"), .below),
            ]
        )
        func splitKeys(keyboard: KeyboardProtocol, keyPress: KeyPress, axis: SplitAxis) {
            var prefix = Self.armed(keyboard)

            #expect(prefix.decide(keyPress) == .pane(.split(axis)))
            #expect(!prefix.isArmed)
        }

        @Test(
            "x after the prefix closes the pane, in either case with legacy keys",
            arguments: [
                (KeyboardProtocol.kitty, press(.character("x"), text: "x")),
                (.legacy, tap(.character("x"), text: "x")),
                // Legacy keys can't tell Caps Lock from Shift: X is x.
                (.legacy, tap(.character("X"), text: "X")),
                // Caps Lock on: Kitty names the key x, its text Caps Lock's X.
                (.kitty, press(.character("x"), .capsLock, text: "X")),
            ]
        )
        func xCloses(keyboard: KeyboardProtocol, keyPress: KeyPress) {
            var prefix = Self.armed(keyboard)

            #expect(prefix.decide(keyPress) == .pane(.close))
            #expect(!prefix.isArmed)
        }

        @Test("m stays reserved")
        func mStaysReserved() {
            var prefix = Self.armed()

            #expect(prefix.decide(Self.press(.character("m"), text: "m")) == .swallow)
            #expect(!prefix.isArmed)
        }

        // Pin: 1.1 swallows them; this fails only to compile until
        // SplitsSwitch exists.
        @Test(
            "with splits off, arrows and o do what they do in 1.1",
            arguments: [
                press(.named(.up)), press(.named(.down)), press(.named(.left)),
                press(.named(.right)), press(.character("o"), text: "o"),
            ]
        )
        func splitsOff(keyPress: KeyPress) {
            var prefix = Self.armed(splits: .off)

            #expect(prefix.decide(keyPress) == .swallow)
            #expect(!prefix.isArmed)
        }

        @Test(
            "SplitsSwitch reads only 1 as on",
            arguments: [nil, "", "0", "true", "on", " 1"] as [String?]
        )
        func onlyOneIsOn(value: String?) {
            #expect(SplitsSwitch(devValue: value) == .off)
            #expect(SplitsSwitch(devValue: "1") == .on)
        }

        @Test("a run's environment has splits off unless it says otherwise")
        func environmentSplits() {
            let transport = FakeTransport([])
            let splitsOn = CLIEnvironment(
                transport: transport, runner: FakeRunner([]), sleeper: FakeSleeper(.never),
                answerTimer: FakeSleeper(.never), questionTimer: FakeSleeper(.never),
                questionLead: FixedQuestionLead(.zero), stopwatch: FakeStopwatch(),
                timingLog: RecordingTimingLog(), terminal: FakeTerminal(.notATerminal),
                sshConnection: nil, resolvedExecutable: nil, userID: EnvironmentFixtures.userID,
                splits: .on)

            #expect(EnvironmentFixtures.environment(transport).splits == .off)
            #expect(splitsOn.splits == .on)
        }
    }
}
