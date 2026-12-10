"""Tests for sparkle_tools.py. Run: python3 -I -m unittest discover -s scripts

No test reaches the network: FakeRun stands in for subprocess.run,
answering curl with an archive made here and codesign as told. Only
SwiftPMCopyTests runs a tool, the real codesign, and only on SwiftPM's
copies of Sparkle's tools when a build has fetched them; it and
SparklePackageTests, which reads Sparkle's Package.swift as SwiftPM
checked it out, skip without them (scripts/test.sh builds first).
"""

import contextlib
import hashlib
import io
import json
import os
import re
import shutil
import stat
import subprocess
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest import mock

import build_app
import sparkle_tools
from build_steps import BuildError, StepFailed
from test_build_app import SHELL_SECRET, make_executable

PACKAGE_RESOLVED = build_app.ROOT / "Package.resolved"
# Verbatim: the archive SwiftPM fetches for Sparkle 2.10.1's binary
# target, and its checksum in Sparkle's Package.swift at 2.10.1 (commit
# ab7d71291238df6e0492143b120c9b696a35f603), which SwiftPM checks too.
ARCHIVE_URL = (
    "https://github.com/sparkle-project/Sparkle/releases/download/2.10.1/"
    "Sparkle-for-Swift-Package-Manager.zip"
)
ARCHIVE_SHA256 = "4c2e48a3e50ebcc2c88a58a4c7264a1a99c3c31857ce754357afb9cdb323022a"
# sign_update 2.10.1's code directory hashes, arm64's then x86_64's: its
# designated requirement, as Sparkle signs it ad hoc, with no team.
TOOL_REQUIREMENT = (
    'cdhash H"2af8957e4ad39f049c3cdaa35154564606201a82"'
    ' or cdhash H"f812be8cef5273e27146c3943c08c0e6b63b193f"'
)
CURL = "/usr/bin/curl"
CODESIGN = "/usr/bin/codesign"
# The exact download: no ~/.curlrc (--disable, first), HTTPS only, also
# after GitHub's redirect to its download host, and an HTTP error fails.
CURL_OPTIONS = [
    "--disable",
    "--fail",
    "--silent",
    "--show-error",
    "--location",
    "--proto",
    "=https",
    "--proto-redir",
    "=https",
    "--max-time",
    "120",
    "--max-filesize",
    str(64 << 20),
]
# What a stand-in archive's sign_update holds.
TOOL_BYTES = b"stand-in sign_update"
# SwiftPM's copy, which `swift build` or `swift package resolve` fetch for
# Package.resolved's Sparkle; only tests use it.
SWIFTPM_SIGN_UPDATE = build_app.ROOT / ".build/artifacts/sparkle/Sparkle/bin/sign_update"
# Sparkle's Package.swift at the revision Package.resolved pins, as SwiftPM
# checked it out: it declares the archive's URL and checksum.
SPARKLE_PACKAGE = build_app.ROOT / ".build/checkouts/Sparkle/Package.swift"


def make_archive(members):
    """A zip holding `members` (name: bytes), as bytes."""
    data = io.BytesIO()
    with zipfile.ZipFile(data, "w") as archive:
        for name, content in members.items():
            archive.writestr(name, content)
    return data.getvalue()


# A stand-in for Sparkle's archive: sign_update beside the other tools.
STAND_IN = make_archive(
    {
        "LICENSE": b"license",
        "bin/sign_update": TOOL_BYTES,
        "bin/generate_keys": b"another tool",
        "bin/old_dsa_scripts/sign_update": b"an old script",
    }
)


class FakeRun:
    """Stands in for subprocess.run and records each call. curl saves
    `archive` at its --output path and exits `curl`; codesign exits
    `codesign`. A non-zero exit raises CalledProcessError when check is
    true, as subprocess.run does."""

    def __init__(self, archive=STAND_IN, curl=0, codesign=0):
        self.archive = archive
        self.codes = {CURL: curl, CODESIGN: codesign}
        self.calls = []

    def __call__(self, cmd, **kwargs):
        self.calls.append((list(cmd), kwargs))
        code = self.codes.get(cmd[0], 0)
        if cmd[0] == CURL and code == 0:
            Path(cmd[cmd.index("--output") + 1]).write_bytes(self.archive)
        stderr = f"{Path(cmd[0]).name}: failed\n" if code else ""
        if code and kwargs.get("check", True):
            raise subprocess.CalledProcessError(code, cmd, output="", stderr=stderr)
        return subprocess.CompletedProcess(cmd, code, stdout="", stderr=stderr)

    def commands(self):
        return [cmd for cmd, _ in self.calls]


