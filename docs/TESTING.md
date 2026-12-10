# Testing

Sashwire is built test-first. This page is the contract.

## The loop

1. **Red.** Write one test for the next piece of behaviour. Run it and
   watch it fail, for the reason you expect: the behaviour is missing, not
   a typo. In Swift a missing type or function is a compile error; that
   counts.
2. **Green.** Write the smallest code that makes it pass. Run the whole
   suite.
3. **Refactor.** Clean up with the suite green. No new behaviour.

Bug fixes start with a test that reproduces the bug. No exceptions for
"too simple to test".

## What CI enforces

| Check | Rule |
|---|---|
| Format | `swift format lint --strict` clean |
| Tests with code | a pull request that changes `Sources/`, `Plugins/` or `scripts/*.py` must also change a test, unless labelled `no-tests-needed` |
| Warnings | every warning is a build error |
| Coverage | each module under `Sources/` has ≥ 95% line coverage; new modules are gated automatically; measuring nothing fails |

Exempt from the coverage gate: the entry points `sashwire` and
`SashwireApp`, and `SashwireMac`, which only translate calls to
macOS APIs. They hold no logic: anything that decides lives in a gated
module.

Run everything the way CI does:

```sh
scripts/test.sh                       # Swift tests, coverage gate, script tests
swift test --filter CLIRunnerTests    # one suite while working
```

## Writing tests

- **Swift Testing only:** `@Suite`, `@Test("plain-English behaviour")`,
  `#expect`, `#require`. No XCTest.
- **Mirror the sources:** `Tests/<Module>Tests/<Type>Tests.swift`.
- **One behaviour per test.** If the name needs "and", split it.
- **Tables as parameters:** use `@Test(arguments:)` for parsers and
  mappings instead of loops inside a test.
- **Anything that could hang** (parsers, I/O loops) gets a
  `.timeLimit(.minutes(1))` trait.
- **Deterministic:** no `sleep`, no wall clock, no network. Inject a clock.
  Randomised tests use a fixed seed and print it on failure.
- **Parallel-safe:** Swift Testing runs tests in parallel. No shared
  mutable state between tests.
- **Never block while a task works:** to wait for something a Swift task
  does, `await` it or use `waitUntil`, never a blocking `poll` or read.
  `scripts/test.sh` runs every test a second time with one cooperative
  thread, where a test that blocks fails every time.
- **Hostile input is mandatory** for anything that parses or decodes:
  truncated and oversize data, escape sequences in strings, random bytes.

## macOS APIs sit behind seams

Most of Sashwire talks to macOS: ScreenCaptureKit, CGEvent, the
Accessibility API, NSWorkspace, sockets, the file system. Tests can't
depend on those, because they need permissions, a GUI session or real
windows. So:

- Each system API is wrapped by a **small protocol we own**, for example
  `WindowCapturing`, `InputPosting` or `AccessibilityControlling`.
- **Production adapters are thin**: they translate calls and nothing
  else.
- **Logic is tested against in-memory fakes** of those protocols, kept in
  a test-support target, never in production code.
- Don't mock our own logic; mock only at these seams.
- Adapters that need real permissions get a small set of integration
  tests run locally, plus the spikes in `docs/spikes/`.

## Not in the loop

Mutation testing is not part of the red-green loop, to keep it fast. It
may be run as a separate, occasional pass.
