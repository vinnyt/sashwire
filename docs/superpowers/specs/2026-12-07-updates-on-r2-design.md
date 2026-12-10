# Updates published to R2: design

CAS-101. Owner's choice on 2026-12-07: "Publish updates to R2".

## Why

Releases publish by pushing to `vinnyt/sashwire-site` with a deploy key
(`SITE_DEPLOY_KEY`). Every push to that repo makes Workers Builds run
the repo's npm scripts with the Cloudflare account's only build token,
which all 29 of the account's Workers share and which can't be scoped
to one Worker. So whoever gets the release's deploy key controls every
Worker in the account, not only Sashwire's update site.

Publishing to a bucket with a token that can touch only that bucket
takes release credentials out of that path. Then only the owner's own
GitHub account can push to the site repo.

## Goals

- Releases write the zip and the feed to one R2 bucket, using an R2
  token that can reach only that bucket.
- The site's Worker serves `/updates/` from that bucket.
- Delete the site deploy key and its secret.
- The URLs, feed bytes, zip bytes and response headers installed copies
  see stay the same.

## Non-goals

- Moving the site, the domain or the Cloudflare account.
- Changing the feed URL or any Sparkle setting.
- Changing how the page itself is deployed (Workers Builds on `main`).

## Anti-goals (a failure even if it works)

- A moment when the live feed lists a zip the bucket doesn't serve.
- Any change to the bytes of the feed or the zips already published.
- A release credential that can read or write anything but this bucket.
- Secrets on a command line, in a log, or in the environment of a build.

## Approaches

1. **R2 with a bucket-scoped token (chosen by the owner).** Narrow
   credential, same URLs, and no git push in the release.
2. **A separate Cloudflare account.** Full isolation, but the hostname
   has to move too: the zone, or a new domain plus a feed-URL migration.
   That's the most work, much of it the owner's.
3. **Accept and document.** No change; the leak steps grow a token
   rotation and a Worker audit.

## Design

### Bucket

- Named `sashwire-updates`, in the account in `wrangler.jsonc`.
- No public access: no r2.dev URL and no custom domain on the bucket.
- Objects are flat: `appcast.xml` and `Sashwire-X.Y.Z.zip`.
- Seeded with the four files now in the site repo's `public/updates/`,
  byte for byte, then checked by SHA-256.

### The site's Worker (`vinnyt/sashwire-site`)

- A new R2 binding, `UPDATES`, to `sashwire-updates`.
- On `sashwire.homelab.digital`, `GET` and `HEAD` under `/updates/`
  serve the object named by the rest of the path. The name must be one
  the release writes: `appcast.xml` or `Sashwire-<n>.<n>.<n>.zip`. Any
  other name gets 404, and so does a missing object.
- Headers:
  - `Content-Type` comes from the name: `application/xml` or
    `application/zip`. It's never taken from the object's metadata.
  - `Cache-Control` is `no-cache` for the feed and
    `public, max-age=0, must-revalidate` for zips, as today.
  - `ETag` is the object's.
  - `If-None-Match` gets a 304.
  - The security headers stay as today.
- The former hosts keep answering 410 under `/updates/`.
- Once the Worker is live and checked, `public/updates/` is deleted from
  the site repo.
- Tests use `node --test` with a fake R2 binding.

### The release (`vinnyt/sashwire`)

- The git parts of `scripts/release_site.py` (check, pull, publish, the
  SSH agent) give way to the bucket's S3 API:
  - It's reached with `/usr/bin/curl --disable --aws-sigv4
    "aws:amz:auto:s3"` at
    `https://<account id>.r2.cloudflarestorage.com/sashwire-updates/<name>`.
  - The access key ID and secret are read from a curl config file
    (`user = "ID:SECRET"`, mode 0600), never from the command line.
  - The account ID isn't secret: `wrangler.jsonc` already holds it.
- **Check:** an authenticated GET of `appcast.xml`. The release refuses
  if the feed already lists this version or a newer one (as today), and
  refuses if a HEAD finds the zip already there.
- **The key installed copies hold:** an authenticated GET of the newest
  zip the feed lists, into a private temporary file, then the existing
  `_app_key` (size caps, one app). The verify step is unchanged.
- **Publish:**
  - PUT the zip, then HEAD it to check its size, then PUT the feed last,
    so the feed never names a missing zip.
  - Use `If-None-Match: *` on the zip if R2 honours it, so nothing is
    overwritten; the builder checks.
  - Each stage is its own `step`, so a failure says how far it got.
- **Live check:** unchanged. The public feed's SHA-256 must match the one
  put. The R2 binding serves new objects at once.
- `release.py` replaces `--site PATH` with `--updates-auth FILE` (the
  curl config). `--wait-live` needs no credential.

### The workflow (`.github/workflows/release.yml`)

- The "Site checkout" step goes: no `SITE_DEPLOY_KEY`, host key, agent
  or clone.
- The Key files step writes the curl config from the environment
  secrets `R2_ACCESS_KEY_ID` and `R2_SECRET_ACCESS_KEY`, after the
  build, as with the other key files.
- Clean up removes the config file.
- `scripts/test_release_workflow.py` checks all of this. Its existing
  rules about secrets cover the new ones: set before use, never echoed,
  passed as paths.

### Credentials (the owner's steps)

- Create an R2 API token: Object Read & Write, applied to the
  `sashwire-updates` bucket only.
- Set `R2_ACCESS_KEY_ID` and `R2_SECRET_ACCESS_KEY` in the `release`
  environment, typing them at the `gh secret set --env release` prompt.
- Keep both in the login Keychain for a fallback release from the Mac.
  RELEASING shows how to write the curl config from the Keychain into a
  `mktemp -d` folder.

## Order of the switch

1. The owner creates the token and sets the secrets.
2. Create the bucket and copy the four files in; check them by SHA-256.
3. Site: the Worker serves `/updates/` from the bucket. Deploy, then
   compare the live feed and zips with the bucket by SHA-256, and the
   headers with today's.
4. Site: delete `public/updates/` from the repo.
5. App: the release publishes to the bucket. Merge.
6. Delete `SITE_DEPLOY_KEY` and the site repo's deploy key.
7. 1.0.0 is the first release through the bucket.

Until step 5 merges, a release would still push to `public/updates/`,
which the Worker no longer serves. No release happens before then.

## Threat model changes

- **Whoever holds the R2 token** can withhold updates, or serve older
  signed releases, which Sparkle won't install over a newer one. They
  can't install code, because the feed and the zips are signed. That's
  what site control meant before.
- **Workers Builds' account token** stays reachable by anyone who can
  push to `sashwire-site`. After the switch, that's only the owner's
  GitHub account.
- **Updates:** SECURITY-MODEL (Known limit 13 and the update rows) and
  RELEASING's steps for a leaked or lost key: rotate the R2 token, check
  the bucket.

## Left to the builder

- Whether the S3 calls live in `release_site.py` or a new module.
- The exact curl error handling and retry, if any.
- Range requests on zips, if Sparkle uses them; it doesn't today.
- How the fake S3 in tests is shaped.