def download(folder):
    return [CURL, *CURL_OPTIONS, "--output", str(folder / sparkle_tools.ARCHIVE_NAME), ARCHIVE_URL]


def signature_check(tool):
    return [CODESIGN, "--verify", "--strict", f"-R={TOOL_REQUIREMENT}", str(tool)]


class PinTests(unittest.TestCase):
    def test_the_pinned_version_is_package_resolveds_sparkle(self):
        # A Sparkle bump (Dependabot's included) fails here until the pin,
        # its SHA-256 and its code requirement are updated with it.
        resolved = json.loads(PACKAGE_RESOLVED.read_text(encoding="utf-8"))
        pins = {pin["identity"]: pin for pin in resolved["pins"]}
        sparkle = pins["sparkle"]

        version = sparkle["state"]["version"]
        self.assertEqual(sparkle_tools.SPARKLE_VERSION, version)
        releases = f"{sparkle['location']}/releases/download/{version}/"
        self.assertEqual(sparkle_tools.ARCHIVE_URL, releases + sparkle_tools.ARCHIVE_NAME)

    def test_values(self):
        self.assertEqual(sparkle_tools.ARCHIVE_URL, ARCHIVE_URL)
        self.assertEqual(sparkle_tools.ARCHIVE_SHA256, ARCHIVE_SHA256)
        self.assertEqual(sparkle_tools.TOOL_REQUIREMENT, TOOL_REQUIREMENT)
        self.assertEqual(sparkle_tools.TOOL, "sign_update")

    def test_a_download_ends_before_the_tool_timeout(self):
        self.assertLess(sparkle_tools.FETCH_TIMEOUT, build_app.TOOL_TIMEOUT)


class FetchTestCase(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name).resolve()
        self.folder = self.tmp / "sparkle"
        self.tool = self.folder / "sign_update"
        # The stand-in archive is the pinned one, unless a test says not.
        digest = hashlib.sha256(STAND_IN).hexdigest()
        patcher = mock.patch.object(sparkle_tools, "ARCHIVE_SHA256", digest)
        patcher.start()
        self.addCleanup(patcher.stop)

    def fetch_fails(self, fake, prefix):
        """fetch fails with a first line starting `prefix`; returns it."""
        with self.assertRaises(StepFailed) as failed:
            sparkle_tools.fetch(fake, self.folder)
        reason = failed.exception.lines[0]
        self.assertTrue(reason.startswith(prefix), reason)
        return reason


