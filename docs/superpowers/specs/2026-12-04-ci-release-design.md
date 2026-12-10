# Releases from a tag, in CI

Date: 2026-12-04. Builds on `2026-12-04-menu-and-updates-design.md` (Parts 2–4: Sparkle updates, the release script, the site's `updates/` folder). Tickets: CAS-49 (release script), CAS-50 (first release).

## Why

The owner wants a `vX.Y.Z` tag on main to cut a release with no step on their Mac. CI builds, signs and notarizes the app, signs the update, and publishes it to casement.homelab.digital, and installed copies update themselves. Fixes then reach every install through auto-update.

This reverses the earlier rule that releases are built only on the owner's Mac and signing keys never go to GitHub. In the owner's words: "for now I have to trust that github is secure". If they later buy a Mac mini, the release job moves to a self-hosted runner at home. The design keeps that move small.

## Goals

1. Pushing a `vX.Y.Z` tag that points at a commit on main releases X.Y.Z with nothing else to do.
2. The release is the same as one made on the owner's Mac: universal, Developer ID-signed with the same identity and identifiers, notarized, stapled, Sparkle-signed, published to `casement-site/public/updates/`.
3. The existing release script still works on the owner's Mac as a fallback.

## Non-goals

- Other download pages (the repo's GitHub Releases page gets each release, but the repo is private). The site's page still links nothing under `/updates/`.
- Homebrew, release notes, a beta channel.
- Releasing from branches or pull requests.

## Anti-goals

- A key or password in a log, an artifact, the repo, or a step that doesn't need it.
- Any way for a pull request, a branch, or a workflow other than the tag job to reach the release secrets.
- A release under a different identity or identifier. Every install would lose its permissions.
- A half-published release: zip and feed out of step, or a version replaced after it shipped.
- A CI step that hangs waiting for a keychain or other GUI prompt nobody can answer.

## Constraints

- Everything in the menu-and-updates design's constraints still holds. Same team `6M4Q9X8ZTT`, app `org.vinnyt.casement`, CLI `org.vinnyt.casement.cli`, feed `https://casement.homelab.digital/updates/appcast.xml`, no entitlements.
- The CI rules in `.github/workflows/ci.yml` still hold:
  - actions are pinned to commit SHAs;
  - `persist-credentials: false`;
  - no `.build` cache or upload;
  - SwiftPM never sees secrets (build plugins can print their environment).
- **The release script runs tools with a scrubbed environment.** Secrets reach the script only as file paths or a temporary keychain, never as environment values or command-line arguments.

## Approaches

The owner chose to release from CI fully automatically, with the keys in GitHub. The other options were an approval click per release, or keeping the keys on the Mac.

How CI publishes to the site:

1. **Push to the site repo with a deploy key (owner's pick).** It uses the release script's existing site steps, and the site's push-to-deploy goes live. The credential can write to `casement-site` and nothing else.
2. **Deploy straight to Cloudflare with `wrangler` and an API token.** The token can change any of the owner's Workers, and the zips would have to move to R2.

## Design

### Trigger and protection

- **The workflow.** `.github/workflows/release.yml` runs on `push` of tags matching `v*`, with one job, `release`, on `xcode-27` with Xcode 27.2.
- **The environment.** The job uses a GitHub environment named `release`. Its deployment rule allows only tags matching `v*`, and all release secrets are environment secrets there. The guard on the keys is that tag rule together with the tag ruleset: the environment gives its secrets only to a job running for a `v*` tag, and only the repository admin can create, move or delete a `v*` tag. So no branch or pull request reaches the secrets, and neither does any other workflow except for a tag the admin pushed.
- **The tag ruleset.** It restricts who can create, update or delete `v*` tags to the repository admin (the owner), with no other bypass. A tag pushed by the workflow token doesn't trigger workflows anyway.
- **The main check.** The job first checks that the tagged commit is on `origin/main` (`git merge-base --is-ancestor`), and stops otherwise.
- **One release at a time.** A concurrency group `release`, never cancelled in progress.
- **Version.** The existing rule stays: `CasementVersion.release` must equal the tag without its `v`, and the release script refuses otherwise. Cutting a release is a "set version X.Y.Z" pull request, then the tag. The controller can do both on the owner's "release".

### Secrets (environment `release`)

| Secret | What | Made by |
|---|---|---|
| `DEVELOPER_ID_P12` | Developer ID Application certificate and private key, base64 `.p12` | owner (export) |
| `DEVELOPER_ID_P12_PASSWORD` | the `.p12`'s password | owner |
| `NOTARY_API_KEY` | App Store Connect API key (`.p8` contents), Developer role | owner (App Store Connect) |
| `NOTARY_API_KEY_ID`, `NOTARY_API_ISSUER` | its key ID and issuer ID (not secret, kept together) | owner |
| `SPARKLE_PRIVATE_KEY` | the EdDSA private key, as `generate_keys -x` writes it | owner (export) |
| `SITE_DEPLOY_KEY` | a new ed25519 private key; its public half is a write-enabled deploy key on `casement-site` | controller |

The owner adds their four with `gh secret set --env release NAME < file`, using commands the docs give. The exported files are then deleted, and the values never pass through an agent.

### The job, step by step

**Mitigation: no secret exists on the runner while any Swift build runs.** Not in the environment, not as a file, not in a keychain. SwiftPM's build plugins (SwiftLint, swift-format) run during every build and could read files. So the job builds first, and only then creates the keychain and key files. This narrows the exposure rather than closing it: a process the build started could outlive its step and still be running when the keys arrive. SwiftPM's plugin sandbox narrows it further, and the keychain step first stops the build services (`SWBBuildService`, `XCBBuildService`) a build can leave running.

1. Check out the tag with `persist-credentials: false` and full history, then do the main check above.
2. Install the toolchain and resolve packages (`swift package resolve`), with no secrets anywhere.
3. **Build.** Run `python3 -I scripts/release.py --build-only`: the preflight plus the universal release build, with no credentials. It prints the build folder and stops.
4. **Keychain.** Create a temporary keychain under `$RUNNER_TEMP` with a random password, and import the `.p12` with `security`:
   - allow codesign without a prompt (`set-key-partition-list`);
   - put the keychain first in the user search list.
5. **Notary and Sparkle keys.** Write `NOTARY_API_KEY` and `SPARKLE_PRIVATE_KEY` to files under `$RUNNER_TEMP` with mode 0600.
6. **Site checkout.** Start an `ssh-agent` holding `SITE_DEPLOY_KEY`. Clone `casement-site` over SSH beside the repo, checking GitHub's host key against a pinned value. Set the site checkout's git author to a release bot identity, and make it sign commits with the deploy key (`gpg.format ssh`).
7. **Release.** Run `python3 -I scripts/release.py --prebuilt <folder> --site <clone>` with:
   - `--prebuilt <folder>`, the build from step 3, so no Swift build runs from here on;
   - `--notary-key <file>`, `--notary-key-id <id>` and `--notary-issuer <id>` (step 5);
   - `--sparkle-key <file>` (step 5).

   The step's environment holds only those paths, the IDs and `SSH_AUTH_SOCK`.
8. **Clean up.** This step always runs, even after a failure: delete the keychain, remove the key files, kill the agent.

### The site repo

`casement-site` has no rules on `main` today, so the deploy key's push is accepted. One-time setup adds a ruleset on the site's `main` that blocks force pushes and deletion, so the deploy key can't rewrite the site's history or remove older zips. It has no signature or pull-request rule (the deploy key's commits are signed but unverified), and the deploy key is not a bypass actor.

### Release script changes

- **CI credentials.** `--notary-key FILE --notary-key-id ID --notary-issuer ID` replaces `--keychain-profile casement-notary` in `notarytool submit`, and all three must be given together. `--sparkle-key FILE` runs `sign_update --ed-key-file FILE <zip>` instead of `--account`. Without these options, behaviour is unchanged, so the Mac keeps using the keychain.
- **Release mode gets them, dry runs don't.** The new options are accepted only in a real release. A dry run refuses them, because it never notarizes or signs updates.
- **Build and publish can run separately.**
  - `--build-only` runs the preflight and the universal build, then stops, needing no credentials.
  - `--prebuilt FOLDER` skips the build and uses that SwiftPM bin folder. It still assembles, signs, verifies, notarizes and publishes.
  - The preflight's checks run in both, so a tag, version or site problem still stops the job before anything is signed.
  - Without either option, a release builds and publishes in one run, as on the Mac today.
- **No going backwards.** A real release refuses a version older than, or equal to, the newest one in the site's feed.
- **Paths, not values.** Key file contents are never read into the script's memory beyond passing the path. They are never printed, and every command still goes through `clean_env`. The tool-output filter that hides `NAME=value` lines stays.
- **Existing checks stay:** clean tree, tag matches version, site clean, on `main` and pulled, zip not already published, feed keys in the plist, Gatekeeper source.

### Failure handling

- A failure before "site commit" publishes nothing, so a re-run of the job works.
- A failure at or after "site commit" follows the documented recovery in `docs/RELEASING.md`, done by hand from the owner's Mac or by a re-run once the cause is fixed:
  - the re-run refuses if the zip is already in the site;
  - the docs say how to finish or undo.
- The job's log shows the step name and the tool's filtered output. Notarization failures show notarytool's lines, including the submission ID.

## Rollout

- **PR 3 (this design)** contains the workflow, the release script options, `docs/RELEASING.md` (CI release, one-time secret setup, Mac fallback) and tests. It merges after PR 2.
- **One-time setup:**
  - the controller creates the `release` environment and its tag rule, the tag ruleset, the site's `main` ruleset, and the deploy key and its secret;
  - the owner creates the App Store Connect API key, exports the `.p12` and the Sparkle key, and sets their secrets.
- **First release:**
  - merge a "set version 0.1.0" pull request, push `v0.1.0`, and watch the job;
  - the owner installs the 0.1.0 zip from the site over the dev build and checks the permissions;
  - then `v0.1.1`, with the CAS-66 fix, proves the auto-update and that permissions survive it.

## Owner checks

1. The `v0.1.0` job passes, and `https://casement.homelab.digital/updates/appcast.xml` lists 0.1.0.
2. The zip opens with no Gatekeeper warning. Installed over the dev build, both permissions are still ✓.
3. After `v0.1.1`, with no CLI connected, Casement updates within a day, or at once with Check for Updates…. Its version is 0.1.1, both permissions are still ✓, and typing works in Activity Monitor.
4. A tag on a commit that isn't on main fails at the main check and publishes nothing.

## Left to the builder

- The exact `security` commands for the temporary keychain, and checking that codesign never prompts.
- Pinning `actions/checkout` to the same SHA as `ci.yml`, and the artifact actions that hand the zip to the GitHub release job to commit SHAs. No other third-party action is used; ssh-agent and keychain setup are plain shell.
- The release bot's git identity (name and noreply email) for site commits.
- How the workflow is tested: lint it (`actionlint` if available), and give the release script's new options unit tests with the fake runner.

## Calls made without the owner (check these)

- The version stays in the code, and a tag that doesn't match fails. The alternative, stamping the version from the tag, would remove the version pull request but leaves `casement --version` out of step with the source.
- Site commits from CI are signed with the deploy key. GitHub shows them as signed but unverified, because the key belongs to no user.
- The job runs on GitHub's `xcode-27` runner with Xcode 27.2, the same as CI. (It first ran on `macos-26`, whose Xcode 26.6 failed the universal build on the lint plugins.)
- No approval click, as chosen. The tag ruleset and environment rule are the guard.
- Secrets appear on the runner only after the build. This costs a two-phase run of the release script, and keeps a compromised build plugin from reading the keys while it runs. A process it leaves running could still read them; SwiftPM's plugin sandbox makes that harder.
- The site's `main` gets a ruleset blocking force pushes and deletion. Signed-commit and pull-request rules are left off, so the deploy key's push goes through.
- A release refuses to publish a version that isn't newer than the feed's.

Left to the builder as well: Gatekeeper's check on the runner, pinning the Xcode version, the job timeout, and pinning GitHub's SSH host key.
