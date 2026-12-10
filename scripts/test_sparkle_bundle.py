"""Tests for sparkle_bundle.py. Run: python3 -I -m unittest discover -s scripts

No test runs codesign: a list records the commands, and every file goes
to a temp dir.
"""

import os
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

import build_steps
import sparkle_bundle

REPO_ROOT = Path(__file__).resolve().parent.parent
FRAMEWORKS_RPATH = "@executable_path/../Frameworks"
EXECUTABLE = Path("/out/Sashwire.app/Contents/MacOS/Sashwire")

# Sparkle.framework's code, as SwiftPM's bin directory holds it (2.10.1).
FRAMEWORK_CODE = {
    "Sparkle": "framework binary",
    "Autoupdate": "autoupdate binary",
    "Updater.app/Contents/MacOS/Updater": "updater binary",
    "XPCServices/Installer.xpc/Contents/MacOS/Installer": "installer binary",
    "XPCServices/Downloader.xpc/Contents/MacOS/Downloader": "downloader binary",
}
# Top-level links into Versions/Current, as in the real framework.
FRAMEWORK_LINKS = ("Sparkle", "Autoupdate", "Updater.app", "XPCServices", "Resources")


def make_framework(bin_dir):
    """A small Sparkle.framework laid out like the real one: everything in
    Versions/B, Versions/Current -> B, and top-level links through it."""
    framework = bin_dir / "Sparkle.framework"
    version = framework / "Versions" / "B"
    for name, content in FRAMEWORK_CODE.items():
        path = version / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content)
        path.chmod(0o755)

    info = version / "Resources" / "Info.plist"
    info.parent.mkdir(parents=True)
    info.write_text("framework info")

    (framework / "Versions" / "Current").symlink_to("B")
    for name in FRAMEWORK_LINKS:
        (framework / name).symlink_to(f"Versions/Current/{name}")
    return framework


def otool_listing(executable, *architectures):
    """Mimics `otool -arch all -l`: one (architecture, rpaths) pair per
    slice; architecture None for a thin binary."""
    lines = []
    for arch, rpaths in architectures:
        lines.append(f"{executable}:" if arch is None else f"{executable} (architecture {arch}):")
        # Not an rpath, though it names Frameworks.
        lines += [
            "Load command 0",
            "          cmd LC_LOAD_DYLIB",
            "         name @executable_path/../Frameworks/Sparkle.framework/Sparkle (offset 24)",
        ]
        for index, rpath in enumerate(rpaths, start=1):
            lines += [
                f"Load command {index}",
                "          cmd LC_RPATH",
                "      cmdsize 48",
                f"         path {rpath} (offset 12)",
            ]
    return "\n".join(lines) + "\n"


class OtoolRunner:
    """Answers every command with `stdout`, as `otool` would; records them."""

    def __init__(self, stdout):
        self.stdout = stdout
        self.commands = []

    def __call__(self, cmd):
        self.commands.append(cmd)
        return subprocess.CompletedProcess(cmd, 0, stdout=self.stdout, stderr="")


class InfoKeysTests(unittest.TestCase):
    def test_only_a_release_feed_adds_the_feed(self):
        # Fails closed: anything but Feed.RELEASE gets no feed.
        for feed in (sparkle_bundle.Feed.NONE, None, "release", True):
            with self.subTest(feed=feed):
                keys = sparkle_bundle.info_keys(feed)

                self.assertEqual(keys, {"SUPublicEDKey": sparkle_bundle.SPARKLE_PUBLIC_KEY})

    def test_a_release_reads_only_a_signed_feed(self):
        # Whoever edits the feed can't show their own text or links in
        # Sparkle's window, and no zip is unpacked before its signature is
        # checked. Sparkle won't start with the first key and not the second.
        keys = sparkle_bundle.info_keys(sparkle_bundle.Feed.RELEASE)

        self.assertIs(keys.get("SURequireSignedFeed"), True)
        self.assertIs(keys.get("SUVerifyUpdateBeforeExtraction"), True)


