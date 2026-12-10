#!/usr/bin/env python3
"""Builds, notarizes and publishes a Sashwire release, from a v* tag in CI
or on the owner's Mac. docs/RELEASING.md has the procedure and what to do
when a step fails.

Usage:
  release.py --updates-auth FILE --r2-account ID --sign-update FILE
             [--prebuilt DIR]
             [--notary-key FILE --notary-key-id ID --notary-issuer ID]
             [--sparkle-key FILE] [--keychain FILE] [--published DIR]
             [--no-wait]
  release.py --build-only
  release.py [--updates-auth FILE --r2-account ID] --dry-run
  release.py --wait-live --published DIR
  release.py --smoke-test --updates-auth FILE --r2-account ID

--updates-auth FILE is a curl config holding the update bucket's R2
token (`user = "ID:SECRET"`), readable only by its owner; only curl reads
it (via release_site). --r2-account ID goes with it: the Cloudflare
account the bucket is in, 32 lowercase hex digits, which names the
bucket's S3 URL. Not a credential, but no file in the repository holds
it: CI passes its R2_ACCOUNT_ID secret (so logs mask it), the Mac its
keychain's copy. A malformed one is refused unshown. --sign-update FILE is Sparkle's
sign_update as sparkle_tools.py fetched it: never a link, nor SwiftPM's
copy.

Refuses to start unless the tree is clean, HEAD is tagged vX.Y.Z,
SashwireVersion.release is exactly X.Y.Z, the bucket has no zip of this
version and its feed lists no version as new, and sign_update's code
signature is still Sparkle's (via sparkle_tools).
Then builds a universal bundle that updates itself, and only then makes
its work folder in TMPDIR, so no package plugin runs while it exists;
strips its executables' debug symbols, which name this Mac's folders,
and refuses one that still holds the checkout's or the home folder's
path; signs it with a secure timestamp and checks the code requirements
(via build_app); checks its feed keys; zips (without AppleDouble entries, then
unzips and verifies the app), notarizes, staples, zips again likewise
and checks Gatekeeper; signs the zip for Sparkle, writes the feed, signs
it with the same key, checking sign_update's signature again before
each, checks the signature covers all of it; checks the
bucket again and verifies both signatures with the key installed copies
hold, the one in the newest published zip (via release_sign and
verify_sparkle.swift); puts the zip, reads it back and compares it,
puts the feed only over the one the recheck read, copies both to
--published DIR (which mustn't exist yet) if given, then waits until the
feed's URL serves the feed just published (via release_site). Prints the
version and the zip's SHA-256.

CI runs it three times, so no key is on the runner while SwiftPM runs,
or while the release waits for the site: --build-only checks the
version and the tag, builds, and prints only SwiftPM's bin folder;
--prebuilt DIR --no-wait releases from it without building, and
stops once published; once the keys are gone, --wait-live --published
DIR only waits until the feed's URL serves DIR's feed, which needs no
token. Keys come as files (an App Store Connect API key with its IDs, the
EdDSA key), or without those options from the Mac's keychain. CI's
--keychain FILE, its temporary keychain, is the only one the identity
lookup and codesign search: a self-hosted runner's own keychains may
hold the same identity, which would make it look like several.

--dry-run needs no tag and builds the X.Y.Z of any
SashwireVersion.release (0.1.0-dev builds 0.1.0); the tree must still be
clean. It stops once the zip and the feed (with a placeholder signature,
and itself unsigned) are in a temporary folder, which it prints: nothing
is notarized, signed for Sparkle or published. With --updates-auth it
also reads the bucket, and only reads it: it refuses as a release would,
and checks the app carries the key installed copies hold.

--smoke-test checks nothing and builds nothing: it tries the token with
the release's own requests on the scratch name `smoke-test`, which the
site never serves (put, a second put the bucket must refuse, head, get,
delete), and prints what it found.

Every tool runs with a scrubbed environment (build_app.clean_env) and
without xcrun's lookup cache (NO_XCRUN_CACHE). CI and docs/RELEASING.md
set TMPDIR, where the work folder goes, to ~/.sashwire-release-work,
which SwiftPM's sandboxed plugins can't write.

Exit codes: 0 released (or built, dry run done, feed live, smoke test
passed), 1 a step failed (stderr names it, shows the failed tool's lines
and, once it exists, the work folder), 2 options that don't go together.
A `live feed` failure comes after publishing: the release is out, but
the site doesn't serve it.
"""

