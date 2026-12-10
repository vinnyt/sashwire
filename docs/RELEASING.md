# Releasing

A `vX.Y.Z` tag on `main` releases version X.Y.Z. The tag is signed by
convention, but nothing checks the signature: the guard is the tag
ruleset, which lets only the repository admin push a `v*` tag. The Release
workflow (`.github/workflows/release.yml`) builds, signs and notarizes the
app, signs the update, and publishes it to the R2 bucket that
sashwire.homelab.digital serves updates from, and installed copies update
themselves. It also creates a GitHub release
with the zip on the repository's Releases page. The release script it
runs,
`scripts/release.py`, also runs on the owner's Mac, which stays the
fallback. v0.1.0 was released from the Mac; CI releases start with the
next tag.

This page covers the keys, the one-time setup on the Mac and in GitHub,
how to check signing still works, and how to release from CI or from the
Mac.

## Identities and keys

| What | Where it lives | Notes |
|---|---|---|
| Developer ID Application certificate | Owner's login keychain | Team `6M4Q9X8ZTT`. Sign every release with this same identity: macOS ties Screen Recording and Accessibility grants to it, so a different identity makes every user grant them again. |
| Notary credentials | Keychain profile `casement-notary` | Apple Account of the primary developer account, with an app-specific password named `casement-notary`. |
| Sparkle EdDSA private key | Login keychain, account `org.vinnyt.casement` | Signs update archives and the feed. **Back it up**: losing it means installed copies can never update again. |
| Sparkle EdDSA public key | `SUPublicEDKey` in the app's Info.plist | `lrUyB7L5xIw3PgqMQnQ6WX44bz2SMQm5OvlaaVPKPA8=` |
| Update bucket's R2 token | Login keychain, service `sashwire-r2`, accounts `access-key-id` and `secret-access-key` | Object Read & Write on the bucket `sashwire-updates` only. Publishes releases. |

Two keychain labels predate the rename to Sashwire and keep their old
names on purpose: the notary profile `casement-notary` and the Sparkle
key's account `org.vinnyt.casement`. They're labels in the owner's
keychain, read only by a release from the Mac (`NOTARY_PROFILE` and
`SPARKLE_ACCOUNT` in `scripts/release_sign.py`), and renaming them means
entering the secrets again. CI uses key files instead. The CI key made
on 2026-12-04 keeps its name too: the App Store Connect API key
`casement-ci`.

None of these ever go into the repository or a log. CI holds a copy of
the certificate, of the Sparkle key and of the R2 token, plus its own
notary key, only as secrets of the `release` environment (One-time CI
setup). The pre-commit hook and CI run gitleaks, and the hook refuses
`.p12`, `.p8`, `.pem`, `.key` and `.env` files.

## One-time setup on the Mac

