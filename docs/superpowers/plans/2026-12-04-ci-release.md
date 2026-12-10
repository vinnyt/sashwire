# CI Release Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Pushing a `vX.Y.Z` tag on main releases Casement from GitHub Actions: build, sign, notarize, Sparkle-sign and publish to casement.homelab.digital.

**Architecture:** `scripts/release.py` gains a build-only phase, a phase that takes a ready build, and CI credentials passed as file paths. A new workflow, `.github/workflows/release.yml`, runs the build with no secrets on the runner. It then sets up a temporary keychain, the key files and an SSH agent, runs the release, and cleans up. The one-time GitHub setup (environment, rulesets, deploy key, secrets) is done by the controller outside these tasks.

**Tech Stack:** Python 3 (stdlib, `unittest` with the fake runner), GitHub Actions on `macos-26`, `security`, `ssh-agent`, `notarytool` with an App Store Connect API key, Sparkle's `sign_update`.

**Spec:** `docs/superpowers/specs/2026-12-04-ci-release-design.md`.

## Global Constraints

- **No secret exists on the runner while any Swift build runs:** not in the environment, as a file, or in a keychain. Secrets reach `release.py` only as file paths (plus the non-secret key and issuer IDs). They never appear in a command line, a log or an artifact.
- Every tool `release.py` runs gets `build_app.clean_env`. Only the site's git pull, add, commit and push also get `SSH_AUTH_SOCK`.
- **Secret names in the `release` environment:** `DEVELOPER_ID_P12`, `DEVELOPER_ID_P12_PASSWORD`, `NOTARY_API_KEY`, `NOTARY_API_KEY_ID`, `NOTARY_API_ISSUER`, `SPARKLE_PRIVATE_KEY`, `SITE_DEPLOY_KEY`.
- **Workflow rules (as in `ci.yml`):**
  - `actions/checkout` pinned to `3d3c42e5aac5ba805825da76410c181273ba90b1` with `persist-credentials: false`;
  - no other `uses:`;
  - no `.build` cache or upload;
  - `permissions: contents: read`.
- **Identity unchanged:** team `6M4Q9X8ZTT`, app `org.vinnyt.casement`, CLI `org.vinnyt.casement.cli`; feed `https://casement.homelab.digital/updates/appcast.xml`.
- **Without the new options, `release.py` behaves exactly as today** (keychain profile `casement-notary`, Sparkle key account `org.vinnyt.casement`), so the Mac fallback keeps working.
- Python tests: `unittest`, a fake runner, no real tool. Run with `python3 -I -m unittest scripts/test_<name>.py`; the full suite with `scripts/test.sh`. Never print the environment; never `--no-verify`; commits signed, Conventional Commits ≤ 50 characters.
- Agents never run a real release, notarization or `sign_update` with a real key, never push, and never touch GitHub settings or secrets.

## Review Focus

1. **A secret on the runner during the Swift build.** The build step comes first and no step at or before it references `secrets.` (Task 2, test 2).
2. **Half the notary options given.** The run refuses before building. A credential file that doesn't exist also refuses before building (Task 1, test 3).
3. **A version that isn't newer than the published one.** It is refused before building and again after the site pull (Task 1, test 5).
4. **A `--prebuilt` folder missing `CasementApp`, `casement` or `Sparkle.framework`.** It is refused before anything is signed (Task 1, test 2).
5. **A failed release.** The cleanup step still runs (`if: always()`) and removes the keychain, the key files and the agent (Task 2, test 4).

---

### Task 1: Release script phases and CI credentials

**Files:**
- Modify: `scripts/release.py` (373 lines). Move the notarize and Sparkle-sign helpers into a new `scripts/release_sign.py` if the file would pass 400 lines.
- Modify: `scripts/release_site.py`: the not-newer check.
- Test: `scripts/test_release.py`, and a new test file per new module.