import argparse
import collections
import email.utils
import enum
import hashlib
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path
from xml.sax.saxutils import escape

# `python3 -I` keeps this folder off sys.path; appended, it can't shadow the stdlib.
sys.path.append(str(Path(__file__).resolve().parent))
import build_app
import release_sign
import release_site
import sparkle_bundle
import sparkle_tools
from build_app import Arch, Feed, Timestamp
from build_steps import BuildError, StepFailed, step
from release_site import FEED_NAME, SPARKLE_NAMESPACE

DOWNLOAD_BASE = "https://sashwire.homelab.digital/updates/"
SITE_URL = "https://sashwire.homelab.digital/"

RELEASE_VERSION = re.compile(r"[0-9]+\.[0-9]+\.[0-9]+")
RELEASE_CONFIGURATION = "release"
# A dry run's feed has this in place of a signature. Sparkle rejects it,
# so a dry run's output can never ship an unnotarized build.
DRY_RUN_SIGNATURE = "dry-run-not-signed"

# Checks the zip's and the feed's signatures as installed copies will,
# with CryptoKit; run as a script, so nothing is built for it.
VERIFY_SPARKLE = build_app.ROOT / "scripts" / "verify_sparkle.swift"
# Its module cache: a new folder in the work folder, removed once both
# signatures verify. The per-user one is writable by SwiftPM's sandboxed
# plugins, and its text modules name where CryptoKit's and Foundation's
# code is.
MODULE_CACHE = "module-cache"
# Every tool runs without xcrun's lookup cache, which the same plugins can
# write: xcrun reads this variable, as do the tools it stands in for
# (/usr/bin/git, strip, otool) and swift's own lookups.
NO_XCRUN_CACHE = {"xcrun_nocache": "1"}
# git reads only the repository's own config and runs no hook or
# fsmonitor, whatever its user's global config says: in CI, the build
# job runs as the same user and could write that config
# (docs/SECURITY-MODEL.md, Known limit 16).
GIT = [
    "/usr/bin/env",
    "GIT_CONFIG_GLOBAL=/dev/null",
    "GIT_CONFIG_NOSYSTEM=1",
    "git",
    "-c",
    "core.fsmonitor=false",
    "-c",
    "core.hooksPath=/dev/null",
]
# SwiftPM's folder, which a build's packages and plugins can write: no
# tool that reads a key is taken from it.
SWIFTPM_FOLDER = build_app.ROOT / ".build"

# The identity a release is signed with, and the bin folder it is
# assembled from.
Built = collections.namedtuple("Built", "identity bin_dir")

# Options only a release that publishes takes (argparse names): a dry run
# neither notarizes nor signs for Sparkle, --build-only stops before, and
# --wait-live only waits.
RELEASE_OPTIONS = (
    "prebuilt",
    "notary_key",
    "notary_key_id",
    "notary_issuer",
    "sparkle_key",
    "sign_update",
    "keychain",
    "no_wait",
)
# Where a release copies the zip and the feed it published, and where
# --wait-live reads the feed it waits for.
PUBLISHED_OPTION = "published"
NOTARY_OPTIONS = ("notary_key", "notary_key_id", "notary_issuer")
PATH_OPTIONS = ("updates_auth", "published", "prebuilt", "notary_key", "sparkle_key", "keychain")

# Every value is escaped, quotes included, so it is safe in text and in
# attributes alike.
FEED_TEMPLATE = (
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<rss version="2.0" xmlns:sparkle="{namespace}">\n'
    "  <channel>\n"
    "    <title>Sashwire</title>\n"
    "    <link>{site}</link>\n"
    "    <item>\n"
    "      <title>Sashwire {version}</title>\n"
    "      <pubDate>{published}</pubDate>\n"
    "      <sparkle:version>{version}</sparkle:version>\n"
    "      <sparkle:shortVersionString>{version}</sparkle:shortVersionString>\n"
    "      <sparkle:minimumSystemVersion>{minimum}</sparkle:minimumSystemVersion>\n"
    '      <enclosure url="{url}" length="{length}" type="application/octet-stream"'
    ' sparkle:edSignature="{signature}"/>\n'
    "    </item>\n"
    "  </channel>\n"
    "</rss>\n"
)