1. **Notary credentials.** Create an app-specific password at
   [account.apple.com](https://account.apple.com) → Sign-In and Security →
   App-Specific Passwords, then store it (the tool prompts for it):

   ```sh
   xcrun notarytool store-credentials casement-notary \
       --apple-id <Apple Account> --team-id 6M4Q9X8ZTT
   ```

2. **Sparkle keys.** Download Sparkle's release archive from
   [GitHub](https://github.com/sparkle-project/Sparkle/releases), check its
   SHA-256 against the digest GitHub lists for the asset, then:

   ```sh
   Sparkle/bin/generate_keys --account org.vinnyt.casement
   ```

   It prints the public key for `SUPublicEDKey` and keeps the private key
   in the keychain. An existing key is reused, never overwritten.

3. **Back up the Sparkle private key** to a password manager, then delete
   the export. Export it into a new temporary folder, never into a
   checkout (the hook and `.gitignore` refuse the file name anyway):

   ```sh
   export_dir=$(mktemp -d)
   Sparkle/bin/generate_keys --account org.vinnyt.casement -x "$export_dir/sparkle-private-key.txt"
   # copy it into the password manager, then:
   rm -r "$export_dir"
   ```

   To restore on another Mac, write it to a new temporary folder the same
   way and use `-f "$export_dir/sparkle-private-key.txt"`.

4. **The update bucket's R2 token**, for a release from the Mac: the
   same token CI holds (One-time CI setup, Update bucket). `security`
   prompts for each value, so neither is echoed or kept in the shell
   history:

   ```sh
   security add-generic-password -s sashwire-r2 -a access-key-id -w
   security add-generic-password -s sashwire-r2 -a secret-access-key -w
   ```

   Then the ID of the Cloudflare account the bucket is in, which names
   its S3 URL (One-time CI setup, Update bucket), as a third
   `sashwire-r2` item. It isn't a credential, but no file in the
   repository holds it. `security` prompts for it too; `-U` replaces an
   item already there:

   ```sh
   /usr/bin/security add-generic-password -U -s sashwire-r2 -a account-id -w
   ```

   The commands below read it first, before the token is on disk, with
   `r2_account_id` (below), and go on only if that works; then they pass
   it to `release.py` as `--r2-account`, which checks it again without
   showing it.

   Whatever uses the token on the Mac reads it from a curl config,
   written from the keychain into a private folder and deleted once
   done. This shell function, for zsh or bash, writes it into the folder
   it's given. Each value goes from `security` straight into the file,
   never through a variable or the terminal. It fails when an item is
   missing (`pipefail`) or isn't lowercase hex of R2's lengths (32 and
   64), saying so without the value. macOS may ask whether `security`
   may read the items:

   ```sh
   r2_config() {
     (
       set -o pipefail
       umask 077
       {
         printf 'user = "' &&
           security find-generic-password -s sashwire-r2 -a access-key-id -w | tr -d '\n' &&
           printf ':' &&
           security find-generic-password -s sashwire-r2 -a secret-access-key -w | tr -d '\n' &&
           printf '"\n'
       } > "$1/r2.curlrc" &&
         grep -Eqx 'user = "[0-9a-f]{32}:[0-9a-f]{64}"' "$1/r2.curlrc"
     ) || { echo "The keychain's sashwire-r2 items hold no R2 token" >&2; return 1; }
   }
   ```

   And this one prints the account's ID. It fails, saying so without the
   value, when the item is missing or doesn't hold 32 lowercase hex
   digits:

   ```sh
   r2_account_id() {
     local id
     id=$(/usr/bin/security find-generic-password -s sashwire-r2 -a account-id -w) &&
       [[ $id =~ ^[0-9a-f]{32}$ ]] &&
       printf '%s\n' "$id" ||
       { echo "The keychain's sashwire-r2 account-id isn't 32 lowercase hex digits" >&2; return 1; }
   }
   ```

   Then try the token, now and whenever it changes. The smoke test puts,
   reads and deletes the scratch object `smoke-test`, which the site
   never serves, with the release's own requests, and touches nothing
   else:

   ```sh
   auth_dir=$(mktemp -d)
   r2_account=$(r2_account_id) &&
     r2_config "$auth_dir" &&
     python3 -I scripts/release.py --smoke-test --updates-auth "$auth_dir/r2.curlrc" \
       --r2-account "$r2_account"
   rm -r "$auth_dir"
   ```

   It prints `smoke test passed: …`, that the bucket refused a second put
   with `If-None-Match: *` (HTTP 412), that a put with `If-Match` and the
   object's ETag went through while one with another ETag was refused
   (HTTP 412), and whether the ETag of an object put in one request is
   its MD5. A failure names its step (`smoke put`, `smoke put again`,
   `smoke head`, `smoke put matching`, `smoke put stale`, `smoke get`,
   `smoke delete`, `smoke gone`) and reads as a release's request
   failures do (When a step fails, below). `smoke put again: the bucket
   replaced smoke-test despite If-None-Match: *` means the bucket doesn't
   honour the condition a release relies on to never replace a zip, and
   `smoke put stale: the bucket replaced smoke-test despite If-Match: …`
   the one it relies on to replace only the feed it checked; `smoke
   head` or `smoke get` failing with `the bucket answered without an
   ETag` means it gave nothing for `If-Match` to name. Don't release
   until any of these is understood. After a failure the script deletes
   `smoke-test` again;
   when `smoke put` finds it left by an earlier run, or `smoke delete`
   fails, delete it by hand with `s3` (When a step fails, below): `s3
   --request DELETE "$bucket/smoke-test"`.

## One-time CI setup

Done on 2026-12-04 with the commands below, recorded for reference and
for redoing it. They're shown with the renamed repositories, and with
the key names that were used. Every command takes its value from a file
or a prompt, so none is echoed or left in the shell history. Start in
this repository's checkout.

The guard on the keys is the `release` environment's tag rule together
with the tag ruleset: the environment gives its secrets only to a job
running for a `v*` tag, and only the repository admin can create, move or
delete a `v*` tag. So no branch or pull request reaches the secrets, and
neither does any other workflow except for a tag the admin pushed.

1. **The `release` environment** on sashwire. Its deployment rule admits
   only tags matching `v*`. It has no reviewers: a tag releases without
   an approval click.

   ```sh
   gh api -X PUT repos/vinnyt/sashwire/environments/release \
       -F 'deployment_branch_policy[protected_branches]=false' \
       -F 'deployment_branch_policy[custom_branch_policies]=true'
   gh api -X POST repos/vinnyt/sashwire/environments/release/deployment-branch-policies \
       -f name='v*' -f type=tag
   ```

2. **The tag ruleset "Protect release tags"** on sashwire. Only the
   repository admin role (`actor_id` 5) may create, move or delete `v*`
   tags. A tag pushed by a workflow's token starts no workflow anyway.

   ```sh
   gh api -X POST repos/vinnyt/sashwire/rulesets --input - <<'EOF'
   {
     "name": "Protect release tags",
     "target": "tag",
     "enforcement": "active",
     "conditions": {"ref_name": {"include": ["refs/tags/v*"], "exclude": []}},
     "rules": [{"type": "creation"}, {"type": "update"}, {"type": "deletion"}],
     "bypass_actors": [{"actor_id": 5, "actor_type": "RepositoryRole", "bypass_mode": "always"}]
   }
   EOF
   ```

3. **The ruleset "Protect main"** on sashwire-site. It blocks force pushes
   and deletion of `main`, with no bypass, so nothing rewrites the site's
   history. Releases no longer push there: they publish to the bucket
   (CAS-101).

   ```sh
   gh api -X POST repos/vinnyt/sashwire-site/rulesets --input - <<'EOF'
   {
     "name": "Protect main",
     "target": "branch",
     "enforcement": "active",
     "conditions": {"ref_name": {"include": ["~DEFAULT_BRANCH"], "exclude": []}},
     "rules": [{"type": "deletion"}, {"type": "non_fast_forward"}]
   }
   EOF
   ```

4. **The secrets**, all in the `release` environment:

   | Secret | What |
   |---|---|
   | `DEVELOPER_ID_P12` | base64 of a `.p12` holding only the Developer ID Application identity and the intermediate that issued it |
   | `DEVELOPER_ID_P12_PASSWORD` | that `.p12`'s password |
   | `NOTARY_API_KEY` | the App Store Connect API key `casement-ci` (team key, Developer access): the `.p8` file's contents |
   | `NOTARY_API_KEY_ID`, `NOTARY_API_ISSUER` | its key ID and issuer ID; not secret, kept with the key |
   | `SPARKLE_PRIVATE_KEY` | the Sparkle EdDSA private key, as `generate_keys -x` writes it |
   | `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY` | the update bucket's R2 token: its S3 access key ID and secret |
   | `R2_ACCOUNT_ID` | the Cloudflare account the bucket is in, which names its S3 URL; not a credential, a secret only so that logs mask it (Update bucket, below) |

   Every file goes into a private temporary folder, deleted at the end.
   Passwords are random and live only in files there. openssl and `gh`
   read them from those files (`file:`, standard input); `security`, which
   can't, gets them as `-P "$(cat …)"`. `GH_REPO` tells `gh` the
   repository, since the folder isn't the checkout:

   ```sh
   umask 077
   checkout=$PWD
   dir=$(mktemp -d) && cd "$dir"
   export GH_REPO=vinnyt/sashwire
   ```

   **Developer ID.** Export every identity in the login keychain (macOS
   asks for the login password once per private key), and unpack it:

   ```sh
   /usr/bin/openssl rand -base64 32 > pw_all
   /usr/bin/openssl rand -base64 32 > pw_out
   security export -k ~/Library/Keychains/login.keychain-db -t identities -f pkcs12 \
       -P "$(cat pw_all)" -o all.p12
   /usr/bin/openssl pkcs12 -in all.p12 -passin file:pw_all -nodes -out all.pem
   ```

   Keep the "Developer ID Application: … (6M4Q9X8ZTT)" certificate as
   `cert.pem` and the private key with the same `localKeyID` as `key.pem`.
   This prints only the certificate's subject:

   ```sh
   python3 -I - <<'EOF'
   import re
   pem = open("all.pem").read()
   bags = re.findall(
       r"Bag Attributes\n(.*?)(-----BEGIN (CERTIFICATE|PRIVATE KEY)-----\n.*?-----END \3-----\n)",
       pem, re.S)

   def key_id(head):
       match = re.search(r"localKeyID: ([0-9A-F ]+)", head)
       return match and match.group(1).strip()

   def subject(head):
       match = re.search(r"^subject=.*$", head, re.M)
       return match and match.group(0)

   leaf = re.compile(r"CN=Developer ID Application: .*\(6M4Q9X8ZTT\)")
   certs = [(head, block) for head, block, kind in bags
            if kind == "CERTIFICATE" and leaf.search(subject(head) or "")]
   assert len(certs) == 1, f"{len(certs)} Developer ID Application certificates"
   head, cert = certs[0]
   keys = [block for h, block, kind in bags if kind == "PRIVATE KEY" and key_id(h) == key_id(head)]
   assert len(keys) == 1, f"{len(keys)} keys with its localKeyID"
   open("cert.pem", "w").write(cert)
   open("key.pem", "w").write(keys[0])
   print(subject(head))
   EOF
   ```

   Then the intermediate that issued it. G1 and G2 share the name
   "Developer ID Certification Authority", so this matches the whole
   subject against the certificate's issuer:

   ```sh
   security find-certificate -a -c "Developer ID Certification Authority" -p > cas.pem
   issuer=$(/usr/bin/openssl x509 -in cert.pem -noout -issuer | sed 's/^issuer= *//')
   awk '/-----BEGIN CERTIFICATE-----/ { n++ } n { print > ("ca-" n ".pem") }' cas.pem
   for ca in ca-*.pem; do
       subject=$(/usr/bin/openssl x509 -in "$ca" -noout -subject | sed 's/^subject= *//')
       if [ "$subject" = "$issuer" ]; then cp "$ca" ca.pem; fi
   done
   /usr/bin/openssl x509 -in ca.pem -noout -subject
   ```

   The new `.p12` holds only those three. LibreSSL's defaults import into
   macOS keychains:

   ```sh
   /usr/bin/openssl pkcs12 -export -inkey key.pem -in cert.pem -certfile ca.pem \
       -name "Developer ID Application" -passout file:pw_out -out out.p12
   ```

   Test it in a throwaway keychain before uploading it: `find-identity`
   must list exactly one valid identity, and it must sign:

   ```sh
   /usr/bin/openssl rand -base64 32 > pw_test
   security create-keychain -p "$(cat pw_test)" "$dir/test.keychain-db"
   security import out.p12 -k "$dir/test.keychain-db" -f pkcs12 -P "$(cat pw_out)" \
       -T /usr/bin/codesign
   security set-key-partition-list -S apple-tool:,apple:,codesign: -s \
       -k "$(cat pw_test)" "$dir/test.keychain-db" > /dev/null
   security find-identity -v -p codesigning "$dir/test.keychain-db"
   cp /usr/bin/true true
   codesign --force --keychain "$dir/test.keychain-db" --sign "Developer ID Application" \
       --options runtime --timestamp=none true
   codesign --verify --strict true
   security delete-keychain "$dir/test.keychain-db"
   ```

   Then set both secrets. `gh` drops the password file's last newline,
   and openssl read only the line before it, so the two match:

   ```sh
   base64 -i out.p12 | gh secret set DEVELOPER_ID_P12 --env release
   gh secret set DEVELOPER_ID_P12_PASSWORD --env release < pw_out
   ```

   **Notary key.** In App Store Connect, Users and Access → Integrations →
   App Store Connect API → Team Keys, generate a key named `casement-ci`
   with Developer access. Download `AuthKey_<key ID>.p8` into the folder
   (Apple offers it once); the page shows the key ID and the issuer ID.
   Check that the key works, then set the secrets (`gh` prompts for the
   two IDs without echoing them):

   ```sh
   xcrun notarytool history --key AuthKey_*.p8 --key-id <key ID> --issuer <issuer ID>
   gh secret set NOTARY_API_KEY --env release < AuthKey_*.p8
   gh secret set NOTARY_API_KEY_ID --env release
   gh secret set NOTARY_API_ISSUER --env release
   ```

   **Sparkle key.** Export the key from the keychain, after checking that
   its public key is `SUPublicEDKey` (Identities and keys), with the
   `generate_keys` of Sparkle's release archive, checked as in One-time
   setup on the Mac, step 2. Not SwiftPM's copy in `.build`: a build's
   packages and plugins can change it, and this one writes the private
   key out.

   ```sh
   generate_keys="<Sparkle's release archive, unpacked>/bin/generate_keys"
   "$generate_keys" --account org.vinnyt.casement -p
   "$generate_keys" --account org.vinnyt.casement -x sparkle.key
   gh secret set SPARKLE_PRIVATE_KEY --env release < sparkle.key
   ```

   **Update bucket.** The bucket `sashwire-updates`, in the Cloudflare
   account in sashwire-site's `wrangler.jsonc`, holds the feed and the
   zips, flat: `appcast.xml`, `Sashwire-X.Y.Z.zip`. It has no public
   access, no r2.dev URL and no custom domain: the site's Worker serves
   `/updates/` from it, through its `UPDATES` binding. It was seeded with the files
   the site repository then had in `public/updates/`, byte for byte, and
   checked by SHA-256.

   In the Cloudflare dashboard, R2 → Manage API tokens, create a token
   with **Object Read & Write**, applied to `sashwire-updates` only. The
   page shows its S3 access key ID and secret once. Set both secrets,
   typing each at `gh`'s prompt, then keep both in the login keychain
   for releases from the Mac (One-time setup on the Mac, step 4):

   ```sh
   gh secret set R2_ACCESS_KEY_ID --env release
   gh secret set R2_SECRET_ACCESS_KEY --env release
   ```

   The account's ID (R2's overview page shows it) names the bucket's S3
   URL, `https://<account id>.r2.cloudflarestorage.com/sashwire-updates/`.
   It isn't a credential, but no file in this repository holds it. It is
   the secret `R2_ACCOUNT_ID` only so that GitHub masks it in every log
   line: a variable's value would show in each step's environment, and
   curl's errors can name the host. Set it, typing it at `gh`'s prompt,
   then keep it in the login keychain too (One-time setup on the Mac,
   step 4):

   ```sh
   gh secret set R2_ACCOUNT_ID --env release
   ```

   The R2 account step refuses it, before any key is on the runner,
   unless it is 32 lowercase hex digits; Release passes it to
   `release.py` as `--r2-account`.

   Then run the smoke test (One-time setup on the Mac, step 4).

   The Key files step refuses either token secret unless it is
   lowercase hex of R2's lengths (32 and 64), without showing it, then
   writes them into a curl config file only the runner's user can read;
   `release.py` hands curl its path (`--updates-auth`), and only curl
   reads it.

   Releases used to push to sashwire-site with a deploy key
   ("casement release CI (write)", id 172134949) held as the secret
   `SITE_DEPLOY_KEY`. Any push there runs Workers Builds with the
   account's build token, which every Worker in the account shares.
   Once releases publish to the bucket, delete both:

   ```sh
   gh repo deploy-key delete 172134949 --repo vinnyt/sashwire-site
   gh secret delete SITE_DEPLOY_KEY --env release --repo vinnyt/sashwire
   ```

   An API key made later may use a `sashwire` name: that name is a label
   only.

   Then delete every file and the folder. On current macOS, `rm -P` no
   longer overwrites; the folder was private throughout:

   ```sh
   cd "$checkout"
   rm -P "$dir"/* && rmdir "$dir"
   unset GH_REPO
   ```

## Check that signing and notarization work

Build any small app bundle, then:

```sh
codesign --force --options runtime --timestamp \
    --sign "Developer ID Application: <name> (6M4Q9X8ZTT)" Hello.app
ditto -c -k --norsrc --keepParent Hello.app Hello.zip
xcrun notarytool submit Hello.zip --keychain-profile casement-notary --wait
xcrun stapler staple Hello.app
spctl -a -vv Hello.app   # expect: accepted, source=Notarized Developer ID
```

Last verified 2026-11-30 with a universal hello-world app: notarization
accepted, ticket stapled, Gatekeeper `accepted, source=Notarized Developer ID`.

## Dev builds

```sh
python3 -I scripts/build_app.py [--configuration debug|release] [--install]
```

Builds `sashwire` and `SashwireApp` for this Mac's architecture and
assembles `build/Sashwire.app` (`--output DIR` to change it), with the CLI
at `Contents/Helpers/sashwire`. Both are signed with the Developer ID
Application identity found in the default keychain search list, with the
hardened runtime and no entitlements, but not timestamped
(`--timestamp=none`), so rebuilds work offline, and with no update feed,
so they never update themselves. The script then checks both against the
code requirements the app and the CLI enforce on each other. Those take
only a Developer ID Application certificate, not an Apple Development
one. The app also refuses a CLI that runs without the hardened runtime,
or that has the `get-task-allow`, `disable-library-validation` or
`allow-dyld-environment-variables` entitlement; the script signs with
the runtime and no entitlements. Tools run with a scrubbed
environment. Release builds (below) are universal, timestamped and name
the feed, which they read only when it's signed.

`--install` quits a running Sashwire, replaces `~/Applications/Sashwire.app`
and opens it. The Screen Recording grant survives rebuilds: macOS ties it
to the identifier `org.vinnyt.sashwire` and the Developer ID designated
requirement, which stay the same. Grant it once, at the Mac itself; macOS
never asks over SSH.

Contributors sign with their own Developer ID: change `TEAM_ID` in
`scripts/build_app.py`, and `teamID` and the two requirements in
`CodeRequirements` (SashwireCore), together; `scripts/test_build_app.py`
checks that they agree. [CONTRIBUTING.md](../CONTRIBUTING.md) has the
steps.

## Releasing from CI

`main` is protected and squash-merged, so a release takes two pull
requests and a tag:

1. A pull request, "set version X.Y.Z", sets `SashwireVersion.release` to
   `X.Y.Z`; squash-merge it.
2. Serve the two jobs, in a Terminal window of its own:
   `caffeinate -i /Library/Developer/CommandLineTools/usr/bin/python3 -I -S /opt/sashwire-runner-scripts/runner_session.py serve`
   *(admin password)*, as in [RUNNER.md](RUNNER.md), Running it for a
   release. It asks GitHub for one just-in-time runner per job, each of
   which takes one job, and runs them in turn as `sashwire-runner`, the
   runner's own user, in a session of its own. The `build` and `release`
   jobs each stop at their first step unless they run so (Runner user,
   below). They ask for the label `sashwire-release`, which only those
   runners carry: until the runner's user is set up (RUNNER.md, Setting
   it up), the jobs wait for one, and GitHub fails them after 24
   hours.
