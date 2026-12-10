#!/usr/bin/env python3
"""Builds, signs and optionally installs Sashwire.app for development.

Usage:
  build_app.py [--configuration debug|release] [--output DIR] [--install]

Builds the `sashwire` CLI and the SashwireApp executable (host
architecture), assembles DIR/Sashwire.app (default: build/) with its icon
(from docs/assets/logo-1024.png, via sips and iconutil), Sparkle and the
licenses its About window shows, signs it with the Developer ID
Application identity of TEAM_ID, and verifies it against the code
requirements the app and the CLI check at run time.

Dev builds use the hardened runtime but no secure timestamp, so offline
rebuilds work, and no update feed; release builds have both. The Screen
Recording grant survives rebuilds: the identifier and the designated
requirement stay the same.

--install replaces ~/Applications/Sashwire.app and opens it.

Every tool runs with a scrubbed environment (clean_env): the shell holds
tokens, and a failing build can print its environment.

Exit codes: 0 built, 1 a step failed (stderr names it, then shows the
failed tool's error lines).
"""

import argparse
import enum
import os
import plistlib
import re
import shutil
import subprocess
import sys
from pathlib import Path

# `python3 -I` keeps this folder off sys.path; appended, it can't shadow the stdlib.
sys.path.append(str(Path(__file__).resolve().parent))
import sparkle_bundle
from build_steps import BuildError, StepFailed, step
from sparkle_bundle import FEED_URL, SPARKLE_PUBLIC_KEY, Feed  # re-exported for release.py

APP_ID = "org.vinnyt.sashwire"
CLI_ID = "org.vinnyt.sashwire.cli"
# Contributors signing with their own Developer ID change this and
# CodeRequirements.teamID together (see docs/RELEASING.md).
TEAM_ID = "6M4Q9X8ZTT"

# What the CLI and the app require of each other (Global Constraints): a
# Developer ID Application certificate (this leaf field, which the team's
# Apple Development certificate lacks) of TEAM_ID, and the identifier.
_DEVELOPER_ID_LEAF = "certificate leaf[field.1.2.840.113635.100.6.1.13]"
_TEAM_ANCHOR = (
    f"anchor apple generic and {_DEVELOPER_ID_LEAF} "
    f'and certificate leaf[subject.OU] = "{TEAM_ID}"'
)
# The CLI's also refuses the entitlements that let a debugger or another
# library into it despite the hardened runtime; sign() gives it none.
_REFUSED_CLI_ENTITLEMENTS = (
    "com.apple.security.get-task-allow",
    "com.apple.security.cs.disable-library-validation",
    "com.apple.security.cs.allow-dyld-environment-variables",
)
CLI_REQUIREMENT = f'{_TEAM_ANCHOR} and identifier "{CLI_ID}"' + "".join(
    f' and !(entitlement["{key}"] exists)' for key in _REFUSED_CLI_ENTITLEMENTS
)
APP_REQUIREMENT = f'{_TEAM_ANCHOR} and identifier "{APP_ID}"'

ROOT = Path(__file__).resolve().parent.parent
VERSION_SOURCE = ROOT / "Sources" / "SashwireCore" / "SashwireVersion.swift"
DEFAULT_OUTPUT = ROOT / "build"

CONFIGURATIONS = ("debug", "release")
CLI_PRODUCT = "sashwire"
APP_PRODUCT = "SashwireApp"
APP_BUNDLE = "Sashwire.app"
APP_EXECUTABLE = "Sashwire"
MINIMUM_SYSTEM_VERSION = "15.0"

# (source, name in Contents/Resources): the About window's Licenses shows
# them (AboutContent.swift), and shipping Sparkle requires its license.
LICENSES = (
    (ROOT / "LICENSE", "Sashwire-LICENSE.txt"),
    (ROOT / "ThirdParty" / "Sparkle" / "LICENSE", "Sparkle-LICENSE.txt"),
)