# What a release bundle's Info.plist must say, or it never updates itself,
# installs updates without asking, or trusts a feed that isn't signed.
FEED_KEYS = {
    "SUFeedURL": build_app.FEED_URL,
    "SUEnableAutomaticChecks": True,
    "SUAutomaticallyUpdate": False,
    "SURequireSignedFeed": True,
    "SUVerifyUpdateBeforeExtraction": True,
}


class Mode(enum.Enum):
    """A release publishes; a dry run stops once the zip and feed exist; a
    build stops once SwiftPM's universal build exists; a wait only waits
    for the site to serve the feed a release published; a smoke test only
    tries the bucket's token."""

    RELEASE = enum.auto()
    DRY_RUN = enum.auto()
    BUILD_ONLY = enum.auto()
    WAIT_LIVE = enum.auto()
    SMOKE_TEST = enum.auto()


def appcast_xml(version, published, length, signature):
    """The update feed, listing one release: `version`, published at
    `published` (an aware datetime), whose zip is `length` bytes and has
    the EdDSA `signature`."""
    values = {
        "namespace": SPARKLE_NAMESPACE,
        "site": SITE_URL,
        "version": version,
        "published": email.utils.format_datetime(published),
        "minimum": build_app.MINIMUM_SYSTEM_VERSION,
        "url": DOWNLOAD_BASE + release_site.zip_name(version),
        "length": length,
        "signature": signature,
    }
    return FEED_TEMPLATE.format(**{key: _xml(value) for key, value in values.items()})


def _xml(value):
    return escape(str(value), {'"': "&quot;"})


def _version(mode):
    """SashwireVersion.release; for a dry run, its X.Y.Z part."""
    release = build_app.read_release(build_app.VERSION_SOURCE.read_text(encoding="utf-8"))
    if mode is Mode.DRY_RUN:
        return build_app.bundle_version(release)

    if not RELEASE_VERSION.fullmatch(release):
        raise BuildError(f"SashwireVersion.release is {release}; a release needs X.Y.Z")
    return release


def _check_repository(run, version, mode):
    """A clean tree; for a release, HEAD tagged v<version> as well."""
    root = str(build_app.ROOT)
    if run([*GIT, "-C", root, "status", "--porcelain"]).stdout.strip():
        raise BuildError("the working tree has uncommitted changes")
    if mode is Mode.DRY_RUN:
        return

    tag = f"v{version}"
    if tag not in run([*GIT, "-C", root, "tag", "--points-at", "HEAD"]).stdout.split():
        raise BuildError(f"HEAD is not tagged {tag}")


def _is_executable(path):
    return path.is_file() and os.access(path, os.X_OK)


def _check_prebuilt(folder):
    """`folder` holds what assemble copies: both executables and Sparkle."""
    executables = (build_app.APP_PRODUCT, build_app.CLI_PRODUCT)
    missing = [name for name in executables if not _is_executable(folder / name)]
    if not (folder / sparkle_bundle.FRAMEWORK).is_dir():
        missing.append(sparkle_bundle.FRAMEWORK)
    if missing:
        raise BuildError(f"{folder} has no {', '.join(missing)}; pass what --build-only printed")


def _build(run):
    """The universal release build; returns SwiftPM's bin folder."""
    with step("build"):
        return build_app.build(run, build_app.ROOT, RELEASE_CONFIGURATION, Arch.UNIVERSAL)


def _private_paths(environ):
    """This Mac's paths, which no shipped executable may hold: the
    checkout and the home folder."""
    home = build_app.clean_env(environ).get("HOME")
    return tuple(path for path in (str(build_app.ROOT), home) if path)


def _executables(app):
    contents = app / "Contents"
    return [
        contents / "MacOS" / build_app.APP_EXECUTABLE,
        contents / "Helpers" / build_app.CLI_PRODUCT,
    ]


def _check_private_paths(app, private):
    """Refuses an executable in `app` that holds one of the `private`
    paths. Only reads bytes: no tool runs."""
    for executable in _executables(app):
        content = executable.read_bytes()
        found = [path for path in private if path.encode() in content]
        if found:
            name = executable.relative_to(app.parent)
            raise BuildError(f"{name} holds {', '.join(found)}; nothing was signed")