3. Tag the merge commit, signed, and push the tag. Only the repository
   admin can push a `v*` tag.

   ```sh
   git switch main && git pull --ff-only
   git tag -s vX.Y.Z -m "Sashwire X.Y.Z"
   git push origin vX.Y.Z
   ```

4. The push starts the Release workflow. Follow it with
   `gh run list --workflow release.yml` and `gh run watch <run id>`.
   Once it passes,
   `https://sashwire.homelab.digital/updates/appcast.xml` lists X.Y.Z (its
   Live feed step waits for that), and `gh release view vX.Y.Z` shows the
   GitHub release.
5. Once the `release` job has passed or failed, `runner_session.py`
   ends by itself. `github-release` runs on GitHub's runner. A failed
   release that you re-run needs serving again: `--jobs 1` when only
   `release` runs again (`gh run rerun <run id> --failed` after a
   `release` failure).
6. A pull request sets `SashwireVersion.release` to `X.Y.(Z+1)-dev`.

### What the jobs do

The `build` and `release` jobs run on the owner's Mac (a self-hosted
runner, [RUNNER.md](RUNNER.md)) as `sashwire-runner`, a standard user of
its own, with Xcode 27.2 and read-only access to the repository. No key is on the runner while SwiftPM runs, since its
build plugins could read it: `build` builds with no environment and no
secret, and only `release`, in the `release` environment, gets the keys.
`release` checks the tag out again, runs no SwiftPM and builds
nothing, so no package code: it fetches Sparkle's `sign_update` from
Sparkle's own archive, pinned by SHA-256 (`scripts/sparkle_tools.py`),
and signs only the archive whose SHA-256 `build` recorded. `build`'s
plugins, sandboxed as they are, can still write the per-user temporary
and cache folders, where xcrun keeps its lookup cache and Swift its
module cache. So both jobs set `xcrun_nocache=1`: xcrun, and the
tools in `/usr/bin` that run through it (`python3`, `git`, `strip`),
skip that cache, and each lookup runs `xcodebuild -find` instead, which
still reads Xcode's per-user caches (Known limit 16 in
[SECURITY-MODEL.md](SECURITY-MODEL.md)). `verify_sparkle.swift` gets a
new module cache in the release's work folder, in the home folder,
which plugins can't write.

The split doesn't keep all that `build` leaves behind from meeting the
keys. Each job gets a runner of its own, unpacked afresh and root's,
whose credentials take that job alone. When a job ends, the runner stops
every process that still carries its `RUNNER_TRACKING_ID`, which every
tool `release.py` runs keeps. `build`'s last step stops the job's
processes that lost it but name a file in the checkout in their
arguments, as `swift build` does through `--scratch-path`, and
`.build`'s plugins. Then `runner_session.py` boots out the runner
user's launchd domain, stops every process the user still runs, and
starts no job while one comes back within 11 seconds; then, as that
user, it empties the user's home, but for the release work folders, and
its temporary and cache folders, so SwiftPM's caches or a
`~/.gitconfig` that `build` leaves don't reach `release`. What it
leaves elsewhere (`/tmp`, `/Users/Shared`, the per-user folder next to
those two) stays. And the runners take whichever jobs wait: another
tag's `build` may run between the two jobs. All of it runs as the
runner's own user, so it can meet `release`'s keys, but not the owner's
keychains, SSH keys or home, nor anyone else's (Known limit 16 in
[SECURITY-MODEL.md](SECURITY-MODEL.md)).

No action runs while a key is on the runner. Releases run one at a time: a tag pushed during a
release waits, and a running release is never cancelled. GitHub keeps
only one waiting run per concurrency group, though, so a third tag
cancels a second one that is still waiting: push one tag at a time.

`build`, for at most 40 minutes:

1. **Runner user** stops the job unless it runs as `sashwire-runner`
   ([RUNNER.md](RUNNER.md)), a standard user (in none of `admin`,
   `wheel`, `operator`) whose HOME is `/Users/sashwire-runner`, which it
   can list; in launchd's session or one of its own, not another user's
   login session; and unable to list or enter any person's home (each
   user's from UID 501 up, or in `/Users`). It runs each tool by its
   absolute path, before the checkout, so nothing of the repository's
   runs as anyone else, and it names no user or path but
   `sashwire-runner`'s. The job's later steps that always run, such as
   **Stop build processes** and **Clean up**, run only once it has
   passed.