class FetchTests(FetchTestCase):
    def test_downloads_with_curl_over_https_only(self):
        fake = FakeRun()

        sparkle_tools.fetch(fake, self.folder)

        self.assertEqual(fake.commands()[0], download(self.folder))

    def test_leaves_only_sign_update_and_checks_its_signature(self):
        fake = FakeRun()

        tool = sparkle_tools.fetch(fake, self.folder)

        self.assertEqual(tool, self.tool)
        self.assertEqual(sorted(path.name for path in self.folder.iterdir()), ["sign_update"])
        self.assertEqual(tool.read_bytes(), TOOL_BYTES)
        # Only the runner's user may read, change or run either.
        self.assertEqual(stat.S_IMODE(tool.stat().st_mode), 0o700)
        self.assertEqual(stat.S_IMODE(self.folder.stat().st_mode), 0o700)
        self.assertEqual(fake.commands(), [download(self.folder), signature_check(tool)])

    def test_a_wrong_hash_is_refused_before_anything_is_unpacked(self):
        # The archive holds a sign_update: only the hash check stops it.
        other = hashlib.sha256(b"another archive").hexdigest()
        fake = FakeRun()

        with mock.patch.object(sparkle_tools, "ARCHIVE_SHA256", other):
            reason = self.fetch_fails(fake, "checksum: ")

        self.assertIn(hashlib.sha256(STAND_IN).hexdigest(), reason)
        self.assertIn(other, reason)
        self.assertIn("nothing was unpacked", reason)
        self.assertEqual(list(self.folder.iterdir()), [])
        self.assertEqual(fake.commands(), [download(self.folder)])

    def test_refuses_a_folder_that_is_there_already(self):
        # Fresh, so nothing put there before can pass for the tool.
        cases = {
            "folder": self.folder.mkdir,
            "file": lambda: self.folder.write_bytes(b""),
            "link": lambda: self.folder.symlink_to(self.tmp),
            "dangling link": lambda: self.folder.symlink_to(self.tmp / "nowhere"),
        }
        for case, make in cases.items():
            with self.subTest(case=case):
                make()
                fake = FakeRun()

                self.fetch_fails(fake, "tools folder: ")

                self.assertEqual(fake.commands(), [])
                if self.folder.is_dir() and not self.folder.is_symlink():
                    self.folder.rmdir()
                else:
                    self.folder.unlink()

    def test_a_failed_download_unpacks_nothing(self):
        fake = FakeRun(curl=22)

        self.fetch_fails(fake, f"download: {CURL} exited with status 22")

        self.assertEqual(list(self.folder.iterdir()), [])
        self.assertEqual(fake.commands(), [download(self.folder)])

    def test_an_archive_without_sign_update_is_refused(self):
        archive = make_archive({"bin/generate_keys": b"another tool"})
        fake = FakeRun(archive=archive)

        digest = hashlib.sha256(archive).hexdigest()
        with mock.patch.object(sparkle_tools, "ARCHIVE_SHA256", digest):
            reason = self.fetch_fails(fake, "unpack: ")

        self.assertIn("bin/sign_update", reason)
        self.assertFalse(self.tool.exists())
        self.assertEqual(fake.commands(), [download(self.folder)])

    def test_a_tool_not_signed_as_sign_update_is_refused(self):
        fake = FakeRun(codesign=3)

        reason = self.fetch_fails(fake, "signature: ")

        self.assertIn(f"{self.tool} isn't Sparkle 2.10.1's sign_update", reason)


class CheckToolTests(FetchTestCase):
    def test_codesign_checks_it_against_the_pinned_requirement(self):
        make_executable(self.tool)
        fake = FakeRun()

        sparkle_tools.check_tool(fake, self.tool)

        self.assertEqual(fake.commands(), [signature_check(self.tool)])
        self.assertIs(fake.calls[0][1].get("check"), False)

    def test_refuses_what_isnt_an_executable_file_before_codesign(self):
        target = self.tmp / "elsewhere" / "sign_update"
        make_executable(target)
        cases = {
            "missing": lambda: None,
            "a folder": self.tool.mkdir,
            "a link": lambda: self.tool.symlink_to(target),
            "not executable": lambda: self.tool.write_bytes(b"tool"),
        }
        for case, make in cases.items():
            with self.subTest(case=case):
                self.folder.mkdir()
                make()
                fake = FakeRun()

                with self.assertRaises(BuildError) as refused:
                    sparkle_tools.check_tool(fake, self.tool)

                self.assertIn(f"{self.tool} isn't an executable file", str(refused.exception))
                self.assertIn("scripts/sparkle_tools.py", str(refused.exception))
                self.assertEqual(fake.commands(), [])
                if self.tool.is_dir() and not self.tool.is_symlink():
                    self.tool.rmdir()
                elif self.tool.exists() or self.tool.is_symlink():
                    self.tool.unlink()
                self.folder.rmdir()

    def test_another_signature_is_refused_with_codesigns_lines(self):
        make_executable(self.tool)
        fake = FakeRun(codesign=3)

        with self.assertRaises(BuildError) as refused:
            sparkle_tools.check_tool(fake, self.tool)

        message = str(refused.exception)
        self.assertIn(f"{self.tool} isn't Sparkle 2.10.1's sign_update", message)
        self.assertIn("codesign exited with status 3", message)
        self.assertEqual(refused.exception.output, "codesign: failed\n")