def _built(run, args):
    """Finds the identity, then builds unless --prebuilt names a bin folder
    --build-only made. Before the work folder exists: see main."""
    with step("find identity"):
        identity = build_app.find_identity(run(build_app.identity_lookup(args.keychain)).stdout)
    bin_dir = _build(run) if args.prebuilt is None else args.prebuilt
    return Built(identity, bin_dir)


def _make_app(run, version, work, private, built, keychain=None):
    """Assembles and signs the release bundle in `work` from `built`, with
    the identity in `keychain` if given. No executable may hold a
    `private` path."""
    with step("assemble"):
        app = build_app.assemble(built.bin_dir, work, version, Feed.RELEASE)
    # Debug symbols name the build folder, so the user's home and checkout
    # would ship to everyone. Only the bundle's copies are stripped.
    with step("strip"):
        for executable in _executables(app):
            run(["strip", "-S", str(executable)])
    with step("paths"):
        _check_private_paths(app, private)
    with step("icon"):
        build_app.make_icon(run, build_app.ICON_SOURCE, app)
    # Checks the rpath and the code requirements; a failure stops the
    # release before anything is zipped.
    with step("sign"):
        build_app.sign(run, app, built.identity, Timestamp.SECURE, keychain)
    with step("feed keys"):
        _check_feed_keys(app)
    return app


def _check_feed_keys(app):
    with open(app / "Contents" / "Info.plist", "rb") as handle:
        info = plistlib.load(handle)
    wrong = sorted(key for key, value in FEED_KEYS.items() if info.get(key) != value)
    # Without it, installed copies would verify no update at all.
    if not info.get("SUPublicEDKey"):
        wrong.append("SUPublicEDKey")
    if wrong:
        raise BuildError(f"the bundle wouldn't update as it should: {', '.join(wrong)} wrong")


def _installed_key(app, bucket, listing):
    """The public key installed copies check this release's zip and feed
    with: the one in the newest published zip, of the version `listing`
    (bucket.check's answer) names. The bundle carries it too, except in
    the release that changes keys, which must name it as
    sparkle_bundle.PREVIOUS_PUBLIC_KEY."""
    version, installed = bucket.published_key(listing)
    with open(app / "Contents" / "Info.plist", "rb") as handle:
        carried = plistlib.load(handle)["SUPublicEDKey"]
    previous = sparkle_bundle.PREVIOUS_PUBLIC_KEY

    if carried == installed:
        if previous is not None:
            raise BuildError(
                f"clear PREVIOUS_PUBLIC_KEY: the rotation is already out "
                f"(Sashwire {version} carries {installed})"
            )
        return installed
    if previous != installed:
        raise BuildError(
            f"the app carries {carried}, but installed copies hold {installed} "
            f"(Sashwire {version}); a release that changes keys sets "
            f"PREVIOUS_PUBLIC_KEY to the one they hold, not {previous}"
        )
    return installed


def _write_feed(folder, version, length, signature):
    feed = folder / FEED_NAME
    published = datetime.now(timezone.utc)
    feed.write_text(appcast_xml(version, published, length, signature), encoding="utf-8")
    return feed


def _summary(version, archive, mode):
    with step("summary"):
        digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    if mode is Mode.RELEASE:
        return [f"Sashwire {version} published", f"SHA-256 {digest}"]
    return [
        f"Sashwire {version} dry run: not notarized, signed for Sparkle or published",
        f"SHA-256 {digest}",
        f"Zip and feed in {archive.parent}",
    ]


def _preflight(run, args, bucket):
    """Returns the version and, when there is a `bucket` to check, its
    feed's Listing (None without one). A build checks no bucket: CI
    writes the token only once the build is done."""
    with step("version"):
        version = _version(args.mode)
    with step("repository"):
        _check_repository(run, version, args.mode)
    listing = None
    if bucket is not None:
        with step("bucket"):
            listing = bucket.check(version)
    if args.mode is Mode.DRY_RUN:
        return version, listing

    # Checked before building, so a missing or changed tool can't waste a
    # notarization; --build-only signs nothing.
    if args.mode is Mode.RELEASE:
        _check_sign_update(run, args.sign_update)
    with step("key files"):
        release_sign.check_key_files(args.notary_key, args.sparkle_key, args.keychain)
    if args.prebuilt is not None:
        with step("prebuilt"):
            _check_prebuilt(args.prebuilt)
    if args.published is not None:
        with step("published folder"):
            _check_published(args.published)
    return version, listing


