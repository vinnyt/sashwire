# Menu bar items and self-updates

Date: 2026-12-04. Tickets: CAS-24 (login item), CAS-31 (sharing state,
kill switch, power assertion), CAS-32 (Install Command-Line Tool),
CAS-48 (Sparkle), CAS-49 (release script). Not in this round: CAS-50
(going public), CAS-54 (Homebrew).

## Why

The owner parked splits, the text menu and tile diffing, and chose to
finish the menu bar app and get updates working first. Updates are
published from the project's own site, `casement.homelab.digital`,
instead of the GitHub repo's Releases, so they work while the repo is
still private. Going public stays behind the security review.

## Goals

1. The menu has every item of the agreed sketch (main design, "Menu bar
   app"), plus "Open at Login".
2. Casement starts at login.
3. One menu item puts `casement` on the PATH.
4. Casement updates itself from `casement.homelab.digital`, never while
   anyone is connected over SSH.
5. One command on the owner's Mac builds, signs, notarizes and publishes
   a release.

## Non-goals

- Making the repo public, the Homebrew cask, a download link on the
  site's page.
- Release notes, delta updates, update channels (beta).
- Testing on an Intel Mac. The build is universal; nobody here has an
  Intel Mac to run it on.

## Anti-goals (failure even if it works)

- An update restarts the app while someone is connected, dropping their
  session.
- A release signed with a different identity or bundle identifier: every
  install loses its Screen Recording and Accessibility grants, and
  nobody can re-grant them over SSH.
- The update feed's address has to change later. Every installed copy
  has it built in; a new address strands them.
- A secret (notary password, Sparkle private key) in the repo, a log or
  the terminal.
- "Install Command-Line Tool…" replaces a file it didn't create, or edits
  the person's shell files.
- An update prompt on the Mac's screen that someone over SSH can't answer
  and that blocks something.

## Constraints

Everything in the main design's "Engineering practices" holds: Swift 6,
test-first, Swift Testing, 95% coverage per gated module, macOS APIs only
behind protocols we own, protocol version 1 unchanged.

- **Sparkle 2 is the only third-party dependency**, as the main design
  says. It comes through SwiftPM at an exact version. Only `CasementMac`
  and `CasementApp` import it; the rules for when to install live in
  `CasementAppCore` behind a seam and are tested there.
- **Releases are built on the owner's Mac, never in CI.** Secrets are
  read from the keychain only (`casement-notary` profile, Sparkle key
  account `org.vinnyt.casement`, see `docs/RELEASING.md`), never echoed.
  Tools run with a scrubbed environment, as `scripts/build_app.py` does.
- **Same identity, same identifiers:** Developer ID team `6M4Q9X8ZTT`,
  app `org.vinnyt.casement`, CLI `org.vinnyt.casement.cli`.
- **No entitlements, no provisioning profile.** The
  `persistent-content-capture` request (an Apple developer support case,
  sent 2026-11-30 from the Apple account, CAS-10) has no answer yet. v0.1.0
  ships without it. If Apple grants it, a follow-up adds the profile and
  entitlement to both `build_app.py` and the release script, so dev and
  release builds stay alike; the designated requirement doesn't change,
  so grants survive.
- Agents never install, launch or quit Casement.app; the controller
  does, with the owner's go.

## Approaches for where updates live (owner's pick: 1)

1. **In the site's repo.** The release script copies the zip and the
   feed into `casement-site/public/updates/`, commits and pushes; the
   site's push-to-deploy publishes them. Nothing new to run or secure,
   and every release is in git. About 6 MB of zip per release in that
   repo; a release goes live after the deploy (about a minute).
2. **Cloudflare R2 behind the site's Worker.** No zips in git and live
   at once, but a new bucket, Worker code and Cloudflare credentials on
   the release Mac.
3. **GitHub Releases (the original plan).** Doesn't work while the repo
   is private.

The feed's address, `https://casement.homelab.digital/updates/appcast.xml`,
is permanent. The zip links inside it are not, so the zips can move to
R2 later without breaking installed copies.

## Part 1: the menu

```
 ◉  (filled while sharing, hollow when idle)
 ┌─────────────────────────────────────┐
 │ Sharing 2 windows                   │
 │   Safari — "GitHub"   ssh 10.0.0.12 │
 │ ─────────────────────────────────── │
 │ Stop all sharing                    │
 │ ✓ Allow remote viewing              │
 │ Permissions: Screen ✓  Input ✓      │
 │ Set Up Casement…                    │
 │ ✓ Open at Login                     │
 │ Install Command-Line Tool…          │
 │ Check for Updates…                  │
 │ Quit Casement                       │
 └─────────────────────────────────────┘
```

- **Stop all sharing.** Enabled only while something is shared. Every
  share stops at once: held keys and buttons are released first (as for
  CAS-65's input stop), then the stream stops and the share leaves the
  menu. Each CLI gets `.internal` "Sharing was stopped at the Mac." and
  opens its picker with that notice, so the person can pick again. Esc
  there brings the same window back, as it does after any `.internal`
  error: the stop ends what is shown now, it doesn't refuse. To refuse
  everyone, the person at the Mac turns off remote viewing. (Making the
  stop hold until a fresh pick would need a new error code, a protocol
  change.)
- **Allow remote viewing.** A checkmark item, on by default, remembered
  across launches (user defaults), replacing `FixedSharingSettings`.
  Off: listing still works; show, launch and input get the existing
  `remoteViewingOff` reply (`.notAllowed`), and the CLI ends with that
  message, as it does today. Turning it off while windows are shown
  stops them the same way, with that reply.
- **Power assertion.** While anything is shared, the app holds a
  display-sleep assertion so the screen doesn't sleep and lock during a
  session; it releases it when the last share ends (main design,
  CAS-31). The rule (held exactly while the share count is above zero)
  is in `CasementAppCore`; the IOKit call is an adapter.
- **Open at Login.** A checkmark item showing `SMAppService.mainApp`'s
  status. The app registers itself once, on its first launch; after
  that only the person changes it. If macOS says the item needs
  approval, choosing it opens System Settings › Login Items.
- **Install Command-Line Tool…** Links `/usr/local/bin/casement` to the
  running bundle's `Contents/Helpers/casement`, after one macOS admin
  prompt, creating `/usr/local/bin` if it's missing.
  - It replaces only a symlink that points into a `Casement.app`; any
    other file there stops it with a message saying what's in the way.
  - It doesn't install when Homebrew's link (`/opt/homebrew/bin/casement`)
    is there, and says so.
  - Afterwards it says the tool works after you `ssh` in, and that for
    one-liners like `ssh <mac> casement` the person can add
    `export PATH="/usr/local/bin:$PATH"` to `~/.zshenv`, with a button
    that copies the line. It never edits that file itself.
  - The README gains the uninstall line (`sudo rm /usr/local/bin/casement`).
- **Check for Updates…** Sparkle's standard check, with its own window
  at the Mac. Installing still waits until nobody is connected.

## Part 2: updates

- **Info.plist:** `SUFeedURL` =
  `https://casement.homelab.digital/updates/appcast.xml`, `SUPublicEDKey`
  from `docs/RELEASING.md`, automatic checks on, automatic download and
  install on.
- **Checks every 5 minutes:** the app asks Sparkle for a background check
  every 5 minutes itself (owner's request, 2026-12-04), since Sparkle's
  own schedule never checks more often than once an hour.
- **When an update installs:** Sparkle downloads in the background. The
  app installs and relaunches only when no CLI is connected: not just
  when nothing is shared, since a relaunch would also cut off someone in
  the picker. If someone is connected, it waits and installs at the next
  moment nobody is, however long that takes. The same rule holds for an
  update found through "Check for Updates…". Automatic updates never ask
  anything at the Mac.
- The CLI ships inside the bundle, so it updates with the app. A
  `/usr/local/bin` link keeps pointing at the new copy.
- **Permissions after an update:** the grants are tied to the identifier
  and the Developer ID requirement, which don't change. The v0.1.1 check
  below confirms it (this is spike CAS-6's question).

## Part 3: the release script

`scripts/release.py`, tested like `build_app.py` (fake runner, no real
tools in tests), reusing its build, assemble and sign steps.

1. Refuse to run unless the tree is clean, `HEAD` is tagged `vX.Y.Z`, and
   `CasementVersion.release` is exactly `X.Y.Z`.
2. Universal release build (`arm64` and `x86_64`), assembled with
   Sparkle's framework in `Contents/Frameworks`.
3. Sign everything inside out with the Developer ID identity, hardened
   runtime and a secure timestamp. Verify the app and CLI against the
   code requirements they enforce on each other, as `build_app.py` does.
4. Zip (`ditto -c -k --keepParent`), notarize (`notarytool submit --wait`
   with the `casement-notary` profile), staple, zip again, and check
   Gatekeeper (`spctl -a -vv`: "Notarized Developer ID").
5. Sign the zip for Sparkle (`sign_update`, which comes with the SwiftPM
   artifact) and write the feed: one item, the newest release, with its
   version, minimum macOS, length and EdDSA signature.
6. Copy `Casement-X.Y.Z.zip` and `appcast.xml` into the site checkout's
   `public/updates/` (`--site`, default `../casement-site`), commit
   (signed) and push. Older zips stay.
7. Print the version and the zip's SHA-256 (for the Homebrew cask later).

`--dry-run` does steps 1–3, builds the zip and writes the feed into a
temporary folder, then stops: no notarization, no site commit, no push.

## Part 4: the site

- `public/updates/` holds `appcast.xml` and the zips.
- `robots.txt` disallows `/updates/`; the page links nothing there until
  the public release.
- The Worker serves the feed with a short cache lifetime so a new
  release is seen within minutes, and the zips as `application/zip`.

## Rollout

- **PR 1, the menu:** Part 1.
- **PR 2, updates:** Parts 2–3, the main design's feed address (it still
  says GitHub Releases), `docs/RELEASING.md`, and the README. The site
  change is its own commit in `casement-site`.
- **First release, v0.1.0,** run by the controller with the owner's go.
  Then **v0.1.1**, to prove an update installs itself and keeps the
  grants.

## Owner checks

1. The menu matches the sketch.
2. With a window shown over SSH, Stop all sharing: the CLI goes back to
   the picker with "Sharing was stopped at the Mac."; picking again
   works.
3. Turn off Allow remote viewing with a window shown: the CLI ends with
   the remote viewing message. `casement list` still works; `casement
   show TextEdit` is refused. Quit and reopen Casement: still off.
4. Open at Login: on after the first launch. Log out and in: Casement is
   running. Turn it off, quit and reopen: still off.
5. Install Command-Line Tool…: one password prompt; in a new `ssh`
   login, `casement --version` works without the export line.
6. Show a window and leave it longer than the display's sleep time: the
   screen stays on and unlocked.
7. v0.1.0: the zip from the site opens with no Gatekeeper warning.
   Installed over the dev build, both permissions are still ✓.
8. v0.1.1: with a CLI connected, Check for Updates… finds it but nothing
   restarts. Quit the CLI: Casement updates and relaunches;
   `casement --version` says 0.1.1; both permissions still ✓; typing
   works.

## Review focus

1. An update never relaunches the app while a CLI is connected, and
   still installs once nobody is.
2. The release can't go out under a different identity or identifier:
   the script verifies the code requirements before notarizing.
3. No secret reaches the repo, a log or the terminal; tools run with a
   scrubbed environment.
4. Install Command-Line Tool never replaces a file it didn't create, and
   the CLI run through the link still finds and starts its app.
5. Stop all sharing and remote viewing off release held keys and buttons
   before the stream stops.

## Left to the builder

- How the admin prompt is made, provided it works under the hardened
  runtime with no entitlements.
- How the menu's stop reaches each session's share.
- The Sparkle version (latest stable 2.x) and its signing details,
  following Sparkle's documentation for a non-sandboxed app.
- Whether the feed is written by our own code or Sparkle's
  `generate_appcast`, as long as it lists only the newest release.
- How the release bumps `CasementVersion.release` and back to `-dev`
  under the protected, squash-merged `main`, documented in
  `docs/RELEASING.md`.
- Whether dev builds check the feed at all.
- How the site commit gets the SSH agent for signing and pushing through
  the scrubbed environment (pass `SSH_AUTH_SOCK` alone, nothing else).
- Closing the socket before Sparkle relaunches, so nobody connects in
  the gap.

## Calls made without the owner (check these)

- Remote viewing switch and power assertion are in this round: both are
  in the agreed menu design and CAS-31, and neither is built (the
  switch exists in code but the menu has no item for it).
- "Idle" for updates means no CLI connected, not only nothing shared.
- Stop all sharing sends people back to their picker, where Esc brings
  the window back; remote viewing off ends their sessions with a
  message.
- The feed lists only the newest release, with no release notes.
- The update files are reachable by anyone with the address, but not
  linked or indexed until the public release.
- The build is universal.
- Open at Login is on by default, registered once; turning it off sticks.