ICON_SOURCE = ROOT / "docs" / "assets" / "logo-1024.png"
ICON_NAME = "AppIcon"
# Points. A standard iconset holds each at 1x and 2x.
ICON_SIZES = (16, 32, 128, 256, 512)

FIND_IDENTITY = ["security", "find-identity", "-v", "-p", "codesigning"]
# Hardened runtime, no entitlements; a Timestamp flag follows.
SIGN = ["codesign", "--force", "--options", "runtime"]

# Variables the tools need. Everything else in the shell stays out.
# RUNNER_TRACKING_ID, set only in an Actions job, is an opaque
# `github_<uuid>`, not a secret: when the job ends, the runner stops the
# processes that carry it, so whatever a tool leaves running must too.
PASSED_ENV = ("HOME", "PATH", "DEVELOPER_DIR", "RUNNER_TRACKING_ID")
DEFAULT_TMPDIR = "/tmp"
DEFAULT_LANG = "en_US.UTF-8"

# Seconds. A first build fetches and compiles everything; codesign may
# wait on a keychain prompt.
BUILD_TIMEOUT = 1800
TOOL_TIMEOUT = 300

EXIT_OK, EXIT_FAILED = 0, 1

RELEASE_LINE = re.compile(r'public static let release = "([^"]*)"')
# Semantic version core, optionally followed by -prerelease or +build.
SEMANTIC_VERSION = re.compile(r"(\d+\.\d+\.\d+)(?:[-+].*)?")
IDENTITY_LINE = re.compile(
    r'^\s*\d+\)\s+([0-9A-Fa-f]{40})\s+"Developer ID Application: .+ \('
    + re.escape(TEAM_ID)
    + r'\)"\s*$'
)


class Arch(enum.Enum):
    """What `build` compiles for: this Mac, or both Mac architectures."""

    HOST = ()
    UNIVERSAL = ("--arch", "arm64", "--arch", "x86_64")


class Timestamp(enum.Enum):
    """None, so dev builds sign offline, or the secure one notarization needs."""

    NONE = "--timestamp=none"
    SECURE = "--timestamp"


def read_release(swift_source):
    """Returns SashwireVersion.release from the Swift source text."""
    match = RELEASE_LINE.search(swift_source)
    if match is None:
        raise BuildError("SashwireVersion.release not found")
    return match.group(1)


def bundle_version(release):
    """Bundle versions are numbers only: "0.1.0-dev" -> "0.1.0"."""
    match = SEMANTIC_VERSION.fullmatch(release)
    if match is None:
        raise BuildError(f"release {release!r} is not a semantic version")
    return match.group(1)


def info_plist(version, feed):
    return {
        "CFBundleIdentifier": APP_ID,
        "CFBundleName": "Sashwire",
        "CFBundleExecutable": APP_EXECUTABLE,
        "CFBundlePackageType": "APPL",
        "CFBundleInfoDictionaryVersion": "6.0",
        "CFBundleShortVersionString": version,
        "CFBundleVersion": version,
        "LSMinimumSystemVersion": MINIMUM_SYSTEM_VERSION,
        # Menu bar only: no Dock icon, no main menu.
        "LSUIElement": True,
        # Finder, permission prompts and System Settings show this.
        "CFBundleIconFile": ICON_NAME,
        **sparkle_bundle.info_keys(feed),
    }


def find_identity(security_output):
    """Returns the SHA-1 of the one Developer ID Application identity for
    TEAM_ID in `security find-identity -v -p codesigning` output."""
    hashes = []
    for line in security_output.splitlines():
        match = IDENTITY_LINE.match(line)
        if match:
            hashes.append(match.group(1))

    if len(hashes) != 1:
        raise BuildError(
            f"expected one Developer ID Application identity for team {TEAM_ID}, "
            f"found {len(hashes)}"
        )
    return hashes[0]


def identity_lookup(keychain=None):
    """The command listing code-signing identities: in `keychain` only,
    when given, or else in the user's keychain search list."""
    return FIND_IDENTITY + ([str(keychain)] if keychain else [])