**Interfaces:**
- **New options:**
  - `--build-only`: refuses `--site`, `--dry-run`, `--prebuilt` and any credential option.
  - `--prebuilt DIR`: real release only.
  - `--notary-key FILE`, `--notary-key-id ID`, `--notary-issuer ID`: all three or none, real release only.
  - `--sparkle-key FILE`: real release only.
- **`--build-only`** runs the version and repository checks and the `sparkle tools` check (no site, no agent, no identity), then the universal release build. It prints exactly one line on stdout, the absolute SwiftPM bin folder, and exits 0.
- **`--prebuilt DIR`** runs the full real-release preflight, then skips `build_app.build`. It assembles from `DIR` and continues as today. `DIR` must hold executables `CasementApp` and `casement` and a `Sparkle.framework` folder.
- **Notarization with the notary options:** `xcrun notarytool submit <zip> --key FILE --key-id ID --issuer ID --wait`, with no `--keychain-profile`.
- **Sparkle signing with `--sparkle-key`:** `sign_update --ed-key-file FILE <zip>` instead of `--account`. Confirm the flag with `sign_update --help` (it doesn't touch keys) and record it in the report.
- **`release_site.published_version(site) -> tuple[int, int, int] | None`:** the newest `sparkle:version` in `<site>/public/updates/appcast.xml`, or None when there is no feed.

- [ ] **Step 1: Write the failing tests:**
  1. "build-only builds universal and prints only the bin folder": exact commands (version file read, `git status`, tag check, sign_update check, the universal build); stdout is the bin path alone; no `find-identity`, codesign, ditto, notarytool or site command.
  2. "prebuilt skips the build": the full release command list minus the two `swift build` calls. Assemble uses `DIR`. A `DIR` missing any of the three pieces fails at a named step, before `find-identity` and codesign.
  3. "credential options":
     - one or two of the three notary options refuses before any command runs;
     - a credential file that doesn't exist refuses before building;
     - the options are refused with `--dry-run` and with `--build-only`;
     - with all three, the notarytool command is exactly as above;
     - with `--sparkle-key`, sign_update gets `--ed-key-file FILE`;
     - without them, both commands are unchanged (existing tests keep passing).
  4. "credentials never reach a command's environment or the output": the key file paths appear only as arguments. No file content is read or printed. Every environment is still `clean_env`, plus `SSH_AUTH_SOCK` for the site's git.
  5. "a version not newer than the published one is refused": with a site feed at 0.1.1, releasing 0.1.0 or 0.1.1 fails in the `site` preflight step before building. The same failure happens after `site pull` when the pulled feed brings 0.1.2 while releasing 0.1.1. With no feed, nothing is refused. Versions compare numerically (0.1.10 > 0.1.9).
- [ ] **Step 2: Run them and see them fail.**
- [ ] **Step 3: Implement.** In `--build-only` mode, `_make_app`'s identity lookup must not run. `published_version` parses the feed with `xml.etree.ElementTree`, with the Sparkle namespace `http://www.andymatuschak.org/xml-namespaces/sparkle`.
- [ ] **Step 4: Run `scripts/test.sh`, then `python3 -I scripts/release.py --dry-run`** on a clean tree. It still exits 0 and touches no site.
- [ ] **Step 5: Commit:** `build: release in two phases with CI keys`.

### Task 2: The release workflow and its docs

**Files:**
- Create: `.github/workflows/release.yml`.
- Create: `scripts/test_release_workflow.py`, which checks the workflow file's invariants as text (stdlib only; no YAML library).
- Modify: `docs/RELEASING.md`, adding:
  - "Releasing from CI": cutting a release (a "set version X.Y.Z" pull request, then `git tag -s vX.Y.Z` on its merge commit and `git push origin vX.Y.Z`), what the job does, and how to read a failure;
  - "One-time CI setup": the `release` environment and its `v*` tag rule, the tag ruleset, the site's `main` ruleset, the deploy key, each secret, and how it was made, with commands that never echo a value;
  - the Mac fallback, unchanged.
- Modify: `README.md`, only if it describes how releases are made.

**Interfaces:**
- Consumes: Task 1's options (`--build-only`, `--prebuilt`, `--notary-key`, `--notary-key-id`, `--notary-issuer`, `--sparkle-key`, `--site`).
- Produces: the workflow `Release`, triggered by `push` of tags `v*`, with one job `release` (`environment: release`, `runs-on: macos-26`, `concurrency: {group: release, cancel-in-progress: false}`).

- [ ] **Step 1: Write the failing tests** (`scripts/test_release_workflow.py`, reading `.github/workflows/release.yml`):
  1. "runs only on v* tags": the trigger is `push` with `tags: ['v*']` (no branches, no pull_request). `permissions: contents: read`. The job uses `environment: release` and the concurrency group `release` with `cancel-in-progress: false`.
  2. "no secret before the build": steps in order are checkout, tag-on-main check, toolchain and `swift package resolve`, then `release.py --build-only`. No step up to and including the build references `secrets.`.
  3. "only pinned checkout": every `uses:` is `actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1` with `persist-credentials: false`. The SHA equals the one in `ci.yml`.
  4. "cleanup always runs": the last step has `if: always()` and deletes the keychain, removes the key files and kills the agent.
  5. "the release step passes paths, not secrets": the step running `release.py --prebuilt` passes the key options as paths under `$RUNNER_TEMP`. Its `env:` holds no secret except `NOTARY_API_KEY_ID` and `NOTARY_API_ISSUER`.
- [ ] **Step 2: Run them and see them fail.**
- [ ] **Step 3: Write the workflow.**
  - **Tag-on-main:** `git merge-base --is-ancestor "$GITHUB_SHA" origin/main`. Full-history checkout makes `origin/main` available.
  - **Keychain step:**
    - a temporary keychain in `$RUNNER_TEMP`, with a random password from `openssl rand`;
    - `DEVELOPER_ID_P12` decoded to a 0600 file, imported with `-T /usr/bin/codesign`, then the file removed;
    - `set-key-partition-list -S apple-tool:,apple:,codesign: -s`;
    - the keychain first in the user search list, then unlocked.
  - **Key-file step:** `NOTARY_API_KEY` and `SPARKLE_PRIVATE_KEY` written with `umask 077` to `$RUNNER_TEMP/notary.p8` and `$RUNNER_TEMP/sparkle.key`.
  - **Site step:**
    - `ssh-agent -a "$RUNNER_TEMP/agent.sock"`, with `SITE_DEPLOY_KEY` added from stdin;
    - `known_hosts` pinned to GitHub's published ed25519 host key (check it against GitHub's documentation and record the source in the report);
    - clone `git@github.com:vinnyt/casement-site.git` into `$RUNNER_TEMP/site`;
    - in that clone, set the author to `Casement release <noreply@casement.homelab.digital>`, `gpg.format ssh`, `user.signingkey` to the deploy key's public half (derived with `ssh-keygen -y`, written to a file), and `commit.gpgsign true`.
  - **Release step:** `python3 -I scripts/release.py --prebuilt "$BIN" --site "$RUNNER_TEMP/site" --notary-key … --notary-key-id "$NOTARY_API_KEY_ID" --notary-issuer "$NOTARY_API_ISSUER" --sparkle-key …`, with `SSH_AUTH_SOCK` in its env.
  - **Timeout:** the job's `timeout-minutes` covers notarization's one-hour limit (90).
- [ ] **Step 4: Run `scripts/test.sh`.** If `actionlint` is installed, run it on the workflow and include its output; don't install it.
- [ ] **Step 5: Update `docs/RELEASING.md`** (and the README if needed) as listed above.
- [ ] **Step 6: Commit:** `ci: release from a v* tag`.
