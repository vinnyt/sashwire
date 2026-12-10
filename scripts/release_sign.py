"""The release's zip: making it, notarizing it and signing it for Sparkle;
signing the feed, and verifying both signatures. release.py uses it; see
there and docs/RELEASING.md.

On the Mac the keys are in the keychain (notarytool's profile, Sparkle's
account). In CI they are files: notarytool and sign_update get their
paths, and their content never enters this process, a command line or an
environment.
"""

import dataclasses
import re
import shutil
import subprocess
import zipfile
from pathlib import Path, PurePosixPath

from build_steps import BuildError, step

# Keychain labels on the owner's Mac, for the Mac-only release. They keep
# their pre-Sashwire names: renaming them means re-entering the secrets.
# The notarytool profile:
NOTARY_PROFILE = "casement-notary"
# The Sparkle key's keychain account (generate_keys --account):
SPARKLE_ACCOUNT = "org.vinnyt.casement"
# Beside the zip: the app as users get it, unzipped and verified.
UNZIPPED = "unzipped"
# xcrun without its lookup cache, which names the tool it runs: the cache
# is in the per-user temporary folder, which SwiftPM's sandboxed plugins
# can write.
XCRUN = ("xcrun", "--no-cache")

# One line of `sign_update <zip>`: an Ed25519 signature (64 bytes, base64)
# and the zip's length, as the enclosure's attributes.
SIGNATURE_LINE = re.compile(r'sparkle:edSignature="([A-Za-z0-9+/]{86}==)" length="([0-9]+)"')
# The block `sign_update <feed>` appends to the feed: the signature of every
# byte before the block, and their count. Sparkle reads the last one.
FEED_SIGNATURE = re.compile(
    rb"<!-- sparkle-signatures:\nedSignature: [A-Za-z0-9+/]{86}==\nlength: ([0-9]+)\n-->\n?\Z"
)
# verify_sparkle.swift's exit status when a signature doesn't verify
# (sysexits' EX_DATAERR).
NOT_VERIFIED = 65
# The lines that say yes: notarytool's verdict, and spctl's source.
ACCEPTED = "status: Accepted"
NOTARIZED = "source=Notarized Developer ID"
# Seconds. Apple usually answers within minutes, sometimes much later.
NOTARY_TIMEOUT = 3600


@dataclasses.dataclass(frozen=True)
class NotaryKey:
    """An App Store Connect API key: its .p8 file, its key ID and its
    issuer ID. The IDs aren't secret."""

    path: Path
    key_id: str
    issuer: str


def check_key_files(*paths):
    """Each key file given (not None) is a file. Only stat'ed: the tools
    read the keys, this process never does."""
    for path in paths:
        if path is not None and not path.is_file():
            raise BuildError(f"{path} is not a file")


def zip_app(run, app, archive):
    """Zips `app` into `archive` without resource forks or extended
    attributes, refuses AppleDouble entries, then unzips it beside the zip
    and verifies the app there: what ships is what was checked."""
    # Fresh, so a stale zip can't be notarized or published.
    archive.unlink(missing_ok=True)
    run(["ditto", "-c", "-k", "--norsrc", "--keepParent", str(app), str(archive)])
    check_zip_entries(archive)

    unzipped = archive.parent / UNZIPPED
    if unzipped.exists():
        shutil.rmtree(unzipped)
    run(["ditto", "-x", "-k", str(archive), str(unzipped)])
    run(["codesign", "--verify", "--deep", "--strict", str(unzipped / app.name)])


def check_zip_entries(archive):
    """Refuses a zip holding AppleDouble files (`__MACOSX/` or `._` names),
    which would land beside the app as junk when users unzip it."""
    try:
        with zipfile.ZipFile(archive) as handle:
            names = handle.namelist()
    except zipfile.BadZipFile as error:
        raise BuildError(f"{archive.name} is not a zip: {error}") from error

    apple_double = [
        name
        for name in names
        if "__MACOSX" in PurePosixPath(name).parts or PurePosixPath(name).name.startswith("._")
    ]
    if apple_double:
        raise BuildError(f"{archive.name} has AppleDouble entries: {', '.join(apple_double)}")


def notarize(run, app, archive, key):
    """Notarizes and staples `app`, zips it again into `archive` and checks
    that Gatekeeper accepts it as notarized. `key` is a NotaryKey, or None
    for the keychain profile."""
    with step("notarize"):
        _submit(run, archive, key)
    with step("staple"):
        run([*XCRUN, "stapler", "staple", str(app)])
        run([*XCRUN, "stapler", "validate", str(app)])
    with step("zip stapled app"):
        zip_app(run, app, archive)
    with step("gatekeeper"):
        result = run(["spctl", "-a", "-vv", "-t", "exec", str(app)], check=False)
        reason = f"spctl did not report '{NOTARIZED}'; nothing was published"
        _expect_line(result, NOTARIZED, reason)