def clean_env(environ):
    """The minimal environment scripts/test.sh also uses."""
    env = {key: environ[key] for key in PASSED_ENV if environ.get(key)}
    env["TMPDIR"] = environ.get("TMPDIR") or DEFAULT_TMPDIR
    env["LANG"] = environ.get("LANG") or DEFAULT_LANG
    return env


def runner(run, environ, added=None):
    """Wraps subprocess.run so every call is scrubbed (clean_env, plus the
    variables in `added`), captured, timed and, unless told otherwise,
    checked."""
    env = {**clean_env(environ), **(added or {})}

    def call(cmd, *, check=True, cwd=None, timeout=TOOL_TIMEOUT):
        return run(
            cmd,
            env=env,
            check=check,
            cwd=cwd,
            capture_output=True,
            text=True,
            timeout=timeout,
        )

    return call


def build(run, root, configuration, arch=Arch.HOST):
    """Builds both products; returns SwiftPM's bin directory."""
    # The scratch path is SwiftPM's default, the checkout's .build; given,
    # it names a file in the checkout in swift build's arguments, where
    # the release's build job finds what it leaves running.
    scratch = str(root / ".build")
    base = ["swift", "build", "--scratch-path", scratch, "-c", configuration, *arch.value]
    for product in (CLI_PRODUCT, APP_PRODUCT):
        run(base + ["--product", product], cwd=root, timeout=BUILD_TIMEOUT)

    bin_path = run(base + ["--show-bin-path"], cwd=root).stdout.strip()
    if not bin_path:
        raise BuildError("swift build --show-bin-path printed nothing")
    return Path(bin_path)


def assemble(bin_dir, out_dir, version, feed=Feed.NONE):
    """Lays out a fresh, unsigned bundle:

    Sashwire.app/Contents/
        Info.plist
        MacOS/Sashwire        (SashwireApp)
        Helpers/sashwire      (the CLI)
        Frameworks/Sparkle.framework
        Resources/Sashwire-LICENSE.txt, Sparkle-LICENSE.txt
    """
    app = out_dir / APP_BUNDLE
    if app.exists():
        shutil.rmtree(app)

    contents = app / "Contents"
    _copy_executable(bin_dir / APP_PRODUCT, contents / "MacOS" / APP_EXECUTABLE)
    _copy_executable(bin_dir / CLI_PRODUCT, contents / "Helpers" / CLI_PRODUCT)
    sparkle_bundle.embed(bin_dir, app)
    _copy_licenses(contents / "Resources")
    with open(contents / "Info.plist", "wb") as handle:
        plistlib.dump(info_plist(version, feed), handle, fmt=plistlib.FMT_XML)
    return app


def _copy_executable(source, destination):
    # copyfile copies data only: extended attributes would fail
    # `codesign --verify --strict`.
    destination.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, destination)
    destination.chmod(0o755)


def _copy_licenses(resources):
    resources.mkdir(parents=True, exist_ok=True)
    for source, name in LICENSES:
        shutil.copyfile(source, resources / name)


def iconset_entries():
    """(file name, pixels) for each image of a standard iconset, e.g.
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32)."""
    entries = []
    for size in ICON_SIZES:
        entries.append((f"icon_{size}x{size}.png", size))
        entries.append((f"icon_{size}x{size}@2x.png", 2 * size))
    return entries


def make_icon(run, source, app):
    """Renders `source` into Contents/Resources/AppIcon.icns through a
    temporary AppIcon.iconset beside the bundle; returns the .icns path.
    Runs before signing, so the app's signature seals the icon."""
    resources = app / "Contents" / "Resources"
    resources.mkdir(parents=True, exist_ok=True)
    icns = resources / f"{ICON_NAME}.icns"

    # Fresh, so no stale image ends up in the icon.
    iconset = app.parent / f"{ICON_NAME}.iconset"
    if iconset.exists():
        shutil.rmtree(iconset)
    iconset.mkdir()
    try:
        for name, pixels in iconset_entries():
            size = str(pixels)
            out = str(iconset / name)
            run(["sips", "-s", "format", "png", "-z", size, size, str(source), "--out", out])
        run(["iconutil", "--convert", "icns", "--output", str(icns), str(iconset)])
    finally:
        shutil.rmtree(iconset)
    return icns