def _check_published(folder):
    """--published names a folder the release makes, so it holds only
    what the release published: refused before anything is built."""
    if folder.exists() or folder.is_symlink():
        made = "--published names the folder the release makes"
        raise BuildError(f"{folder} already exists; {made}")


def _temp(environ):
    """The temporary folder the tools get (clean_env's TMPDIR)."""
    return Path(build_app.clean_env(environ)["TMPDIR"])


def _work_folder(environ):
    return Path(tempfile.mkdtemp(prefix="sashwire-release-", dir=_temp(environ))).resolve()


def _check_sign_update(run, tool):
    with step("sparkle tools"):
        sparkle_tools.check_tool(run, tool)


def _make_zip(run, version, work, private, built, keychain=None):
    """Makes the release bundle in `work` and zips it; returns both."""
    app = _make_app(run, version, work, private, built, keychain)
    archive = work / release_site.zip_name(version)
    with step("zip"):
        release_sign.zip_app(run, app, archive)
    return app, archive


def _dry_run(run, version, work, private, built, bucket, listing):
    """Stops once the zip and an unsigned feed are in `work`. With a
    `bucket`, then checks the app carries the key installed copies hold,
    as a release would; `listing` is its feed's."""
    app, archive = _make_zip(run, version, work, private, built)
    with step("feed"):
        _write_feed(work, version, archive.stat().st_size, DRY_RUN_SIGNATURE)
    if bucket is not None:
        with step("installed key"):
            _installed_key(app, bucket, listing)
    return _summary(version, archive, Mode.DRY_RUN)


def _release(run, bucket, version, work, private, built, args, clock):
    """Notarizes, signs and publishes to `bucket` what was `built`. Then,
    unless --no-wait, waits until the site serves the feed."""
    app, archive = _make_zip(run, version, work, private, built, args.keychain)
    release_sign.notarize(run, app, archive, args.notary)
    # sign_update reads the Sparkle key, and a package's plugin may have
    # replaced it while SwiftPM built: checked again just before each use.
    sign_update = args.sign_update
    _check_sign_update(run, sign_update)
    signature, length = release_sign.sign_for_sparkle(run, sign_update, archive, args.sparkle_key)
    with step("feed"):
        feed = _write_feed(work, version, length, signature)
    # Last, once nothing changes the feed: copies that require a signed
    # feed (SURequireSignedFeed) read no other.
    _check_sign_update(run, sign_update)
    release_sign.sign_feed(run, sign_update, feed, args.sparkle_key)
    # Checked again, since notarizing takes a while: another release may
    # be out meanwhile, and the key is read from the newest; a wrong one
    # would stop installed copies updating. Nothing is out yet.
    with step("bucket recheck"):
        listing = bucket.check(version)
    with step("verify signatures"):
        key = _installed_key(app, bucket, listing)
        # New, so the verifier reads no module anyone put there before.
        module_cache = work / MODULE_CACHE
        module_cache.mkdir(mode=0o700)
    release_sign.verify_signatures(run, verifier(module_cache), key, archive, signature, feed)
    # Some 30 MB, of no use once both verified.
    with step("verify signatures"):
        shutil.rmtree(module_cache)
    bucket.publish(archive, feed, listing)
    if args.published is not None:
        with step("published files"):
            _copy_published(args.published, archive, feed)
    if not args.no_wait:
        _wait_live(run, feed, work, clock)
    return _summary(version, archive, Mode.RELEASE)


def _copy_published(folder, archive, feed):
    """Copies the zip and the feed just published, and nothing else, into
    `folder`, which it makes: CI waits for that feed, then uploads both."""
    folder.mkdir()
    for path in (archive, feed):
        shutil.copyfile(path, folder / path.name)