2. **Checkout** of the tag, with full history and no credentials.
3. **Tag on main** stops unless the tagged commit is on `origin/main`.
4. **Toolchain and packages** checks that the job's Xcode
   (`DEVELOPER_DIR`) is 27.2, as CI's is on GitHub's runner
   (`macos-26`'s Xcode 26.6 fails the universal build), prints the Xcode
   and Swift versions, and resolves the packages.
5. **Build** runs `release.py --build-only`: it checks the clean tree and
   the tag against the version, and builds the universal app, unsigned.
   Then it archives only what `--prebuilt` takes from SwiftPM's bin
   folder, both executables and `Sparkle.framework`, into
   `sashwire-build.tar` outside `.build`, and records the archive's
   SHA-256 as the job's output.
6. **The upload** puts the archive into an artifact named `build`, kept
   for 7 days.
7. **Stop build processes** runs last, even after a failure or a cancel.
   First it stops unless `GITHUB_WORKSPACE` is an absolute path at least
   two folders deep, in ASCII letters, digits, `.`, `_`, `-` and `/`
   only, with no empty, `.` or `..` folder, not the home folder or above
   it; a git checkout reached through no symbolic link; and checked out
   at `GITHUB_SHA`, the tagged commit, which the checkout step checks
   out. `/` would match every process, a newline would make the search
   look for two strings, and through a link it would find nothing. Then
   it catches the job's processes that lost `RUNNER_TRACKING_ID`: those
   of the runner's user whose arguments name a file in the checkout
   (`ps -U`, the path matched as a fixed string), leaving out its own
   shell and that shell's parent. It sends them TERM, gives them 10
   seconds, then sends KILL. Nothing is picked by name, so the owner's
   Xcode, editors and other checkouts are left alone. If any is still
   listed, the job fails and `release` doesn't start. Everything that
   kept the variable is the runner's to stop when the job ends: on the
   first real release, read `build`'s **Complete job** log, where
   `Terminate orphan process: pid (…) (…)` lines, under `Cleaning up
   orphan processes`, name each process it stopped.

`release`, once `build` passed, for at most 90 minutes:

1. **Runner user**, as in `build`.
2. **Checkout** of the same commit, as in `build`.
3. **Toolchain and Gatekeeper** checks Xcode 27.2 again, reading the
   version from `Xcode.app/Contents/version.plist`: this job runs no
   SwiftPM and builds nothing. It stops if Gatekeeper's assessments
   are off on the runner, because the release's Gatekeeper check would
   then fail after notarization.
4. **The download** of the `build` artifact into the runner's temporary
   folder, which the runner empties when a job starts.
5. **Built app** stops unless the archive's SHA-256 is the one `build`
   recorded, then unpacks it into a new folder. It stops unless
   `SashwireApp` and `sashwire` are regular files there and
   `Sparkle.framework` a folder, none of them a link. This runs before
   any key is on the runner. It shows the archive is unchanged from when
   `build` hashed it to this check; not that the build itself was sound,
   nor that the unpacked folder stays so: a process running as the
   runner's user could still change it before `release.py` signs it.
6. **Sparkle tools** runs `scripts/sparkle_tools.py` into a new folder,
   readable only by the runner's user, in the runner's temporary folder.
   With `/usr/bin/curl`, over HTTPS only, it downloads the archive
   SwiftPM itself fetches for Sparkle at the version `Package.resolved`
   pins: `Sparkle-for-Swift-Package-Manager.zip`, from Sparkle's GitHub
   release. It stops unless the archive's SHA-256 is the one the script
   pins, before unpacking anything; writes only `bin/sign_update` from
   it; and stops unless `codesign` finds that tool's signature intact
   and `sign_update`'s own. Sparkle signs it ad hoc, with no team ID, so
   the script pins its code directory hashes. This runs before any key
   is on the runner, and replaces `swift package resolve`, which
   compiles and runs the packages' manifests and reads the caches other
   jobs write as the same user. A Sparkle update needs the pins in the
   script updated with it: `scripts/test_sparkle_tools.py` fails until
   `SPARKLE_VERSION` is
   `Package.resolved`'s Sparkle, and, in CI, until `TOOL_REQUIREMENT` is
   the requirement of the `sign_update` SwiftPM fetched for it
   (`codesign -d -r- sign_update`). Update `ARCHIVE_SHA256` with them,
   to the checksum in Sparkle's `Package.swift` at that version, or this
   step refuses the archive.
7. **Work folder** makes `.sashwire-release-work` in the runner user's
   home, `/Users/sashwire-runner/.sashwire-release-work`, readable only
   by the runner's user, if it isn't there. Release sets it as `release.py`'s
   `TMPDIR`, where it makes its work folder: in the home folder, which
   `build`'s plugins can't write, unlike the user's temporary folder, and
   kept when the job ends, unlike the runner's, so a failed release can
   be finished by hand (Reading a failure, below).
8. **R2 account** stops unless the secret `R2_ACCOUNT_ID`, the
   Cloudflare account the bucket is in, is 32 lowercase hex digits
   (`Secret R2_ACCOUNT_ID isn't 32 lowercase hex digits`), never showing
   it. It names the bucket's S3 URL; no file in the repository does.
   This runs before any key is on the runner.
9. **Keychain** first stops any Swift Build or Xcode build service the
   runner's user still runs (`SWBBuildService`, `XCBBuildService`),
   which could otherwise read the keys. The owner's own Xcode runs as
   another user: the job can't signal it (`pkill` may log `Operation not
   permitted`), and it can't read the runner user's key files. Then it
   imports
   the Developer ID identity into a temporary keychain with a random
   password, first in the search list. Only codesign may use the key,
   so nothing prompts.
10. **Key files** writes the notary key, the Sparkle key and a curl config
    holding the update bucket's R2 token (`user = "ID:SECRET"`) to files
    only the runner's user can read. It first refuses an R2 secret that
    isn't lowercase hex of its length: `Secret NAME isn't N lowercase hex
    digits`. The shell's own `printf` writes them,
    so no key is on a command line.
11. **Release** runs `release.py --prebuilt <unpacked folder>
    --updates-auth <curl config> --r2-account <account id>`, with the
    `R2_ACCOUNT_ID` secret, the key files' paths, the two IDs,
    `--sign-update` naming the tool Sparkle tools fetched, `--keychain`
    naming the temporary keychain, and `--published` naming the folder
    the upload takes, with `TMPDIR` set to Work folder's. It runs the
    release preflight, the bucket's checks included, checks the tool's
    signature again, as it does just before each use (step `sparkle
    tools`), and stops early, naming the file, if a key file or the
    keychain is missing. Then it does everything a Mac
    release does except the build: it assembles and signs the app from
    the unpacked folder, and signs the zip and then the feed with the
    Sparkle key file. It refuses to publish a feed that isn't signed (step
    `sign feed`), or a zip or feed whose signature doesn't verify with the
    key installed copies hold (step `verify signatures`). With
    `--no-wait`, it stops once the feed is in the bucket and both files
    are copied to `--published`.
    It finds and signs with the identity in the temporary keychain only:
    another keychain in the search list may hold the same identity (the
    owner's login keychain did, when the runner ran as the owner), and
    searching both counts it more than once (`expected one Developer ID
    Application identity … found 4`).
12. **Clean up** always runs, even after a failure or a cancel, once
    Runner user has passed. It deletes the keychain and removes the key
    files and the curl config.
13. **Live feed** runs `release.py --wait-live --published <folder>`, once
    the keys are gone: it waits up to 10 minutes for the site to serve the
    feed the release copied there (step `live feed`), as a Mac release
    does. It needs no token: it fetches the feed's public URL.
14. **The upload**, once the steps before it passed, puts that folder,
    `Sashwire-X.Y.Z.zip` and the signed `appcast.xml` as the release
    published them and nothing else, into an artifact named `release`,
    kept for 7 days.

Steps 8 to 11 each stop first if one of their secrets is empty:
`Secret NAME is empty or not set`.

Then the `github-release` job, on GitHub's `ubuntu-24.04` runner rather
than the Mac, downloads that artifact
and runs `gh release create vX.Y.Z Sashwire-X.Y.Z.zip appcast.xml
--verify-tag --generate-notes`, titled "Sashwire X.Y.Z": the release
keeps a lasting copy of the signed feed (If the bucket's feed can't be
read, below). The notes start with the
zip's SHA-256 and say that installed copies update themselves from
sashwire.homelab.digital. It has no environment and no secret: its only
credential is the job's own token, the only one in the workflow that may
write to the repository (to create the release).

### Reading a failure

The run's page names the failed job and step. Nothing is published
until the Release step's `upload zip` succeeds, and installed copies see
nothing new until its `upload feed` does. The key files, the curl config
and the published folder are in the runner's temporary folder, which
the runner empties at the start and end of every job, and which
`runner_session.py` deletes with the runner folder after it. `release.py`'s
work folder (`release: work files are in …` after a failure) stays in
the runner user's home, in `/Users/sashwire-runner/.sashwire-release-work`
(Work folder, above), which you can't open; it holds no key. To finish
by hand from it, copy its files to a folder of yours, as the runner's
user, before serving another release, whose jobs could change it:

```sh
sudo /Library/Developer/CommandLineTools/usr/bin/python3 -I -S /opt/sashwire-runner-scripts/runner_session.py work copy sashwire-release-XXXXXXXX "$HOME"   # (admin)
```

It prints the copy's path, `~/.sashwire-release-work/sashwire-release-XXXXXXXX`:
that is `<work>` in When a step fails, below. `work list` lists CI's
work folders, and once a release is live, `work delete NAME…` deletes
its folder there, and `rm -r` your copy (RUNNER.md, Release work
folders). So, unless a bullet says otherwise,
fix the cause and re-run. Re-running the failed jobs (`gh run rerun <run
id> --failed`) runs `release` again on the build `build` uploaded, while
its artifact is kept (7 days); re-running all jobs (`gh run rerun <run
id>`) builds again. Either notarizes afresh.

- **Runner user:** the job isn't running as `sashwire-runner`, a
  standard user with its own HOME, in a session of its own, unable to
  open any person's home (the error says which). Nothing was checked out
  and nothing ran with a key. Serve the jobs with `runner_session.py`
  as RUNNER.md says; close any home it names (RUNNER.md, Setting it up,
  step 2); run the check (step 5), which names each home the runner's
  user can open; and re-run.
- **Tag on main:** the tag isn't on `main`. Nothing ran with a key.
  Delete the tag (`git tag -d vX.Y.Z`, `git push origin
  :refs/tags/vX.Y.Z`) and tag the merge commit.
- **Toolchain and packages, Toolchain and Gatekeeper:**
  `This runner's Xcode is …` means Xcode.app on the runner isn't 27.2
  (see RUNNER.md); in `release`, `plutil` saying `version.plist`
  couldn't be opened means there is no Xcode.app at all. If
  Gatekeeper's assessments are off on the runner, turn them back on.
- **Build:** `release.py` names its failed step (`release: <step>:
  <reason>`): a dirty tree, a tag that doesn't match
  `SashwireVersion.release`, or a build error. Nothing was signed.
- **`build`'s upload, `release`'s download, Built app:** nothing ran with
  a key. A download that finds no artifact `build` comes after its 7
  days: re-run all jobs. `The build artifact's SHA-256 is …, not … as
  built` means the archive `release` downloaded isn't the one `build`
  made; `The build job recorded no SHA-256 for its artifact` means
  `build`'s output didn't reach `release`. Don't re-run `release` alone
  then: find out what changed it, and re-run all jobs. `The build
  artifact's NAME isn't a regular file` (or `isn't a folder`) means
  `build` itself archived a link or the wrong kind of file: find out why
  before re-running all jobs.
- **Sparkle tools:** nothing ran with a key. `sparkle_tools` names its
  failed step (`sparkle_tools: <step>: <reason>`).
  `download: /usr/bin/curl exited with status N`, with curl's own line,
  is the network or GitHub: re-run the failed jobs. `checksum:
  Sparkle-for-Swift-Package-Manager.zip's SHA-256 is …, not … as
  pinned; nothing was unpacked` means GitHub served other bytes than
  the archive Sparkle published for that version, and `signature: …
  isn't Sparkle X.Y.Z's sign_update` that the tool in it isn't the one
  pinned. Don't re-run then: compare the archive with the checksum in
  Sparkle's `Package.swift` at the version `Package.resolved` pins, and
  find out what changed. `tools folder: … File exists` means the folder
  was there before the step, which the runner's fresh temporary folder
  rules out: find out what made it.
- **Stop build processes:** after its three `GITHUB_WORKSPACE` errors,
  nothing was listed or signalled. If an earlier step failed before the
  checkout finished, read that step's error first: this one follows
  from it. `GITHUB_WORKSPACE (…) isn't a checkout this step can safely
  search for` means the runner gave the job a checkout path that could
  match other processes, or that holds a character outside ASCII
  letters, digits, `.`, `_`, `-` and `/`. `GITHUB_WORKSPACE (…) goes
  through a symbolic link` means a folder on the work folder's path is
  a link. For either, check the runner's work folder (RUNNER.md) before
  re-running all jobs. `GITHUB_WORKSPACE (…) isn't checked out at
  GITHUB_SHA (…)` means the checkout isn't the tagged commit: a step
  moved it, or the checkout step changed. Find out which before
  re-running all jobs. `Build processes are still running (PID and
  arguments):`, followed by their lines, means a process naming the
  checkout was still listed after TERM and KILL: one stuck in the
  kernel, or one started again meanwhile. Nothing ran with a key. Find
  out from its arguments what it is and what starts it, stop it, and
  re-run all jobs.
- **R2 account:** `Secret R2_ACCOUNT_ID is empty or not set`, or `…
  isn't 32 lowercase hex digits`: set the secret again (One-time CI
  setup, Update bucket). No key was on the runner yet.
- **Keychain, Key files:** `Secret NAME is empty or not set` means that
  secret is missing from the `release` environment: set it again
  (One-time CI setup). `security import` fails when the `.p12` or its
  password is wrong.
- **Release:** `release.py`'s stderr, read as on the Mac (When a step
  fails, below). The work folder it names is on the runner's Mac.
  - `sparkle tools: … isn't Sparkle X.Y.Z's sign_update` or `… isn't an
    executable file`: the tool Sparkle tools checked changed or went
    away before the release used it, in the same job. Nothing was
    published, but a key was on the runner: find out what changed it
    before re-running.
  - Up to `verify signatures`, nothing was published. A notarization
    that isn't accepted shows notarytool's lines with the submission
    `id`. Submissions belong to the team, so the Mac reads Apple's reasons:
    `xcrun notarytool log <id> --keychain-profile casement-notary`.
  - A request to the bucket that fails (at `bucket`, `bucket recheck`,
    `upload zip`, `check zip` or `upload feed`) names itself: `GET
    appcast.xml: curl exited with status N` with curl's own line below
    it, or `… the bucket answered HTTP 403 (AccessDenied)`. 401, 403 and
    codes such as `InvalidAccessKeyId` or `SignatureDoesNotMatch` mean
    the token is wrong, revoked or not scoped to `sashwire-updates`: set
    `R2_ACCESS_KEY_ID` and `R2_SECRET_ACCESS_KEY` again (One-time CI
    setup). At `bucket` or `bucket recheck`, nothing was published:
    re-run.
  - When `bucket` or `bucket recheck` finds `Sashwire-X.Y.Z.zip is in
    the bucket`, or `upload zip` finds it `already in the bucket`, that
    version is out (from the Mac, or a run whose upload went through).
    Stop, and release `X.Y.(Z+1)` if needed.
  - `the bucket's appcast.xml lists A.B.C; X.Y.Z is not newer` (at
    `bucket` or `bucket recheck`): the bucket already has A.B.C, so
    X.Y.Z would move installs back. Nothing was published. Cut a new
    version instead: a new "set version" pull request above A.B.C, and a
    new tag.
  - From `upload zip` on, finish from the Mac rather than re-run: a re-run
    refuses once the zip is in the bucket. When a step fails, below, says
    how to finish from each step, with the files in your copy of the work
    folder (above),
    including `upload feed: the bucket's appcast.xml changed since the
    recheck`, which means something else put a feed meanwhile.
  - `published files`: the release is out, but its copy for the upload
    failed, so Live feed and github-release didn't run. Check the live
    feed, then add the GitHub release by hand (both below).
  - When the bucket's feed can't be read, see below.