def sign(run, app, identity, timestamp=Timestamp.NONE, keychain=None):
    """Refuses an app that couldn't load Sparkle. Then signs inside out:
    Sparkle, the helper, then the app (which seals them); then verifies the
    helper and the app against the requirements the other end checks, and
    the whole bundle. With `keychain`, codesign takes the identity from it
    alone."""
    sparkle_bundle.check_rpath(run, app / "Contents" / "MacOS" / APP_EXECUTABLE)
    signing = SIGN + [timestamp.value]
    signing += ["--keychain", str(keychain)] if keychain else []
    sparkle_bundle.sign(run, app, signing + ["--sign", identity])

    helper = app / "Contents" / "Helpers" / CLI_PRODUCT
    commands = [
        signing + ["--identifier", CLI_ID, "--sign", identity, str(helper)],
        signing + ["--sign", identity, str(app)],
        ["codesign", "--verify", "--strict", "--verbose=2", str(app)],
        ["codesign", "--verify", "--strict", f"-R={CLI_REQUIREMENT}", str(helper)],
        ["codesign", "--verify", "--strict", f"-R={APP_REQUIREMENT}", str(app)],
        ["codesign", "--verify", "--deep", "--strict", str(app)],
    ]
    for command in commands:
        run(command)


def install(run, app, home):
    """Replaces <home>/Applications/Sashwire.app with `app` and opens it."""
    target = home / "Applications" / APP_BUNDLE
    # rmtree and ditto would act on the link's target (or a dangling path).
    if target.is_symlink():
        raise BuildError(f"refusing to replace symlink {target}")

    # Exits 1 when Sashwire isn't running, which is fine.
    run(["pkill", "-x", APP_EXECUTABLE], check=False)
    if target.exists():
        shutil.rmtree(target)

    target.parent.mkdir(parents=True, exist_ok=True)
    run(["ditto", str(app), str(target)])
    run(["codesign", "--verify", "--strict", str(target)])
    run(["open", str(target)])
    return target


def _make_app(run, args, environ):
    with step("read version"):
        version = bundle_version(read_release(VERSION_SOURCE.read_text(encoding="utf-8")))
    # Before building, so a missing identity fails fast.
    with step("find identity"):
        identity = find_identity(run(FIND_IDENTITY).stdout)
    with step("build"):
        bin_dir = build(run, ROOT, args.configuration)
    with step("assemble"):
        app = assemble(bin_dir, args.output, version)
    with step("icon"):
        make_icon(run, ICON_SOURCE, app)
    with step("sign"):
        sign(run, app, identity)

    if not args.install:
        return app
    with step("install"):
        home = environ.get("HOME")
        if not home:
            raise BuildError("HOME is not set")
        return install(run, app, Path(home))


def _parse_args(argv):
    parser = argparse.ArgumentParser(description="Builds, signs and installs Sashwire.app.")
    parser.add_argument("--configuration", choices=CONFIGURATIONS, default="debug")
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT, metavar="DIR")
    parser.add_argument("--install", action="store_true")
    args = parser.parse_args(argv)
    # Absolute, so no path handed to codesign or ditto can look like an option.
    args.output = args.output.resolve()
    return args


def main(argv, run=subprocess.run, environ=os.environ):
    args = _parse_args(argv)
    try:
        app = _make_app(runner(run, environ), args, environ)
    except StepFailed as failure:
        reason, *details = failure.lines
        print(f"build_app: {reason}", file=sys.stderr)
        for detail in details:
            print(f"    {detail}", file=sys.stderr)
        return EXIT_FAILED

    print(app)
    return EXIT_OK


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