def _wait_live(run, feed, work, clock):
    """Waits, timed by `clock`, until the feed's URL serves `feed`."""
    with step("live feed"):
        release_site.wait_until_live(run, feed, build_app.FEED_URL, work, clock)


def _text(value):
    # A CI secret that isn't set reads as an empty value.
    if not value:
        raise argparse.ArgumentTypeError("empty")
    return value


def _r2_account(value):
    # argparse shows only this message, never the value: it would become
    # the bucket URL's host.
    if release_site.R2_ACCOUNT.fullmatch(value) is None:
        raise argparse.ArgumentTypeError("not a Cloudflare account ID (32 lowercase hex digits)")
    return value


def _parse_args(argv):
    parser = argparse.ArgumentParser(description="Builds, notarizes and publishes a release.")
    parser.add_argument("--updates-auth", type=Path, metavar="FILE")
    parser.add_argument("--r2-account", type=_r2_account, metavar="ID")
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--build-only", action="store_true")
    parser.add_argument("--prebuilt", type=Path, metavar="DIR")
    parser.add_argument("--notary-key", type=Path, metavar="FILE")
    parser.add_argument("--notary-key-id", type=_text, metavar="ID")
    parser.add_argument("--notary-issuer", type=_text, metavar="ID")
    parser.add_argument("--sparkle-key", type=Path, metavar="FILE")
    parser.add_argument("--sign-update", type=Path, metavar="FILE")
    parser.add_argument("--keychain", type=Path, metavar="FILE")
    parser.add_argument("--published", type=Path, metavar="DIR")
    parser.add_argument("--no-wait", action="store_true")
    parser.add_argument("--wait-live", action="store_true")
    parser.add_argument("--smoke-test", action="store_true")
    args = parser.parse_args(argv)
    _check_options(parser, args)

    # Absolute, so no path handed to a tool can look like an option, or
    # like sign_update's "-" (standard input).
    for name in PATH_OPTIONS:
        if getattr(args, name) is not None:
            setattr(args, name, getattr(args, name).resolve())
    # Absolute too, so it is never looked up on PATH, but not resolved:
    # sparkle_tools.check_tool refuses a link, which could be pointed
    # elsewhere between the check and the use.
    if args.sign_update is not None:
        args.sign_update = Path(os.path.abspath(args.sign_update))
        if _in_swiftpm_folder(args.sign_update):
            fetched = "pass the one scripts/sparkle_tools.py fetched"
            parser.error(f"--sign-update names a file in SwiftPM's .build; {fetched}")
    args.mode = Mode.DRY_RUN if args.dry_run else Mode.RELEASE
    if args.build_only:
        args.mode = Mode.BUILD_ONLY
    if args.wait_live:
        args.mode = Mode.WAIT_LIVE
    if args.smoke_test:
        args.mode = Mode.SMOKE_TEST
    notary = (args.notary_key, args.notary_key_id, args.notary_issuer)
    args.notary = release_sign.NotaryKey(*notary) if args.notary_key else None
    return args


def _in_swiftpm_folder(path):
    """Whether `path`, as given or resolved, is in SwiftPM's folder, as
    named or resolved: .build itself may be a link."""
    folders = (SWIFTPM_FOLDER, Path(os.path.realpath(SWIFTPM_FOLDER)))
    paths = (path, Path(os.path.realpath(path)))
    return any(given.is_relative_to(folder) for given in paths for folder in folders)


def _given(args, names):
    """The options among `names` (argparse's names) given, as flags."""
    return ["--" + name.replace("_", "-") for name in names if getattr(args, name)]