- **Live feed:** the release is out, but the site didn't serve the new
  feed within 10 minutes, so the upload and github-release didn't
  run. Read it as on the Mac (When a step fails, below), then add the
  GitHub release by hand (below). A re-run would refuse, since the zip
  is published.
- **Clean up or the upload:** the release itself passed if the Release
  step did. A re-run would refuse, since the zip is published, so add the
  GitHub release by hand (below). A failed Clean up also skips Live feed,
  so check that the site serves the new feed from the Mac: `curl -fsS
  https://sashwire.homelab.digital/updates/appcast.xml | grep
  sparkle:version` must print X.Y.Z.
- **github-release:** the version is out; only the GitHub release is
  missing. Re-run the failed job (`gh run rerun <run id> --failed`): the
  artifact stays for 7 days. After that, or when there is no artifact,
  make it by hand from the published zip and feed, while the feed still
  lists X.Y.Z:

  ```sh
  curl -fsSLO https://sashwire.homelab.digital/updates/Sashwire-X.Y.Z.zip
  curl -fsSLO https://sashwire.homelab.digital/updates/appcast.xml
  grep -c '<sparkle:version>X.Y.Z</sparkle:version>' appcast.xml
  gh release create vX.Y.Z Sashwire-X.Y.Z.zip appcast.xml --verify-tag \
      --title "Sashwire X.Y.Z" --generate-notes \
      --notes "SHA-256: $(shasum -a 256 Sashwire-X.Y.Z.zip | cut -d ' ' -f 1)"
  ```
- **The fix needs a code change:** nothing was published, so move the
  tag. Delete it (`git tag -d vX.Y.Z`, `git push origin
  :refs/tags/vX.Y.Z`), merge the fix, then tag the new merge commit and
  push the tag, which starts a new run.
- **Timed out or cancelled:** Clean up still runs. A notarization may go
  on at Apple; that's harmless, as the next run submits again. Before
  re-running, check whether
  `https://sashwire.homelab.digital/updates/appcast.xml` already lists
  X.Y.Z: a cancel during `upload feed` may have published it, and then
  only the GitHub release is left to add by hand (above). If it doesn't,
  but `curl -fsI
  https://sashwire.homelab.digital/updates/Sashwire-X.Y.Z.zip` finds the
  zip, a cancel during `upload zip` or `check zip` put it: finish from
  the Mac (When a step fails, below).

## Releasing from the Mac (fallback)

When CI can't release (GitHub Actions down, a runner problem), release
the pushed tag from the owner's Mac with the same script and the keys in
its keychain. The tag push also started the Release workflow: whichever
publishes first wins, and the other publishes nothing. It finds the zip
already in the bucket, or the bucket refuses its upload (`If-None-Match:
*`). When the Mac publishes, the script makes no GitHub release: add it
by hand, as for a failed github-release job (Reading a failure, above).

The release takes the same two pull requests and tag as from CI:

1. A pull request sets `SashwireVersion.release` to `X.Y.Z`; squash-merge
   it.
2. Tag the merge commit, signed, and push the tag:

   ```sh
   git switch main && git pull --ff-only
   git tag -s vX.Y.Z -m "Sashwire X.Y.Z"
   git push origin vX.Y.Z
   ```

