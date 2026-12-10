#!/usr/bin/env python3
"""Fetches Sparkle's sign_update for a release, without SwiftPM.

Usage:
  sparkle_tools.py DIR

Makes DIR, which mustn't exist yet, readable by its owner only. Downloads
the archive SwiftPM fetches for Sparkle's binary target at SPARKLE_VERSION,
the version Package.resolved pins, with /usr/bin/curl over HTTPS only;
refuses it unless its SHA-256 is ARCHIVE_SHA256, before unpacking
anything; then writes its bin/sign_update, and nothing else, to
DIR/sign_update, and refuses that unless codesign finds its signature
intact and sign_update's own (TOOL_REQUIREMENT). Prints its path, which
release.py takes as --sign-update and checks again in its preflight and
just before each use.

sign_update reads the Sparkle key, so the release job, which holds the
keys, gets it from here instead of `swift package resolve`: that compiles
and runs package manifests, and reads SwiftPM's caches, which other jobs
on the runner write as the same user (CAS-105). The release from the Mac
uses it too (docs/RELEASING.md).

Every tool runs with a scrubbed environment (build_app.clean_env).

Exit codes: 0 fetched, 1 a step failed (stderr names it), 2 usage.
"""

import argparse
import hashlib
import io
import os
import subprocess
import sys
import zipfile
from pathlib import Path

# `python3 -I` keeps this folder off sys.path; appended, it can't shadow the stdlib.
sys.path.append(str(Path(__file__).resolve().parent))
import build_app
from build_steps import BuildError, StepFailed, step

# Package.resolved's Sparkle; test_sparkle_tools fails until they agree.
SPARKLE_VERSION = "2.10.1"
ARCHIVE_NAME = "Sparkle-for-Swift-Package-Manager.zip"
ARCHIVE_URL = (
    f"https://github.com/sparkle-project/Sparkle/releases/download/{SPARKLE_VERSION}/{ARCHIVE_NAME}"
)
# The checksum Sparkle's Package.swift gives for that archive at 2.10.1
# (commit ab7d71291238df6e0492143b120c9b696a35f603), which SwiftPM checks;
# a download of it hashes the same. A new Sparkle needs the new one.
ARCHIVE_SHA256 = "4c2e48a3e50ebcc2c88a58a4c7264a1a99c3c31857ce754357afb9cdb323022a"
MEMBER = "bin/sign_update"
TOOL = "sign_update"
# Sparkle signs its tools ad hoc, with no team ID to pin, so its
# designated requirement is its code directory hashes, arm64's then
# x86_64's: this exact code. A new Sparkle needs the new ones
# (`codesign -d -r- sign_update`).
TOOL_REQUIREMENT = (
    'cdhash H"2af8957e4ad39f049c3cdaa35154564606201a82"'
    ' or cdhash H"f812be8cef5273e27146c3943c08c0e6b63b193f"'
)

CURL = "/usr/bin/curl"
CODESIGN = "/usr/bin/codesign"
# Seconds, under build_app.TOOL_TIMEOUT; the archive is about 10 MB.
FETCH_TIMEOUT = 120
# Bytes: a bigger download is refused.
ARCHIVE_LIMIT = 64 << 20
# Owner only: the folder and the tool.
PRIVATE = 0o700


def download(archive):
    """curl's command fetching the pinned archive into `archive`. --disable
    first: no ~/.curlrc, which HOME would otherwise find. HTTPS only, after
    GitHub's redirect to its download host too; an HTTP error fails."""
    limits = ["--proto", "=https", "--proto-redir", "=https"]
    limits += ["--max-time", str(FETCH_TIMEOUT), "--max-filesize", str(ARCHIVE_LIMIT)]
    options = ["--disable", "--fail", "--silent", "--show-error", "--location", *limits]
    return [CURL, *options, "--output", str(archive), ARCHIVE_URL]


def fetch(run, folder):
    """Makes `folder` and leaves in it only sign_update, from the pinned
    archive, checked; returns its path. `run` is build_app.runner's."""
    with step("tools folder"):
        # Fresh: nothing put there before can pass for the tool.
        folder.mkdir(mode=PRIVATE)
    archive = folder / ARCHIVE_NAME
    with step("download"):
        run(download(archive))
    # Read once, then gone: what is unpacked is the bytes that were hashed.
    with step("checksum"):
        data = archive.read_bytes()
        archive.unlink()
        _check_checksum(data)
    with step("unpack"):
        tool = _unpack(data, folder / TOOL)
    with step("signature"):
        check_tool(run, tool)
    return tool


def _check_checksum(data):
    digest = hashlib.sha256(data).hexdigest()
    if digest != ARCHIVE_SHA256:
        pinned = f"not {ARCHIVE_SHA256} as pinned"
        raise BuildError(f"{ARCHIVE_NAME}'s SHA-256 is {digest}, {pinned}; nothing was unpacked")


def _unpack(data, tool):
    """Writes the archive `data`'s sign_update to `tool`, which mustn't
    exist; returns `tool`."""
    try:
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            content = archive.read(MEMBER)
    except (zipfile.BadZipFile, KeyError) as error:
        raise BuildError(f"{ARCHIVE_NAME} has no {MEMBER}: {error}") from error
    # O_EXCL: never through a link, never over a file.
    descriptor = os.open(tool, os.O_WRONLY | os.O_CREAT | os.O_EXCL, PRIVATE)
    with os.fdopen(descriptor, "wb") as handle:
        handle.write(content)
    return tool


def check_tool(run, tool):
    """Fails unless `tool` is an executable file, no link, whose code
    signature codesign finds intact and sign_update's (TOOL_REQUIREMENT):
    the one in the pinned archive."""
    if tool.is_symlink() or not tool.is_file() or not os.access(tool, os.X_OK):
        fetched = "fetch it with scripts/sparkle_tools.py"
        raise BuildError(f"{tool} isn't an executable file; {fetched}")
    check = [CODESIGN, "--verify", "--strict", f"-R={TOOL_REQUIREMENT}", str(tool)]
    result = run(check, check=False)
    if result.returncode != 0:
        reason = f"{tool} isn't Sparkle {SPARKLE_VERSION}'s sign_update"
        status = f"codesign exited with status {result.returncode}"
        raise BuildError(f"{reason}: {status}", result.stderr)


def _parse_args(argv):
    parser = argparse.ArgumentParser(description="Fetches Sparkle's sign_update for a release.")
    parser.add_argument("folder", type=Path, metavar="DIR")
    args = parser.parse_args(argv)
    # Absolute, so the printed path names the same file from anywhere; not
    # resolved, so a link already there is refused, not followed.
    args.folder = Path(os.path.abspath(args.folder))
    return args


def main(argv, run=subprocess.run, environ=os.environ):
    args = _parse_args(argv)
    try:
        tool = fetch(build_app.runner(run, environ), args.folder)
    except StepFailed as failure:
        reason, *details = failure.lines
        print(f"sparkle_tools: {reason}", file=sys.stderr)
        for detail in details:
            print(f"    {detail}", file=sys.stderr)
        return build_app.EXIT_FAILED

    print(tool)
    return build_app.EXIT_OK


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