class MainTests(FetchTestCase):
    def run_main(self, fake, *argv):
        environ = {"HOME": str(self.tmp), "PATH": "/usr/bin:/bin", "GITHUB_TOKEN": SHELL_SECRET}
        stdout, stderr = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
            code = sparkle_tools.main(list(argv), run=fake, environ=environ)
        return code, stdout.getvalue(), stderr.getvalue()

    def test_prints_only_the_tools_path(self):
        code, stdout, stderr = self.run_main(FakeRun(), str(self.folder))

        self.assertEqual(code, 0, stderr)
        self.assertEqual(stdout, f"{self.tool}\n")

    def test_every_tool_gets_the_clean_env(self):
        fake = FakeRun()

        code, _, stderr = self.run_main(fake, str(self.folder))

        self.assertEqual(code, 0, stderr)
        clean = {"HOME": str(self.tmp), "PATH": "/usr/bin:/bin"}
        clean.update({"TMPDIR": "/tmp", "LANG": "en_US.UTF-8"})
        for cmd, kwargs in fake.calls:
            with self.subTest(cmd=cmd[0]):
                self.assertEqual(kwargs.get("env"), clean)

    def test_a_relative_folder_is_resolved(self):
        previous = Path.cwd()
        os.chdir(self.tmp)
        self.addCleanup(os.chdir, previous)
        fake = FakeRun()

        code, stdout, stderr = self.run_main(fake, "sparkle")

        self.assertEqual(code, 0, stderr)
        self.assertEqual(fake.commands()[0], download(self.folder))
        self.assertEqual(stdout, f"{self.tool}\n")

    def test_a_link_given_is_refused_not_followed(self):
        nowhere = self.tmp / "nowhere"
        self.folder.symlink_to(nowhere)
        fake = FakeRun()

        code, stdout, stderr = self.run_main(fake, str(self.folder))

        self.assertEqual(code, 1)
        self.assertEqual(stdout, "")
        self.assertTrue(stderr.startswith("sparkle_tools: tools folder: "), stderr)
        self.assertFalse(nowhere.exists())
        self.assertEqual(fake.commands(), [])

    def test_a_failed_step_exits_1_and_prints_no_path(self):
        code, stdout, stderr = self.run_main(FakeRun(curl=6), str(self.folder))

        self.assertEqual(code, 1)
        self.assertEqual(stdout, "")
        self.assertTrue(stderr.startswith("sparkle_tools: download: "), stderr)

    def test_takes_exactly_one_folder(self):
        for argv in ([], [str(self.folder), str(self.tmp / "other")]):
            with self.subTest(argv=argv):
                fake = FakeRun()

                with contextlib.redirect_stderr(io.StringIO()):
                    with self.assertRaises(SystemExit) as refused:
                        self.run_main(fake, *argv)

                self.assertEqual(refused.exception.code, 2)
                self.assertEqual(fake.commands(), [])


@unittest.skipUnless(
    SWIFTPM_SIGN_UPDATE.is_file() and Path(CODESIGN).exists(),
    "needs codesign and SwiftPM's sign_update (.build/artifacts); scripts/test.sh has both",
)
class SwiftPMCopyTests(unittest.TestCase):
    """The pinned requirement is the sign_update SwiftPM fetches for
    Package.resolved's Sparkle: checked with the real codesign."""

    def test_swiftpms_sign_update_passes_the_check(self):
        run = build_app.runner(subprocess.run, os.environ)

        sparkle_tools.check_tool(run, SWIFTPM_SIGN_UPDATE)

    def test_another_sparkle_tool_is_refused(self):
        # Signed by Sparkle too, ad hoc, but not sign_update.
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        impostor = Path(tmp.name) / "sign_update"
        shutil.copyfile(SWIFTPM_SIGN_UPDATE.with_name("generate_keys"), impostor)
        impostor.chmod(0o700)
        run = build_app.runner(subprocess.run, os.environ)

        with self.assertRaises(BuildError) as refused:
            sparkle_tools.check_tool(run, impostor)

        self.assertIn("isn't Sparkle 2.10.1's sign_update", str(refused.exception))


@unittest.skipUnless(
    SPARKLE_PACKAGE.is_file(),
    "needs Sparkle's Package.swift (.build/checkouts); scripts/test.sh has it",
)
class SparklePackageTests(unittest.TestCase):
    """The pins are what Sparkle's own Package.swift declares, at the
    revision Package.resolved pins: the archive's URL and SHA-256."""

    def test_the_pins_are_what_sparkles_package_declares(self):
        text = SPARKLE_PACKAGE.read_text(encoding="utf-8")
        declared = dict(re.findall(r'^let (tag|checksum|url) = "([^"]*)"$', text, re.MULTILINE))

        self.assertEqual(declared["tag"], sparkle_tools.SPARKLE_VERSION)
        self.assertEqual(declared["checksum"], sparkle_tools.ARCHIVE_SHA256)
        url = declared["url"].replace("\\(tag)", declared["tag"])
        self.assertEqual(url, sparkle_tools.ARCHIVE_URL)


if __name__ == "__main__":
    unittest.main()