3. At the tag, with a clean tree, build as CI's `build` job does, with
   no key, token or Sparkle tool on disk. It prints SwiftPM's bin
   folder:

   ```sh
   bin=$(xcrun_nocache=1 /usr/bin/python3 -I scripts/release.py --build-only)
   ```

   Then, in the same shell, release what it built as CI's `release` job
   does: read the bucket's account from the keychain (`r2_account_id`,
   One-time setup on the Mac, step 4), fetch Sparkle's `sign_update`
   (`scripts/sparkle_tools.py`, which prints its path) into a private
   folder in your home folder, write the bucket's token into a curl
   config in the same folder (`r2_config`, same step), release, then
   delete the folder:

   ```sh
   work_root="$HOME/.sashwire-release-work"
   mkdir -p -m 700 "$work_root"
   auth_dir=$(mktemp -d "$HOME/.sashwire-release.XXXXXX")
   r2_account=$(r2_account_id) &&
     sign_update=$(xcrun_nocache=1 /usr/bin/python3 -I scripts/sparkle_tools.py "$auth_dir/sparkle") &&
     r2_config "$auth_dir" &&
     TMPDIR="$work_root" xcrun_nocache=1 /usr/bin/python3 -I scripts/release.py \
       --prebuilt "$bin" --updates-auth "$auth_dir/r2.curlrc" --r2-account "$r2_account" \
       --sign-update "$sign_update"
   rm -r "$auth_dir"
   ```

   SwiftPM's plugins, sandboxed as they are, can write the temporary
   and cache folders while the build runs, but not your home folder:

   - The token and `sign_update` are written only once the build is
     done, and in your home folder. The release still checks
     `sign_update` just before each use. Never pass SwiftPM's copy in
     `.build/artifacts`, which the release refuses: a build's packages
     and plugins can change it.
   - `xcrun_nocache=1` makes xcrun, and `/usr/bin/python3`, `git` and
     the other tools in `/usr/bin` that run through it, skip xcrun's
     lookup cache, which is in the temporary folder.
   - `TMPDIR` puts the release's work folder (`<work>` below) in your
     own `~/.sashwire-release-work` (CI's is in the runner user's home),
     where it stays once the token is gone: finishing a step by hand
     (When a step fails, below) needs it, and writes the config again
     the same way. Delete old `sashwire-release-*` folders there once
     their release is live: `rm -r
     ~/.sashwire-release-work/sashwire-release-XXXXXXXX`.

4. A pull request sets `SashwireVersion.release` to `X.Y.(Z+1)-dev`.

`scripts/release.py` refuses to start unless:

- the tree is clean, `HEAD` is tagged `vX.Y.Z` and
  `SashwireVersion.release` is exactly `X.Y.Z`;
- the curl config (`--updates-auth`) is a file only its owner may read
  or write (mode 600), and `--r2-account` is 32 lowercase hex digits;
- the bucket has no `Sashwire-X.Y.Z.zip` yet: a released version is never
  replaced;
- the bucket's feed, if there is one, lists only older versions: installs
  never go back (If the bucket's feed can't be read, below), and comes
  with a strong ETag (not `W/…`), which the feed's put names;
- `--published DIR`, if given, names nothing yet: the release makes the
  folder, so it holds only what this release published;
- `--sign-update` names an executable file, not a link and not in
  `.build`, whose code signature `codesign` still finds to be Sparkle's
  `sign_update`, as `sparkle_tools.py` pins it (step `sparkle tools`).

Then it:

- builds `arm64` and `x86_64`, assembles the bundle with the update feed
  (`SUFeedURL`, automatic checks, asking first), signs it with a secure
  timestamp, and checks it against the code requirements the app and the
  CLI enforce on each other. Before signing, it strips the executables'
  debug symbols (`strip -S`), which name this Mac's folders, and refuses
  an executable that still holds the checkout's or the home folder's path
  (step `paths`);
- zips it, notarizes the zip (`casement-notary`), staples the app, zips it
  again, and checks that Gatekeeper reports
  `source=Notarized Developer ID`. Each zip leaves out resource forks
  and extended attributes (`ditto --norsrc`), so it holds no AppleDouble
  (`__MACOSX/`, `._`) files, which the script checks; then it unzips the
  zip into `unzipped/` beside it and verifies the app there, as users
  get it;
- signs the zip for Sparkle (keychain account `org.vinnyt.casement`),
  writes `appcast.xml`, which lists this release only, then signs the
  feed with the same key (step `sign feed`). `sign_update` rewrites the
  feed with a warning comment at the top, that any edit needs signing
  again, and adds Sparkle's signature block at the end. The release
  refuses a feed whose block is missing or doesn't count every byte
  before it. Each release writes the feed afresh, so the last release's
  signature never stays behind. `sign_update` reads the key twice, for
  the zip and for the feed, so a keychain prompt may come twice;
- reads the bucket again (step `bucket recheck`), as notarizing takes a
  while and another release may be out meanwhile; then verifies both
  signatures as installed copies will, with the public key they hold:
  the `SUPublicEDKey` of the app in the newest zip the bucket holds, the
  version its feed lists, downloaded into a private temporary folder and
  removed once read. The new app must carry the same key,
  except in the release that changes keys, which names that one in
  `PREVIOUS_PUBLIC_KEY` (If something is lost or leaked, below).
  `scripts/verify_sparkle.swift` checks the signatures with CryptoKit,
  run by `xcrun swift` with a new module cache in `<work>`, removed once
  both verify. The release stops if either doesn't verify, or the keys
  don't add up (step `verify signatures`): a release signed with another
  key would leave installed copies unable to update;
- puts `Sashwire-X.Y.Z.zip` in the bucket with `If-None-Match: *`, so
  the bucket refuses it if the name is taken (step `upload zip`); reads
  it back into a private temporary folder and compares it byte for byte
  (step `check zip`); then puts `appcast.xml`, last, so the feed never
  names a zip the bucket lacks, with `If-Match` and the ETag of the feed
  `bucket recheck` read, so it never replaces a feed it didn't check
  (step `upload feed`). Each put carries its file's `Content-MD5`, so the
  bucket refuses bytes damaged on the way. Older zips stay. The site serves them at
  `https://sashwire.homelab.digital/updates/` at once. With `--published
  DIR`, it then copies both into DIR (step `published files`);
- waits until `https://sashwire.homelab.digital/updates/appcast.xml`
  serves the feed just published byte for byte (same SHA-256), fetching
  it every 15 seconds for up to 10 minutes and saying so on stderr (step
  `live feed`);
- prints the version and the zip's SHA-256.

