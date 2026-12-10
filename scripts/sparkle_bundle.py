"""Sparkle's part of Sashwire.app: its Info.plist keys, embedding and
signing Sparkle.framework, and checking the app can load it. build_app.py
uses it; see there.

Signing follows Sparkle's sandboxing guide, "Code Signing"
(https://sparkle-project.org/documentation/sandboxing/): nested code
first, then the framework, never --deep. Sashwire isn't sandboxed and
enables no XPC service, so the framework is embedded without them, as the
guide's "Removing XPC Services" allows.
"""

import enum
import re
import shutil

from build_steps import BuildError

FEED_URL = "https://sashwire.homelab.digital/updates/appcast.xml"
# Verifies update archives; docs/RELEASING.md says where its private key lives.
SPARKLE_PUBLIC_KEY = "lrUyB7L5xIw3PgqMQnQ6WX44bz2SMQm5OvlaaVPKPA8="
# Set only in the release that changes SPARKLE_PUBLIC_KEY, to the key
# before: installed copies still hold it, so it signs that release's zip
# and feed. The release checks it is the key in the newest published zip,
# and refuses it once that zip carries SPARKLE_PUBLIC_KEY.
# docs/RELEASING.md, "If something is lost or leaked".
PREVIOUS_PUBLIC_KEY = None

FRAMEWORK = "Sparkle.framework"
# Sparkle's own code inside the framework, innermost first.
NESTED_CODE = ("Versions/B/Autoupdate", "Versions/B/Updater.app")
# Versions/B/XPCServices and its top-level link. Only sandboxed apps use them.
LEFT_OUT = shutil.ignore_patterns("XPCServices")

# SashwireApp's rpath (Package.swift): where the app looks for Sparkle.
RPATH = "@executable_path/../Frameworks"
# In `otool -l` output: an architecture's header line, a load command's
# type, and an LC_RPATH's path.
OTOOL_HEADER = re.compile(r"^\S.*:$")
OTOOL_COMMAND = re.compile(r"^\s+cmd (\S+)$")
OTOOL_PATH = re.compile(r"^\s+path (.*) \(offset \d+\)$")


class Feed(enum.Enum):
    """Whether a bundle updates itself. Only the release script's builds
    do; a dev build never checks for updates."""

    NONE = enum.auto()
    RELEASE = enum.auto()


def info_keys(feed):
    """Sparkle's Info.plist keys. Every build carries the public key."""
    keys = {"SUPublicEDKey": SPARKLE_PUBLIC_KEY}
    # Fails closed: anything but Feed.RELEASE gets no feed.
    if feed is not Feed.RELEASE:
        return keys

    keys["SUFeedURL"] = FEED_URL
    # Checks on Sparkle's own schedule (the app also asks for a check
    # every 5 minutes, see UpdateChecker), then asks at the Mac, in
    # Sparkle's update window, before installing.
    keys["SUEnableAutomaticChecks"] = True
    keys["SUAutomaticallyUpdate"] = False
    # Reads only a feed signed with the EdDSA key (release.py signs it), so
    # whoever edits the feed can't put their own text or links in Sparkle's
    # window; and checks a zip's signature before unpacking it. Sparkle
    # won't start with the first and not the second.
    keys["SURequireSignedFeed"] = True
    keys["SUVerifyUpdateBeforeExtraction"] = True
    return keys


def check_rpath(run, executable):
    """Fails unless every architecture of `executable` has RPATH. Without
    it the app can't load Sparkle: it crashes at launch, so a release
    could never update itself again."""
    listing = run(["otool", "-arch", "all", "-l", str(executable)]).stdout
    architectures = _rpaths(listing)
    if not architectures or any(RPATH not in paths for paths in architectures):
        raise BuildError(
            f"{executable.name} can't load {FRAMEWORK}: "
            f"not every architecture has the rpath {RPATH}"
        )


def _rpaths(otool_listing):
    """Each architecture's LC_RPATH paths, from `otool -l` output."""
    architectures, command = [], None
    for line in otool_listing.splitlines():
        if OTOOL_HEADER.match(line):
            architectures.append(set())
            command = None
            continue

        if match := OTOOL_COMMAND.match(line):
            command = match.group(1)
            continue

        match = OTOOL_PATH.match(line)
        if match and command == "LC_RPATH" and architectures:
            architectures[-1].add(match.group(1))
    return architectures


def framework_path(app):
    """Where the app's rpath, @executable_path/../Frameworks, finds Sparkle."""
    return app / "Contents" / "Frameworks" / FRAMEWORK


def embed(bin_dir, app):
    """Copies SwiftPM's Sparkle.framework from `bin_dir` into `app`, keeping
    its symlinks (Versions/Current -> B); returns the copy's path."""
    framework = framework_path(app)
    framework.parent.mkdir(parents=True, exist_ok=True)
    # shutil.copy copies data and mode only: extended attributes would fail
    # `codesign --verify --strict`.
    shutil.copytree(
        bin_dir / FRAMEWORK, framework, symlinks=True, ignore=LEFT_OUT, copy_function=shutil.copy
    )
    return framework


def sign(run, app, codesign):
    """Signs Sparkle's nested code, then the framework, each with the
    `codesign` command (all but the path)."""
    framework = framework_path(app)
    for path in NESTED_CODE:
        run(codesign + [str(framework / path)])
    run(codesign + [str(framework)])
