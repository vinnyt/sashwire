# Contributing to Sashwire

Thanks for your interest. Sashwire is young, so issues and ideas help
more than large pull requests right now. Before you start on something
big, open an issue to talk it over.

Everyone who takes part follows the
[code of conduct](CODE_OF_CONDUCT.md).

To report a security problem, follow [SECURITY.md](SECURITY.md). Please
don't open a public issue for one.

## Set up

You need a Mac with macOS 15 or later, Xcode 26 or later (Swift 6.2+;
CI and releases use Xcode 27.2), and [Homebrew](https://brew.sh).

```sh
git clone https://github.com/vinnyt/sashwire.git
cd sashwire
scripts/setup-dev.sh          # once: swiftlint and gitleaks (Brewfile), and the pre-commit hook
swift build                   # warnings are errors; also runs swift-format and SwiftLint
scripts/test.sh               # every test, the coverage gate and the script tests, as CI runs them
swift test --filter <Suite>   # one suite while you work
swift format --in-place --recursive Package.swift Sources Tests   # fix formatting
```

Use `scripts/test.sh` for full runs. It clears the environment first:
your shell may hold tokens, and a failing SwiftPM build prints its
environment.

## Running the app you built

Building and testing need no signing. Running Sashwire.app and the
`sashwire` command does: each checks that the other is signed with a
Developer ID Application certificate of the Team ID built into
Sashwire, and the app checks that the command runs with the hardened
runtime, in every build, with no way around it. So you sign with your
own Developer ID Application certificate, which takes a paid Apple
Developer Program membership, and build in your own Team ID. An Apple
Development certificate, which Xcode signs with, won't do. The steps
below sign with the hardened runtime and no entitlements. The app refuses
a CLI without the hardened runtime, or with `get-task-allow`,
`disable-library-validation` or `allow-dyld-environment-variables`.

1. In `scripts/build_app.py`, set `TEAM_ID` to your Team ID.
2. In `Sources/SashwireCore/Security/CodeRequirements.swift`, set
   `teamID`, and the Team ID inside the two requirement strings, to the
   same value.
3. Build, sign and install the app:

   ```sh
   python3 -I scripts/build_app.py --install
   ```

   It signs with the one Developer ID Application identity for your team
   in your keychain, checks both programs against the requirements, then
   replaces `~/Applications/Sashwire.app` (a released copy there too)
   and opens it.

Keep these edits out of your commits. Tests pin the project's Team ID,
so `scripts/test.sh` fails while they're in place.

Grant Screen Recording and Accessibility at the Mac itself; macOS never
asks over SSH. The app answers the command only inside an SSH session,
so try it over SSH, with Remote Login on:

```sh
ssh -t localhost ~/Applications/Sashwire.app/Contents/Helpers/sashwire
```

[docs/RELEASING.md](docs/RELEASING.md#dev-builds) has more on dev builds.

## House rules

**Tests first.** [docs/TESTING.md](docs/TESTING.md) is the contract.

- Write one failing test, run it, and watch it fail for the reason you
  expect. Then write the smallest code that passes, and refactor with
  the suite green. Bug fixes start with a test that reproduces the bug.
- Swift Testing only (`@Test`, `#expect`). Never XCTest.
- macOS APIs sit behind small protocols we own. Test the logic against
  fakes of them.
- CI rejects a pull request that changes code without changing a test,
  and any module under 95% line coverage. A maintainer can label a pull
  request that truly needs no test `no-tests-needed`.

**Code.**

- No warnings. The build treats them as errors; fix the cause, and never
  silence one.
- swift-format and SwiftLint (strict) run in every build and in the
  pre-commit hook. No force unwraps, `try!` or implicitly unwrapped
  optionals.
- Never log keystrokes or window contents. Text from another app, such
  as a window title, goes through `TerminalText.fitted(_:toCells:)`
  before it reaches a terminal.
- **Original code only.** Don't copy, translate or adapt code from other
  projects, [krd](https://github.com/zzjcool/krd) in particular. Build
  from Apple's documentation and the published protocol specs.
- No secrets, ever. gitleaks runs in the hook and in CI, and the hook
  refuses key files (`.p12`, `.p8`, `.pem`, `.key`, `.env`, …).

**Commits.**

- [Conventional Commits](https://www.conventionalcommits.org): `feat:`,
  `fix:`, `docs:`, `test:`, `refactor:` or `chore:`, then a subject of at
  most 50 characters in the imperative mood ("add", not "added").
- Sign your commits, so GitHub shows them as Verified.
- Don't skip the pre-commit hook (`--no-verify`); fix what it reports.
  CI runs the same checks, so skipping only delays the failure.

**Pull requests.**

- Work on a branch and open a pull request against `main`. The template
  asks what changed and why, and for the failing test you saw first.
- `main` is protected: CI must pass, the branch must be up to date with
  `main`, and review conversations must be resolved. Pull requests are
  squash-merged, so history stays linear.

## CI

CI runs on GitHub's hosted macOS runners with Xcode 27.2, and uses no
secrets. For every pull request it:

- scans every commit for secrets (gitleaks);
- checks that code changes come with test changes;
- builds, which format-checks and lints every target;
- runs `scripts/test.sh`;
- builds the universal release build.

GitHub asks a maintainer to approve CI for every external contributor's
pull request before it runs.

Releases are cut by the maintainer from a version tag
([docs/RELEASING.md](docs/RELEASING.md)).

## License

Sashwire is under [GPL-3.0](LICENSE). Contributions are licensed under
GPL-3.0 too.