Every tool runs with a scrubbed environment. The bucket is reached
through its S3 API (`https://<account id>.r2.cloudflarestorage.com/sashwire-updates/`,
the account `--r2-account` names)
with `/usr/bin/curl`, over HTTPS only, each request signed with the
token (`--aws-sigv4 aws:amz:auto:s3`). A read that fails on the way is
tried twice more, within a minute; a put never is. Only curl reads the
token, from the config file (`--config`): it is never on a command line,
in an environment or in the script, and curl doesn't print it. The
bucket's account, unlike the token, is in `release.py`'s and curl's
arguments, which `ps` shows while they run: it isn't a credential. Work
files (the app, the zip, its unzipped copy, the feed and the feed as the
site last served it, `live-appcast.xml`) go to a new `sashwire-release-*`
folder in `TMPDIR`: `.sashwire-release-work` in the home of the user
running it, from CI (the runner's) and as step 3 runs it (yours), the
temporary folder otherwise. A failed run prints its path
last.

### How installed copies update

The feed keys the release adds (`SUFeedURL`, `SUEnableAutomaticChecks`
true, `SUAutomaticallyUpdate` false) make installed copies check for
updates on their own and ask before installing. Sashwire asks Sparkle
for a background check every 5 minutes itself (Sparkle's own schedule
checks once an hour at most).

Release builds also set `SURequireSignedFeed` and
`SUVerifyUpdateBeforeExtraction` to true, and the release signs the
feed. Here and below, the *first signed-feed release* is the first
release made so (planned as 1.0.0), and *signed-feed copies* are
installs of it or a later release.
Signed-feed copies read only a feed signed with the Sparkle key, so
whoever controls the site, its DNS, the site repository or the update
bucket can't put their own release notes or links in Sparkle's window;
and they check a zip's EdDSA signature before unpacking it. Sparkle
won't start with the first key and not the second.

- **Earlier copies** (0.4.0, and any release before the first
  signed-feed release) don't check the feed's signature: the warning
  and the signature block are XML comments to them, and they update as
  before.
- **Every feed published from the first signed-feed release on must be
  signed**, or signed-feed copies stop updating: their checks fail with
  "The update feed is improperly signed and could not be validated".
  After 20 days of failures Sparkle falls back
  (`SUSignedFeedFailureExpirationInterval`, left at its default): it
  installs an update whose zip is signed with the key, but shows none of
  the feed's release notes or links, and no informational update.
- **Don't edit the published feed** by hand. Any change, even
  whitespace, breaks its signature. To change it, release again, or sign
  the edited copy with `sign_update` and the key.
- **Release notes:** the feed has none. Notes inline in an item
  (`<description>`) would be covered by the feed's signature. Notes
  behind a `sparkle:releaseNotesLink` are a file of their own, which
  Sparkle refuses unless it is signed too: run `sign_update` on the notes
  file and put the `sparkle:edSignature` and `sparkle:length` it prints
  on the link element, before signing the feed.

When a check finds a new version, Sashwire waits until nobody has typed
or moved the mouse for 10 seconds, so a stray Return can't install it.
Then Sparkle's update window comes to the front: Install Update, Remind
Me Later or Skip This Version. Meanwhile the menu offers "Install Update
X.Y.Z…", which shows the window at once. While nobody answers, the
update waits; "Check for Updates…" stays enabled and brings the window
forward.

- **Remind Me Later** holds that version back for 24 hours: the 5-minute
  checks stay quiet about it, unless a newer version ships, which asks
  at once. The menu keeps offering it. Cancelling the download after
  Install Update counts as Remind Me Later.
- **Install Update** downloads the update, then shows "Ready to Install"
  with "Install and Relaunch", a second click. That window can't be
  closed. After that click, Sashwire installs and relaunches once no
  CLI is connected, stopping its server first. Until then, "Check for
  Updates…" is greyed out and the 5-minute checks are skipped. If the
  install fails after the server stopped, Sashwire quits and opens
  again, so a fresh copy serves CLIs.
- **Skip This Version:** the 5-minute checks don't offer that version
  again; "Check for Updates…" still does.

Ticking "Automatically download and install updates in the future" in
the update window brings back silent installs: Sparkle downloads in the
background, and Sashwire installs once no CLI is connected, as above.
Sparkle also shows a window when the user can't write to the folder
Sashwire.app is in without an administrator's password.

### Dry run

```sh
python3 -I scripts/release.py --dry-run
```

Works on any branch: it needs no tag, and builds the `X.Y.Z` part of the
current version (`0.1.0-dev` builds `0.1.0`). The tree must still be
clean. It builds, signs, checks and zips as a release does, writes the
feed beside the zip with a placeholder signature, and prints the folder.
Nothing is notarized, signed for Sparkle or published: the feed isn't
signed either.

With `--updates-auth <curl config> --r2-account <account id>` (both as
for a release, above) it also reads the bucket, and only reads it:
before building it refuses what a release would (step `bucket`), and
once the app is built it checks that the app carries the key installed
copies hold, read from the newest zip the bucket holds (step `installed
key`).

### When a step fails

stderr names the failed step and, once there is one, ends with the work
folder (`<work>` below). After a CI release, `<work>` is your copy of
its work folder (Reading a failure, above).

**Up to `verify signatures`, nothing is published**, and nothing
outside the work folder has changed. Fix the cause and run the release
again; it builds and notarizes afresh.

- **`The keychain's sashwire-r2 account-id isn't 32 lowercase hex
  digits`** (from the Mac, and nothing after it runs): the item is
  missing (`security` says so first) or holds something else. Set it
  again (One-time setup on the Mac, step 4). `release.py` refuses such
  an ID however it gets one: **`argument --r2-account: not a Cloudflare
  account ID (32 lowercase hex digits)`** (exit 2, before anything
  runs).
- **`bucket` or `bucket recheck`: `… is not a file` or `… is open to
  other users (mode N)`:** `--updates-auth` must name the curl config,
  readable and writable by its owner only: `chmod 600` it.
- **A request to the bucket fails** (at `bucket`, `bucket recheck` or
  `verify signatures`): `GET appcast.xml: curl exited with status N`,
  with curl's own line below it, is the network or DNS; `… the bucket
  answered HTTP 403 (AccessDenied)` and codes such as
  `InvalidAccessKeyId` or `SignatureDoesNotMatch` mean the token in the
  keychain is wrong, revoked, or not scoped to `sashwire-updates`. The
  message never shows the token, and neither does curl.
- **`Sashwire-X.Y.Z.zip is in the bucket`** (at `bucket` or `bucket
  recheck`): that version is out. Stop, leave it, and release
  `X.Y.(Z+1)` if needed.
- **`the bucket's appcast.xml lists A.B.C; X.Y.Z is not newer`** (at
  `bucket`, or at `bucket recheck` when another release went out
  meanwhile): X.Y.Z would move installs back. Cut a new version: a new
  "set version" pull request above A.B.C, and a new tag.
- **Notarization not accepted:** the output ends with notarytool's lines,
  including the submission `id`. Apple's reasons:

  ```sh
  xcrun notarytool log <id> --keychain-profile casement-notary
  ```

  A timeout leaves the submission running at Apple; `notarytool history`
  lists it and `notarytool wait <id>` waits for it (both with
  `--keychain-profile casement-notary`).
- **The fix needs a code change:** nothing was published, so move the tag.
  Delete it (`git tag -d vX.Y.Z`, `git push origin :refs/tags/vX.Y.Z`),
  merge the fix, then tag the new merge commit and run the release again.
- **`sparkle tools: … isn't an executable file` or `… isn't Sparkle
  X.Y.Z's sign_update`:** `--sign-update` names a link or something else
  than the tool `sparkle_tools.py` fetched, or that tool changed since:
  during the build, if the release stops after notarizing. Nothing was
  published. Find out what changed it, then fetch it again into a new
  folder and pass the path it prints.
- **Gatekeeper (`spctl`) or `sign_update` fails:** check the app in
  `<work>` with `spctl -a -vv -t exec`; for `sign_update`, restore the
  Sparkle key (one-time setup on the Mac, step 3).
- **`sign feed: appcast.xml isn't signed for Sparkle over all of it`:**
  `sign_update` exited 0 but left no signature block at the feed's end,
  or one that doesn't count every byte before it. A new Sparkle may sign
  feeds differently: compare `<work>/appcast.xml` with `FEED_SIGNATURE`
  in `scripts/release_sign.py`. Never publish the feed unsigned.
- **`verify signatures: they don't verify with <key>, the key installed
  copies check`:** the lines below name the zip or the feed, or both.
  Whatever signed them isn't the private half of `<key>`, which
  installed copies hold, so they would refuse this release and stop
  updating. On the Mac, `generate_keys --account org.vinnyt.casement -p`
  (One-time CI setup, Sparkle key) prints the keychain key's public half;
  in CI the `SPARKLE_PRIVATE_KEY` secret holds another key. Restore the
  right key. Never publish what failed this check.
  `verify_sparkle.swift exited with status N` instead means the script
  didn't run; Swift's errors follow.
- **`verify signatures: clear PREVIOUS_PUBLIC_KEY: the rotation is
  already out`:** the newest published zip already carries the app's
  key, so the release that changes keys is out. Set
  `PREVIOUS_PUBLIC_KEY` back to `None`, and sign with the new key (If
  something is lost or leaked, step 3).
- **`verify signatures: the app carries <new>, but installed copies hold
  <old>`:** `SPARKLE_PUBLIC_KEY` isn't the key in the newest published
  zip. In the release that changes keys, set `PREVIOUS_PUBLIC_KEY` to
  `<old>`; otherwise set `SPARKLE_PUBLIC_KEY` back to it.
- **`verify signatures` names a missing or unreadable zip, one holding
  other than one app, an Info.plist over 1 MiB (never read), or an app
  without `SUPublicEDKey`:** the key installed copies hold is read from
  the bucket's `Sashwire-A.B.C.zip`, where A.B.C is the version the
  bucket's feed lists, and from no other. Check that the bucket holds
  that zip as published: its SHA-256 (`curl -fsS
  https://sashwire.homelab.digital/updates/Sashwire-A.B.C.zip | shasum -a
  256`) must match the zip of the GitHub release `vA.B.C`.
