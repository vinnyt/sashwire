# Sashwire Rename Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Casement becomes Sashwire everywhere outside history: the app, the command, the identifiers, the code, the scripts, CI and the docs. It ships as 0.3.0.

**Architecture:** A scripted, case-preserving rename (`Casement`→`Sashwire`, `casement`→`sashwire`, `CASEMENT`→`SASHWIRE`) with `git mv` for files and folders, then a hand check of every remaining match. Task 1 renames everything the build and tests need, and must leave CI green. Task 2 does the docs and the final leftover check. Task 3 freezes the old host's feed, in the site repo. Behaviour doesn't change.

**Tech Stack:** Swift 6 SwiftPM, Python scripts, GitHub Actions, the Cloudflare Worker site (Node tests).

**Spec:** `docs/superpowers/specs/2026-12-05-sashwire-rename-design.md`.

## Global Constraints

- **The mapping, word for word:**
  - `Casement` → `Sashwire`, `casement` → `sashwire`, `CASEMENT` → `SASHWIRE`;
  - bundle ID `org.vinnyt.casement` → `org.vinnyt.sashwire`, CLI identifier `org.vinnyt.casement.cli` → `org.vinnyt.sashwire.cli`;
  - feed `https://casement.homelab.digital/updates/appcast.xml` → `https://sashwire.homelab.digital/updates/appcast.xml`;
  - site repo `vinnyt/casement-site` → `vinnyt/sashwire-site`;
  - zips `Casement-X.Y.Z.zip` → `Sashwire-X.Y.Z.zip`;
  - the app `Casement.app` → `Sashwire.app` and the helper `Contents/Helpers/sashwire`;
  - tool links `/usr/local/bin/sashwire` and `/opt/homebrew/bin/sashwire`;
  - repo URLs `github.com/vinnyt/casement` → `github.com/vinnyt/sashwire`.
- **Keep exactly these, each with a short comment saying why** (they're local keychain labels on the owner's Mac, and renaming them means re-entering secrets):
  - `NOTARY_PROFILE = "casement-notary"` in `scripts/release_sign.py`;
  - `SPARKLE_ACCOUNT = "org.vinnyt.casement"`, the Sparkle key's keychain account.
- **Leave history untouched:** `docs/superpowers/**`, `docs/research/**`, `docs/spikes/**`, `docs/acceptance/**`, `ThirdParty/**`. Exceptions: this plan's own spec and plan files, and `.superpowers/` (ignored).
- **Version:** `SashwireVersion.release = "0.3.0-dev"`. The wire protocol stays version 1.
- **Unchanged rules:**
  - Swift 6 strict concurrency, warnings as errors, swift-format strict (100 columns);
  - SwiftLint strict (files ≤ 400 lines, types ≤ 250, bodies ≤ 50, complexity ≤ 10, ≤ 5 parameters);
  - coverage ≥ 95% per gated module, with the gate's module list renamed (`SashwireCore`, `SashwireCLI`, `SashwirePOSIX`, `SashwireCodeSign`, `SashwireAppCore`).
- **Commands:**
  - full run `scripts/test.sh`, plus `python3 -I scripts/build_app.py --configuration release`, never `--install`;
  - CI's universal build: `swift build -c release --arch arm64 --arch x86_64 --product sashwire` and `--product SashwireApp`;
  - never print the environment; never `--no-verify`; never disable signing;
  - agents never install, open or quit the app, never run the tool installer, never write under `/usr/local`, and never rename GitHub repos.
- **Commits:** Conventional Commits ≤ 50 characters, signed.

## Review Focus

1. **A leftover "casement" outside the allowed list.** Task 2's gate: `git grep -n -i casement -- . ':!docs/superpowers' ':!docs/research' ':!docs/spikes' ':!docs/acceptance' ':!ThirdParty'` lists only the two keychain labels, their comments, and the README's "formerly Casement" line.
2. **The coverage gate must still gate.** Its module list and file filters must match the renamed modules, or a gate that matches nothing could pass silently. Task 1 runs `scripts/test.sh` and checks that the coverage table names each `Sashwire*` module.
3. **Signing identifiers agree.** `CodeRequirements` (the app and CLI identifiers) matches `build_app.py`'s `APP_ID`/`CLI_ID` and the release checks. The existing tests pin both; update them first.
4. **Release CI targets the renamed site.** `release.yml`'s clone and push URL is `git@github.com:vinnyt/sashwire-site.git` (pinned host key unchanged), its feed checks use sashwire.homelab.digital, and the GitHub release is titled "Sashwire X.Y.Z" with the zip `Sashwire-X.Y.Z.zip`. `test_release_workflow.py` pins them.
5. **The tool installer's ownership check.** "A link Sashwire made" is recognised by its target inside `Sashwire.app/Contents/Helpers/sashwire`, and a Homebrew `sashwire` counts as installed. Covered by the existing `ToolInstallPlan` tests, renamed.

---

### Task 1: Rename the code, scripts and workflows

**Files:** everything under `Package.swift`, `Sources/`, `Tests/`, `Plugins/` (references only), `scripts/`, `.github/workflows/`, and the config files that name targets or paths (`.swiftlint.yml`, `.swift-format`, `.gitleaks.toml`, `scripts/test.sh` and the coverage gate). Folders: `Sources/Casement*` → `Sources/Sashwire*`, `Sources/casement` → `Sources/sashwire`, `Tests/Casement*` → `Tests/Sashwire*`. File names containing Casement are renamed the same way.

