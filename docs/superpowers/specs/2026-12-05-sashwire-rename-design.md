# Rename Casement to Sashwire (0.3.0)

Date: 2026-12-05. Short design for epic CAS-70 (CAS-73, CAS-74, CAS-75, CAS-76). The decisions are the owner's, from the conversation of 2026-12-04/05.

## Why

"Casement: Desktop Apps to Go" is on the App Store with the same concept. WhiskerWire, tried next, clashed with "whiskerwire_ companion". **Sashwire** was checked clean everywhere (CAS-71). The website already moved: https://sashwire.homelab.digital, repo `vinnyt/sashwire-site`.

## Decisions

**The owner's:**
- **Sashwire everywhere:** the app, the command `sashwire`, the website, the repo and the release files. **Keep the icon.** Ships as **0.3.0**.
- **A clean rename.** It's installed only on the owner's Mac, so internal identifiers change too:
  - bundle ID **`org.vinnyt.sashwire`**, CLI identifier **`org.vinnyt.sashwire.cli`**, and the defaults domain;
  - no migration code, no `casement` alias;
  - the owner reinstalls 0.3.0 by hand.
- **The code's names change too:**
  - the Swift package, modules, products and types (`CasementCore` → `SashwireCore`, `CasementVersion` → `SashwireVersion`, …);
  - test suites, file and folder names, scripts and docs.
  - Nothing a person reads still says Casement, except history.

**Claude's calls** (the owner can correct them):
- **History stays as written.** Dated specs, plans and research under `docs/superpowers/`, `docs/research/`, `docs/spikes/` and `docs/acceptance/`, git history, and old tickets keep "Casement". The README gets one line: "formerly Casement".
- **Local keychain labels keep their names:** the notary profile `casement-notary` and the Sparkle key account `org.vinnyt.casement`. They are labels on the owner's Mac for the Mac-only release fallback, and renaming them means re-entering the secrets. Comments say why. CI uses key files and isn't affected.
- **The Sparkle signing key stays the same.**
- **The wire protocol stays version 1.** Both ends are renamed together, and the handshake still checks the version.
- **casement.homelab.digital's feed is frozen at 0.2.1.**
  - The installed 0.2.1 asks before installing, and a 0.3.0 with a new bundle ID would fail to install over it.
  - So that host serves a frozen copy of the last Casement feed (0.2.1), and never sees 0.3.0.
  - After the owner reinstalls, its `/updates/` is retired (CAS-77).
- **The GitHub repo is renamed `vinnyt/casement` → `vinnyt/sashwire`** right before tagging. GitHub redirects old URLs and keeps the environment, secrets and rulesets.

## How

1. **Code rename (one PR, by script, then fix-ups):**
   - `git mv` the folders and files;
   - rewrite the identifiers: `Casement` → `Sashwire`, `casement` → `sashwire`, and `CASEMENT` → `SASHWIRE` where it's a name;
   - check every remaining "casement" by hand. Expected leftovers are only the history above and the two keychain labels.

   **Covers:**
   - `Package.swift` and every target, `Sources/*` and `Tests/*`, `Plugins` references;
   - the helper `Contents/Helpers/sashwire` and the app `Sashwire.app` (`CFBundleName`, executable);
   - `CodeRequirements`, the socket path, user-visible text and the menu ("About Sashwire…");
   - `build_app.py`, `sparkle_bundle.py` (feed URL `https://sashwire.homelab.digital/updates/appcast.xml`), `release*.py`;
   - zips named `Sashwire-X.Y.Z.zip`;
   - `release.yml`: site repo `vinnyt/sashwire-site`, GitHub release title "Sashwire X.Y.Z", notes;
   - `ci.yml` names, the README, AGENTS, RELEASING, TESTING and the tool installer (`/usr/local/bin/sashwire`).

   **The version** becomes `0.3.0-dev`. The full `scripts/test.sh`, `build_app.py --configuration release` and CI's universal build must pass.
2. **Site:** the casement host serves `/updates/appcast.xml` from a frozen `casement-appcast.xml` (the 0.2.1 feed); the zips stay. Tests first, in `vinnyt/sashwire-site`.
3. **Release:**
   - rename the GitHub repo and update local remotes;
   - version PR `0.3.0`;
   - tag `v0.3.0` and watch CI publish `Sashwire-0.3.0.zip` to sashwire.homelab.digital;
   - check that casement.homelab.digital's feed still says 0.2.1.
4. **Owner reinstall (CAS-76):**
   1. in Casement's menu, turn off **Open at Login**;
   2. quit Casement;
   3. optional, while the app still exists: `tccutil reset ScreenCapture org.vinnyt.casement` and `tccutil reset Accessibility org.vinnyt.casement` clear the old grants;
   4. delete `~/Applications/Casement.app`, and `sudo rm /usr/local/bin/casement`;
   5. optional: remove `~/Library/Application Support/Casement/` and `~/Library/Preferences/org.vinnyt.casement.plist`;
   6. download `Sashwire-0.3.0.zip` from the site, put `Sashwire.app` in `~/Applications`, open it, and run setup: Screen Recording, Accessibility, Remote Login, and the `sashwire` command.

## Approaches

1. **One scripted rename PR, plus the site change, then release** (chosen). It's one coherent change, verified by the whole suite and CI.
2. **Visible names first, code names in a later PR.** Twice the churn and review, for no benefit to a one-user app.
3. **Keep the code's names.** Rejected by the owner.

## Not changing

- The protocol, the features, and the update behaviour (ask first, 10-second idle wait, 24-hour Remind Me Later).
- The icon and the Sparkle key.

## Owner checks (after installing 0.3.0 by hand)

1. The menu bar shows Sashwire. About says "Sashwire" and version 0.3.0.
2. After setup, `sashwire --version` over SSH from the second computer prints `sashwire 0.3.0 (protocol 1)`, and `sashwire show Safari` streams.
3. The next release (0.3.1) arrives by asking, from sashwire.homelab.digital.