- **`paths`:** an executable still holds this Mac's checkout or home path
  after `strip -S`, so something stores it as data (a `#filePath`, a
  resource bundle's path). `strings -a <executable> | grep <path>` finds
  it.
- **`zip`** names AppleDouble entries: extended attributes reached the
  zip. `xattr -lr <work>/Sashwire.app` shows them.

**From `upload zip` on, `<work>` holds the final zip and feed**:
notarized, stapled, signed for Sparkle, the feed too, and verified with
the key installed copies hold. Finish by hand rather than notarize
again, putting both as they are: an edit breaks the feed's signature. A
re-run refuses once the zip is in the bucket. Write the curl config as
for a release (`r2_config`, Releasing from the Mac, step 3, without
running the script), then define, in the same shell, which has
`r2_account_id` too (One-time setup on the Mac, step 4):

```sh
s3() {
  /usr/bin/curl --disable --config "$auth_dir/r2.curlrc" --aws-sigv4 aws:amz:auto:s3 \
      --fail --silent --show-error --proto =https "$@"
}
md5() { openssl dgst -md5 -binary "$1" | base64; }
r2_account=$(r2_account_id) &&
  bucket="https://$r2_account.r2.cloudflarestorage.com/sashwire-updates"
```

Run the steps below from the one that failed, then `rm -r "$auth_dir"`.
Never put the feed before the bucket holds the zip it names, checked by
SHA-256.

- **`upload zip` fails:** `Sashwire-X.Y.Z.zip is already in the bucket`
  means that version is out: stop, as above. Otherwise (curl's error, or
  `the bucket answered HTTP N`; `400 (BadDigest)` means the bytes were
  damaged on the way and the bucket kept nothing) the upload may still
  have gone through. `s3 --head "$bucket/Sashwire-X.Y.Z.zip"` prints the
  headers, status 200 first, when the bucket holds it; then go on from
  `check zip`. When it fails with `404`, fix the cause and put the zip,
  only if no one has taken the name, then go on from `check zip`:

  ```sh
  s3 --upload-file <work>/Sashwire-X.Y.Z.zip --header "Content-Type: application/zip" \
      --header "Content-MD5: $(md5 <work>/Sashwire-X.Y.Z.zip)" \
      --header "If-None-Match: *" "$bucket/Sashwire-X.Y.Z.zip"
  ```

- **`check zip`**, or after putting the zip by hand: compare what the
  bucket holds with this release's zip:

  ```sh
  s3 --output "$auth_dir/bucket.zip" "$bucket/Sashwire-X.Y.Z.zip"
  shasum -a 256 "$auth_dir/bucket.zip" <work>/Sashwire-X.Y.Z.zip
  ```

  When the two match, go on from `upload feed`. When they differ (as
  `the bucket holds N bytes as Sashwire-X.Y.Z.zip, not M` or `… other
  bytes … than were put` said), the bucket holds a zip this release
  didn't put, or a damaged one:
  1. Check that the feed doesn't list X.Y.Z: `s3 "$bucket/appcast.xml" |
     grep -c '<sparkle:version>X.Y.Z</sparkle:version>'` must print 0.
     If it lists it, that version is out: stop, and never replace its
     zip.
  2. A mismatch nothing explains (no other release of X.Y.Z from the Mac
     or CI, no failed upload) means someone else holds the token: follow
     the leak steps (If something is lost or leaked, below) first.
  3. Then release `X.Y.(Z+1)` instead, leaving that zip unlisted. Only
     if that can't be done, put this release's zip again as above but
     without the `If-None-Match` header, which replaces it (the feed
     doesn't list it, so no copy has installed it), and compare again.
- **`upload feed` fails:** the bucket holds the zip, checked.
  - `the bucket's appcast.xml changed since the recheck, so it wasn't
    replaced`: something put a feed after the release read it: another
    release, or someone holding the token. `curl -fsS
    https://sashwire.homelab.digital/updates/appcast.xml | grep
    sparkle:version` shows what it lists. If a release you know of put
    it, this release's zip stays unlisted: release a version above that
    one if needed. If nothing explains it, follow the leak steps (If
    something is lost or leaked, below).
  - Otherwise, when the site's feed already lists X.Y.Z, the upload went
    through. If not, fix the cause, check that the feed still lists the
    version it listed when the release began (older than X.Y.Z), and
    put the feed only over that one. Fetch the bucket's feed once, with
    its headers; check the version in that copy, and name the ETag the
    same answer gave, quotes included:

    ```sh
    s3 --dump-header <work>/feed.h -o <work>/bucket-feed.xml "$bucket/appcast.xml"
    grep -o '<sparkle:version>[^<]*' <work>/bucket-feed.xml
    etag=$(sed -n 's/^[Ee][Tt][Aa][Gg]: //p' <work>/feed.h | tr -d '\r')
    echo "$etag"
    s3 --upload-file <work>/appcast.xml --header "Content-Type: application/xml" \
        --header "Content-MD5: $(md5 <work>/appcast.xml)" \
        --header "If-Match: $etag" "$bucket/appcast.xml"
    ```

    `grep` must show the version the feed listed when the release began,
    and `echo` one quoted ETag, such as `"0a1b…"`; otherwise don't put.
    HTTP 412 means the feed changed after the fetch, or the ETag sent
    isn't the one the fetch answered: fetch again before trying once
    more.

  Then check the site serves it: `python3 -I scripts/release.py
  --wait-live --published <work>`.
- **`published files`** (CI's `--published`): the release is out; only
  the copy for CI's upload failed (Reading a failure, above).
- **`live feed: after 600 s, … still doesn't serve the feed just
  published`:** the bucket holds the feed, but for 10 minutes the feed's
  URL served something else (the last line says what: another SHA-256,
  or curl's error), so installed copies don't see the release yet.
  Check the site's Worker, which serves `/updates/` from the bucket, and
  any cache in front of it. It is live once `python3 -I
  scripts/release.py --wait-live --published <work>` passes: it waits
  for the SHA-256 of `<work>/appcast.xml`, the one in the message. Don't
  re-run the release: it refuses, since the bucket holds
  `Sashwire-X.Y.Z.zip`. From CI, then add the GitHub release by hand
  (Reading a failure, above).

## If the bucket's feed can't be read

A release reads the bucket's `appcast.xml` before anything is signed
(step `bucket`) and again just before publishing (`bucket recheck`), so
it never publishes a version that isn't newer than the feed's. It
refuses, from CI and on the Mac alike, when the feed:

- isn't valid XML (`the bucket's appcast.xml is not valid XML: …`);
- lists no version (`the bucket's appcast.xml lists no sparkle:version`);
- lists a version that isn't X.Y.Z (`the bucket's appcast.xml has version
  '…', not X.Y.Z`).

Nothing was published, but installed copies read the same feed, so they
can't update either until it's fixed. Put back the feed as the last
release wrote it, byte for byte, so its signature still holds; don't
edit it. Each release from CI attaches it to its GitHub release, beside
the zip (`appcast.xml`):

```sh
gh release download vA.B.C --repo vinnyt/sashwire --pattern appcast.xml
```

where A.B.C is the newest release. Other copies are in the `release`
artifact of the run that published it (kept 7 days), in the work folder
of a release from the Mac, and, for 0.4.0, in sashwire-site's history
(`git -C <site> log --oneline -- public/updates/appcast.xml`, then `git
-C <site> show <commit>:public/updates/appcast.xml > appcast.xml`). Its
newest version must be the newest zip in the bucket. With the curl
config, `s3` and `md5` defined as in When a step fails, above:

```sh
s3 --upload-file appcast.xml --header "Content-Type: application/xml" \
    --header "Content-MD5: $(md5 appcast.xml)" "$bucket/appcast.xml"
rm -r "$auth_dir"
```

Then release again: re-run the failed jobs, or run the script on the Mac. Never
delete the feed to get past the check: with no feed, any version passes,
older ones too.

## If something is lost or leaked

- **App-specific password leaked:** revoke it at account.apple.com, create
  a new one and run step 1 of the one-time setup on the Mac again.
- **App Store Connect API key leaked:** revoke `casement-ci` in App Store
  Connect, make a new key and set the three `NOTARY_API_*` secrets again
  (One-time CI setup).
- **Update bucket's R2 token leaked:** in the Cloudflare dashboard (R2 →
  Manage API tokens), roll or delete it, make a new one as before, set
  `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY` and the keychain copies
  again, and run the smoke test (One-time CI setup, Update bucket). It
  reaches only `sashwire-updates`, and the zips and the feed are signed,
  so whoever held it could withhold updates or serve an older signed
  release, not install code. But installed copies up to 0.4.0 don't
  check the feed's signature: on those, they could also show their own
  release notes and links in Sparkle's window. Then check the bucket,
  with the curl config, `s3` and `md5` defined as in When a step fails,
  above:
  1. The feed must be signed with the key installed copies hold, and
     list the newest release (the newest GitHub release's version):

     ```sh
     s3 --output "$auth_dir/appcast.xml" "$bucket/appcast.xml"
     xcrun swift scripts/verify_sparkle.swift <key> --feed "$auth_dir/appcast.xml"
     grep sparkle:version "$auth_dir/appcast.xml"
     ```

     `<key>` is the `SUPublicEDKey` the newest release carries
     (`SPARKLE_PUBLIC_KEY` in `scripts/sparkle_bundle.py`, unless a key
     change is under way). An unsigned feed fails here: put back the
     newest release's (If the bucket's feed can't be read, above).
  2. Each zip's SHA-256 must match its GitHub release's zip.
  3. The bucket must hold nothing else (the dashboard, R2 →
     `sashwire-updates`, lists its objects).

  Put back anything changed, as above; delete anything added (`s3
  --request DELETE "$bucket/<name>"`).
- **Sparkle private key leaked:** change keys in two releases, with
  the usual pipeline. Installed copies verify the zip (signed-feed
  copies the feed too, and the zip before unpacking it) with the key
  they hold; once it verifies, they take whatever key the new app
  carries.
  1. Make a new key under a new keychain account (One-time setup on the
     Mac, steps 2 and 3, with the new name) and note its public key.
  2. **The release that changes the key:** set `SPARKLE_PUBLIC_KEY` in
     `scripts/sparkle_bundle.py` to the new public key and
     `PREVIOUS_PUBLIC_KEY` to the old one, and release as usual, still
     signing with the old key. `verify signatures` checks that the old
     key is the one in the newest published zip, which installed copies
     hold, and verifies the zip and the feed with it; the app they
     install carries the new one. Say why in the GitHub release's notes.
  3. **From the next release on**, at least 20 days later (below), sign
     with the new key: `SPARKLE_ACCOUNT` in `scripts/release_sign.py`
     set to the new account, the `SPARKLE_PRIVATE_KEY` secret to the new
     key (One-time CI setup), and `PREVIOUS_PUBLIC_KEY` back to `None`.
     The newest published zip now carries the new key, so `verify
     signatures` stops a release that skips any of these.

  Until a copy installs the release that changes the key, whoever holds
  the old key can still sign a feed and a zip it accepts, so ship that
  release at once. Delete the old key once the next release is out.

  Signed-feed copies that haven't installed the release that changes the
  key when the next release ships can never update by themselves: the
  feed lists only that next release, and it and its zip are signed with
  the new key, which they don't hold. So leave the release that changes
  the key as the newest for at least 20 days, Sparkle's fallback period,
  before shipping the next: every copy that runs in that time is offered
  it.
- **Sparkle private key lost with no backup:** nothing can be signed
  with the key installed copies hold. Signed-feed copies refuse every
  new feed until Sparkle's 20-day fallback (How installed copies update,
  above). Even then they verify the zip with the old key before
  unpacking it; when that fails, they accept instead only a disk image
  (dmg) signed with the team's Developer ID, whose EdDSA signature
  matches the new key its app carries. `release.py` makes only zips, so
  until it makes such a dmg, their users must download the next release
  by hand. Earlier copies take a zip signed with a new key, because its
  app is signed by the same team.