def _notary_credentials(key):
    if key is None:
        return ["--keychain-profile", NOTARY_PROFILE]
    return ["--key", str(key.path), "--key-id", key.key_id, "--issuer", key.issuer]


def _submit(run, archive, key):
    """Submits `archive` and waits. Unless Apple accepts it, fails showing
    notarytool's own last lines, which name the submission."""
    submit = [*XCRUN, "notarytool", "submit", str(archive)]
    submit += [*_notary_credentials(key), "--wait"]
    unstapled = "nothing was stapled or published"
    try:
        result = run(submit, check=False, timeout=NOTARY_TIMEOUT)
    except subprocess.TimeoutExpired as error:
        # The output so far, which subprocess.run keeps as bytes.
        so_far = b"\n".join(part for part in (error.stdout, error.stderr) if part)
        reason = f"notarytool timed out after {NOTARY_TIMEOUT} s; {unstapled}"
        raise BuildError(reason, output=so_far.decode(errors="replace")) from error
    _expect_line(result, ACCEPTED, f"notarytool did not report '{ACCEPTED}'; {unstapled}")


def _expect_line(result, line, reason):
    """Fails with `reason` and the tool's own last lines unless it exited 0
    and printed `line` as a line of its own."""
    output = "\n".join(part for part in (result.stdout, result.stderr) if part)
    printed = [text.strip() for text in output.splitlines()]
    if result.returncode != 0 or line not in printed:
        raise BuildError(reason, output=output)


def _sparkle_key(key_file):
    """sign_update's key: the file `key_file`, or None for the keychain account."""
    if key_file is None:
        return ["--account", SPARKLE_ACCOUNT]
    return ["--ed-key-file", str(key_file)]


def sign_for_sparkle(run, sign_update, archive, key_file):
    """(signature, length) of `archive`, signed by `sign_update` with the
    EdDSA key in `key_file`, or None for the keychain account."""
    credentials = _sparkle_key(key_file)
    with step("sign for Sparkle"):
        return parse_signature(run([str(sign_update), *credentials, str(archive)]).stdout)


def sign_feed(run, sign_update, feed, key_file):
    """Signs `feed` in place with the zip's key (see sign_for_sparkle), then
    fails unless the signature covers all of it.

    No --disable-signing-warning: sign_update then also puts a comment at
    the feed's top saying any edit needs signing again, for whoever edits
    the site's copy by hand. It rewrites the XML to do so, which Sparkle
    and release_site read as before."""
    with step("sign feed"):
        run([str(sign_update), *_sparkle_key(key_file), str(feed)])
        check_feed_signature(feed)


def check_feed_signature(feed):
    """Fails unless `feed` ends with Sparkle's signature block, counting
    every byte before it. Checks the shape only: the signature itself is
    sign_update's and Sparkle's to verify."""
    match = FEED_SIGNATURE.search(feed.read_bytes())
    if match is None or int(match.group(1)) != match.start():
        reason = "isn't signed for Sparkle over all of it; nothing was published"
        raise BuildError(f"{feed.name} {reason}")


def verify_signatures(run, verifier, public_key, archive, signature, feed):
    """Fails unless `archive`'s `signature` and `feed`'s own both verify
    with `public_key` (base64), as installed copies holding that key will
    check them. `verifier` is the command that runs verify_sparkle.swift."""
    with step("verify signatures"):
        checks = ["--archive", str(archive), signature, "--feed", str(feed)]
        result = run([*verifier, public_key, *checks], check=False)
        output = "\n".join(part for part in (result.stdout, result.stderr) if part)
        if result.returncode == NOT_VERIFIED:
            reason = f"they don't verify with {public_key}, the key installed copies check"
            raise BuildError(f"{reason}: signed with another key? nothing was published", output)
        if result.returncode != 0:
            name = Path(verifier[-1]).name
            raise BuildError(f"{name} exited with status {result.returncode}", output)


def parse_signature(sign_update_output):
    """(signature, length) from sign_update's only line,
    `sparkle:edSignature="…" length="…"`."""
    match = SIGNATURE_LINE.fullmatch(sign_update_output.strip())
    if match is None:
        raise BuildError('sign_update printed no sparkle:edSignature="…" length="…" line')
    return match.group(1), int(match.group(2))