def _check_options(parser, args):
    """Refuses options that don't go together; parser.error exits 2."""
    testing = ("dry_run", "build_only", "wait_live", PUBLISHED_OPTION, *RELEASE_OPTIONS)
    if args.smoke_test and (given := _given(args, testing)):
        parser.error(f"--smoke-test doesn't take {', '.join(given)}")
    if args.smoke_test and args.updates_auth is None:
        parser.error("--smoke-test needs --updates-auth: the bucket's token, as a curl config")
    waiting = ("dry_run", "build_only", "updates_auth", "r2_account", *RELEASE_OPTIONS)
    if args.wait_live and (given := _given(args, waiting)):
        parser.error(f"--wait-live doesn't take {', '.join(given)}")
    if args.wait_live and args.published is None:
        parser.error("--wait-live needs --published")
    building = ("updates_auth", "r2_account", "dry_run", PUBLISHED_OPTION, *RELEASE_OPTIONS)
    if args.build_only and (given := _given(args, building)):
        parser.error(f"--build-only doesn't take {', '.join(given)}")
    if args.dry_run and (given := _given(args, (*RELEASE_OPTIONS, PUBLISHED_OPTION))):
        parser.error(f"--dry-run doesn't take {', '.join(given)}")
    releasing = not (args.wait_live or args.build_only or args.dry_run or args.smoke_test)
    if releasing and args.updates_auth is None:
        parser.error("a release needs --updates-auth: the bucket's token, as a curl config")
    # No default: the bucket's URL names the account.
    if args.updates_auth is not None and args.r2_account is None:
        parser.error("--updates-auth needs --r2-account: the Cloudflare account the bucket is in")
    if args.r2_account is not None and args.updates_auth is None:
        parser.error("--r2-account goes with --updates-auth")
    if len(_given(args, NOTARY_OPTIONS)) not in (0, len(NOTARY_OPTIONS)):
        parser.error("--notary-key, --notary-key-id and --notary-issuer go together")
    if releasing and args.sign_update is None:
        fetched = "Sparkle's sign_update, as scripts/sparkle_tools.py fetches it"
        parser.error(f"a release needs --sign-update: {fetched}")


def verifier(module_cache):
    """The command that runs verify_sparkle.swift with `module_cache`."""
    swift = (*release_sign.XCRUN, "swift", "-module-cache-path", str(module_cache))
    return (*swift, str(VERIFY_SPARKLE))


def main(argv, run=subprocess.run, environ=os.environ, clock=release_site.Clock()):
    args = _parse_args(argv)
    tools = build_app.runner(run, environ, NO_XCRUN_CACHE)
    if args.mode is Mode.WAIT_LIVE:
        return _wait_only(tools, args.published / FEED_NAME, environ, clock)
    bucket = None
    if args.updates_auth is not None:
        bucket = release_site.Bucket(tools, args.updates_auth, _temp(environ), args.r2_account)
    if args.mode is Mode.SMOKE_TEST:
        return _smoke_only(bucket)
    try:
        version, listing = _preflight(tools, args, bucket)
        if args.mode is Mode.BUILD_ONLY:
            # The one line CI reads: the folder to pass to --prebuilt.
            return _done([_build(tools)])
        built = _built(tools, args)
        # Only once built: SwiftPM's sandboxed plugins may write the
        # temporary folder, and none runs once the work folder is there.
        with step("work folder"):
            work = _work_folder(environ)
    except StepFailed as failure:
        return _failed(failure)

    private = _private_paths(environ)
    try:
        if args.mode is Mode.DRY_RUN:
            lines = _dry_run(tools, version, work, private, built, bucket, listing)
        else:
            lines = _release(tools, bucket, version, work, private, built, args, clock)
    except StepFailed as failure:
        return _failed(failure, work)
    return _done(lines)


def _smoke_only(bucket):
    """--smoke-test: no checks and no build; only the bucket's requests."""
    try:
        lines = bucket.smoke_test()
    except StepFailed as failure:
        return _failed(failure)
    return _done(lines)


def _wait_only(run, feed, environ, clock):
    """--wait-live: no checks, no token and no tool but curl; `feed` is the
    one a release published. The work folder holds what the URL served
    last."""
    try:
        with step("work folder"):
            work = _work_folder(environ)
    except StepFailed as failure:
        return _failed(failure)
    try:
        _wait_live(run, feed, work, clock)
    except StepFailed as failure:
        return _failed(failure, work)
    return _done([])


def _done(lines):
    for line in lines:
        print(line)
    return build_app.EXIT_OK


def _failed(failure, work=None):
    """Prints the failed step and, once there is one, the work folder,
    which keeps the app, the zip and the feed."""
    reason, *details = failure.lines
    print(f"release: {reason}", file=sys.stderr)
    for detail in details:
        print(f"    {detail}", file=sys.stderr)
    if work is not None:
        print(f"release: work files are in {work}", file=sys.stderr)
    return build_app.EXIT_FAILED


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