class RpathTests(unittest.TestCase):
    def test_rpath_matches_package_swift(self):
        # SashwireApp's linker settings must name the rpath this script checks.
        package = (REPO_ROOT / "Package.swift").read_text()

        self.assertEqual(sparkle_bundle.RPATH, FRAMEWORKS_RPATH)
        self.assertIn(f'"{FRAMEWORKS_RPATH}"', package)

    def test_passes_when_every_architecture_has_it(self):
        listings = {
            "thin": otool_listing(EXECUTABLE, (None, ["@loader_path", FRAMEWORKS_RPATH])),
            "universal": otool_listing(
                EXECUTABLE, ("x86_64", [FRAMEWORKS_RPATH]), ("arm64", [FRAMEWORKS_RPATH])
            ),
        }
        for case, listing in listings.items():
            with self.subTest(case=case):
                run = OtoolRunner(listing)

                sparkle_bundle.check_rpath(run, EXECUTABLE)

                self.assertEqual(run.commands, [["otool", "-arch", "all", "-l", str(EXECUTABLE)]])

    def test_fails_without_it(self):
        listings = {
            "no rpath": otool_listing(EXECUTABLE, (None, [])),
            "other rpaths": otool_listing(EXECUTABLE, (None, ["@loader_path", "/usr/lib/swift"])),
            "one architecture": otool_listing(
                EXECUTABLE, ("x86_64", ["@loader_path"]), ("arm64", [FRAMEWORKS_RPATH])
            ),
            "no output": "",
        }
        for case, listing in listings.items():
            with self.subTest(case=case):
                with self.assertRaises(build_steps.BuildError) as raised:
                    sparkle_bundle.check_rpath(OtoolRunner(listing), EXECUTABLE)

                self.assertIn(FRAMEWORKS_RPATH, str(raised.exception))


class TempDirTestCase(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name).resolve()


class EmbedTests(TempDirTestCase):
    def setUp(self):
        super().setUp()
        make_framework(self.tmp / "bin")
        self.app = self.tmp / "out" / "Sashwire.app"

    def test_copies_the_framework_with_its_symlinks(self):
        framework = sparkle_bundle.embed(self.tmp / "bin", self.app)

        self.assertEqual(framework, self.app / "Contents" / "Frameworks" / "Sparkle.framework")
        current = framework / "Versions" / "Current"
        self.assertTrue(current.is_symlink())
        self.assertEqual(os.readlink(current), "B")
        for name in ("Sparkle", "Autoupdate", "Updater.app", "Resources"):
            with self.subTest(link=name):
                link = framework / name
                self.assertTrue(link.is_symlink())
                self.assertEqual(os.readlink(link), f"Versions/Current/{name}")

        self.assertEqual((framework / "Sparkle").read_text(), "framework binary")
        self.assertEqual((framework / "Resources" / "Info.plist").read_text(), "framework info")
        updater = framework / "Updater.app" / "Contents" / "MacOS" / "Updater"
        self.assertEqual(updater.read_text(), "updater binary")

    def test_code_stays_executable(self):
        framework = sparkle_bundle.embed(self.tmp / "bin", self.app)

        version = framework / "Versions" / "B"
        for name in ("Sparkle", "Autoupdate", "Updater.app/Contents/MacOS/Updater"):
            with self.subTest(code=name):
                self.assertTrue((version / name).stat().st_mode & stat.S_IXUSR)

    def test_leaves_out_the_xpc_services(self):
        # Only sandboxed apps use them; Sashwire isn't sandboxed.
        framework = sparkle_bundle.embed(self.tmp / "bin", self.app)

        for path in ("XPCServices", "Versions/B/XPCServices"):
            with self.subTest(path=path):
                # lexists: a dangling link left behind would fail codesign --strict.
                self.assertFalse(os.path.lexists(framework / path))


class SignTests(unittest.TestCase):
    def test_signs_nested_code_inside_out_then_the_framework(self):
        app = Path("/out/Sashwire.app")
        framework = "/out/Sashwire.app/Contents/Frameworks/Sparkle.framework"
        codesign = ["codesign", "--sign", "IDENTITY"]
        commands = []

        sparkle_bundle.sign(commands.append, app, codesign)

        expected = [
            codesign + [f"{framework}/Versions/B/Autoupdate"],
            codesign + [f"{framework}/Versions/B/Updater.app"],
            codesign + [framework],
        ]
        self.assertEqual(commands, expected)


if __name__ == "__main__":
    unittest.main()
