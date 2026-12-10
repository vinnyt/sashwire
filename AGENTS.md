# Instructions for coding agents

Sashwire streams individual Mac app windows into a Kitty-graphics terminal
over SSH. Read the design before changing behaviour (it predates the
rename, so it uses the old name):
`docs/superpowers/specs/2026-11-30-casement-design.md`.

## Commands

```sh
scripts/setup-dev.sh          # once: tools + pre-commit hook
swift build                   # warnings are errors; also runs swift-format + SwiftLint
scripts/test.sh               # all tests + coverage gate (what CI runs)
swift test --filter <Suite>   # one suite
swift format lint --strict --recursive Package.swift Sources Tests
swift format --in-place --recursive Package.swift Sources Tests
```

## Non-negotiable rules

- **TDD.** Write the failing test first, run it, and show the failure
  before writing production code. Smallest code to pass, then refactor.
  Bug fixes start with a reproducing test. See `docs/TESTING.md`.
- **Swift Testing only** (`@Test`, `#expect`). Never XCTest.
- **No warnings**, and never silence one: fix the cause.
- No force unwraps, `try!` or implicitly unwrapped optionals.
- **macOS APIs only behind protocols we own**; test logic with fakes.
- **Original code only.** Never copy, translate or adapt code from other
  projects (in particular krd). Use Apple docs and protocol specs.
- **Security:** never commit secrets or keys; never log keystrokes or
  window contents; every string that comes from another app goes
  through `TerminalText.fitted(_:toCells:)` before it reaches a terminal
  (it is the only public way to sanitise and fit such text).
- **Credential hygiene:** the developer's shell holds tokens. Never run
  commands that print the environment (`env`, `printenv`, `set`,
  `export -p`), and never pass the environment to tools from build
  plugins: SwiftPM prints a failed command's environment. Run tests with
  `scripts/test.sh`, which scrubs the environment first. Never cache or
  upload `.build` in CI.
- **Don't bypass the hook** (`--no-verify`). Fix what it reports.

## Git

- Never commit to `main`; it is protected. Branch, push, open a pull
  request. CI must pass; pull requests are squash-merged.
- Conventional Commits (`feat:`, `fix:`, `test:`, `docs:`, `refactor:`,
  `chore:`), subject ≤ 50 characters, imperative mood.
- Commits are signed. Never disable signing.
- Name the GitHub issue a pull request fixes, if there is one
  (`Fixes #n` in its description).