**Interfaces:**
- **Produces:**
  - products `sashwire` (CLI) and `SashwireApp`;
  - library `SashwireMac`;
  - modules `SashwireCore`, `SashwireCLI`, `SashwirePOSIX`, `SashwireCodeSign`, `SashwireAppCore`, `SashwireMac`;
  - test targets `Sashwire*Tests` and `SashwireTestSupport`;
  - `SashwireVersion.release == "0.3.0-dev"`.
- **The scripts' constants:**
  - `build_app.APP_ID = "org.vinnyt.sashwire"` and `CLI_ID = "org.vinnyt.sashwire.cli"`;
  - `CLI_PRODUCT = "sashwire"` and `APP_PRODUCT = "SashwireApp"`;
  - `FEED_URL` per Global Constraints;
  - the zip name `Sashwire-{version}.zip`.

- [ ] **Step 1: Write the failing expectations first.** Only in tests (Swift and Python), change the pinned identifiers and strings to the new values:
  - bundle and CLI identifiers;
  - the version banner `sashwire 0.3.0-dev (protocol 1)` and `Hello(version: 1, release: "0.3.0-dev")`;
  - `SUFeedURL`, the zip name, the helper path, the tool link paths, the menu title `About Sashwire…`;
  - the site repo and host in `test_release_workflow.py`.
- [ ] **Step 2: Run** `scripts/test.sh` and the Python suites. Expected: they fail on exactly those values.
- [ ] **Step 3: Rename everything else, by script.**
  - `git mv` folders and files, then a case-preserving replace of the mapping over the files in scope.
  - Restore the two keychain labels and add their comments.
  - Set the version to `0.3.0-dev`.
  - Fix whatever the scripted pass breaks: `@testable import` names, `Package.swift` paths, plugin target references, coverage filters, lint configs.
  - Record the script you ran in the report.
- [ ] **Step 4: Verify.**
  - `scripts/test.sh` exits 0; its coverage table lists each `Sashwire*` gated module at ≥ 95%.
  - The Python suites pass.
  - `python3 -I scripts/build_app.py --configuration release` builds `build/Sashwire.app`, with `Contents/Helpers/sashwire` and `CFBundleIdentifier` `org.vinnyt.sashwire`.
  - Both universal build commands from Global Constraints succeed.
- [ ] **Step 5: Commit:** `refactor: rename Casement to Sashwire`.

### Task 2: Docs, and the leftover check

**Files:** `README.md`, `AGENTS.md`, `CLAUDE.md` (if it names the project), `docs/RELEASING.md`, `docs/TESTING.md`, plus any other non-history doc `git grep` finds.

**Interfaces:**
- **Consumes:** Task 1's names.
- **Produces:** docs that say Sashwire, `sashwire` and the new identifiers.
  - The README keeps one line: "Sashwire was formerly called Casement."
  - RELEASING:
    - uses `Sashwire-X.Y.Z.zip`, the sashwire host and `vinnyt/sashwire-site`;
    - the repo becomes `vinnyt/sashwire`, with a note that the rename happens just before the first Sashwire tag;
    - says why the keychain labels keep their names;
    - its dated 0.2.1 step stays as history;
    - gets a dated "0.3.0 only" note: the casement host's feed is frozen at 0.2.1, and the owner reinstalls by hand.

- [ ] **Step 1: Write the check that fails first:** run the Review Focus 1 command and save its output.
- [ ] **Step 2: Rewrite the docs** with the mapping. Keep the meaning; fix wording where a rename reads awkwardly.
- [ ] **Step 3: Run the check again.** Expected: only the allowed lines. Then run `scripts/test.sh` (the README and docs feed no tests, but the hook runs).
- [ ] **Step 4: Commit:** `docs: rename Casement to Sashwire`.

### Task 3: Freeze the old host's feed (site repo)

**Files:** in `~/development/casement-site` (GitHub `vinnyt/sashwire-site`): `src/index.js`, `test/worker.test.js`, a new `public/updates/casement-appcast.xml`.

**Interfaces:** on host `casement.homelab.digital`, `GET /updates/appcast.xml` serves `public/updates/casement-appcast.xml`: a byte-for-byte copy of today's `appcast.xml`, whose newest item is 0.2.1. It keeps `Cache-Control: no-cache` and the security headers. Every other `/updates/*` path on that host still serves the zips. The sashwire host serves `appcast.xml` as now.

- [ ] **Step 1: Write the failing worker test:**
  - "the casement host serves the frozen feed": the casement host's `/updates/appcast.xml` is the frozen file's bytes;
  - "the sashwire host serves the live feed".
- [ ] **Step 2: See it fail,** with `npm test`.
- [ ] **Step 3: Implement:** copy the feed, then map the path in the Worker.
- [ ] **Step 4:** `npm run check` passes. Commit `feat: freeze the casement host's feed at 0.2.1`, push to `main`, and confirm live:
  - `curl https://casement.homelab.digital/updates/appcast.xml` lists 0.2.1 as the newest;
  - the sashwire host's feed matches its repo file.
