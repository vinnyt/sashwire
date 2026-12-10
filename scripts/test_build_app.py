"""Tests for build_app.py. Run: python3 -I -m unittest discover -s scripts

No test runs swift, codesign or any other tool: FakeRunner stands in for
subprocess.run, and every file the script writes goes to a temp dir.
"""

import contextlib
import io
import os
import plistlib
import re
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

import build_app
import build_steps
from test_sparkle_bundle import make_framework, otool_listing

TEAM_ID = "6M4Q9X8ZTT"
DEVELOPER_ID_HASH = "0123456789ABCDEF0123456789ABCDEF01234567"
OTHER_HASH = "FEDCBA9876543210FEDCBA9876543210FEDCBA98"
# CI's release keychain.
KEYCHAIN = Path("/ci/release.keychain-db")
CONFIGURATIONS = ("debug", "release")
ALLOWED_ENV = {"HOME", "PATH", "TMPDIR", "LANG", "DEVELOPER_DIR"}
# Stands in for a secret in the developer's shell; must never reach a tool.
SHELL_SECRET = "must-not-leak"
# The shape of the Actions runner's per-job RUNNER_TRACKING_ID.
TRACKING_ID = "github_0f6c1c2e-7a54-4b8e-9d2f-3c1e5a7b9d10"
# Verbatim from the plan's Global Constraints.
FEED_URL = "https://sashwire.homelab.digital/updates/appcast.xml"
SPARKLE_PUBLIC_KEY = "lrUyB7L5xIw3PgqMQnQ6WX44bz2SMQm5OvlaaVPKPA8="
# What `otool` prints for an executable that finds Sparkle, and one that can't.
FINDS_SPARKLE = otool_listing("Sashwire", (None, ["@executable_path/../Frameworks"]))
MISSES_SPARKLE = otool_listing("Sashwire", (None, ["@loader_path"]))


def identity_listing(*identities):
    """Mimics `security find-identity -v -p codesigning`: (hash, name) pairs."""
    lines = [
        f'  {index}) {digest} "{name}"'
        for index, (digest, name) in enumerate(identities, start=1)
    ]
    lines.append(f"     {len(identities)} valid identities found")
    return "\n".join(lines) + "\n"


class FakeRunner:
    """Stands in for subprocess.run. Records every call; answers with the
    stdout in `outputs` for any command containing that argument; exits
    with `exit_codes[program]`, raising CalledProcessError (with `stderr`)
    when checked (check defaults to True, as build_app's runner does);
    raises `raises[program]` instead of running that program."""

    def __init__(self, outputs=None, exit_codes=None, raises=None, stderr="error: failed"):
        self.outputs = outputs or {}
        self.exit_codes = exit_codes or {}
        self.raises = raises or {}
        self.stderr = stderr
        self.calls = []

    def __call__(self, cmd, **kwargs):
        self.calls.append((list(cmd), kwargs))
        if cmd[0] in self.raises:
            raise self.raises[cmd[0]]

        stdout = next((out for arg, out in self.outputs.items() if arg in cmd), "")
        code = self.exit_codes.get(cmd[0], 0)
        if code != 0 and kwargs.get("check", True):
            raise subprocess.CalledProcessError(code, cmd, output=stdout, stderr=self.stderr)
        return subprocess.CompletedProcess(cmd, code, stdout=stdout, stderr="")

    def commands(self):
        return [cmd for cmd, _ in self.calls]

    def envs(self):
        return [kwargs.get("env") for _, kwargs in self.calls]


def make_executable(path, content="binary"):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content)
    path.chmod(0o755)


def is_executable(path):
    return bool(path.stat().st_mode & stat.S_IXUSR)


class TempDirTestCase(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        # Canonical (/private/var/...), as main resolves --output.
        self.tmp = Path(tmp.name).resolve()


class VersionTests(unittest.TestCase):
    def test_read_release(self):
        source = 'enum V {\n    public static let release = "0.1.0-dev"\n}\n'

        self.assertEqual(build_app.read_release(source), "0.1.0-dev")

    def test_read_release_without_release_fails(self):
        with self.assertRaises(build_app.BuildError):
            build_app.read_release("public static let protocolVersion: UInt16 = 1\n")

    def test_bundle_version(self):
        for release, expected in [("0.1.0-dev", "0.1.0"), ("1.2.3", "1.2.3"), ("2.0.1+7", "2.0.1")]:
            with self.subTest(release=release):
                self.assertEqual(build_app.bundle_version(release), expected)

    def test_bundle_version_rejects_non_semantic_versions(self):
        for release in ["1.2", "v1.2.3", "", "1.2.3.4"]:
            with self.subTest(release=release):
                with self.assertRaises(build_app.BuildError):
                    build_app.bundle_version(release)


class InfoPlistTests(unittest.TestCase):
    DEV = {
        "CFBundleIdentifier": "org.vinnyt.sashwire",
        "CFBundleName": "Sashwire",
        "CFBundleExecutable": "Sashwire",
        "CFBundlePackageType": "APPL",
        "CFBundleInfoDictionaryVersion": "6.0",
        "CFBundleShortVersionString": "0.1.0",
        "CFBundleVersion": "0.1.0",
        "LSMinimumSystemVersion": "15.0",
        "LSUIElement": True,
        "CFBundleIconFile": "AppIcon",
        "SUPublicEDKey": SPARKLE_PUBLIC_KEY,
    }

    def test_dev_build_has_the_key_but_no_feed(self):
        # Exact, so no SUFeedURL or other feed key: a dev build never checks
        # for updates.
        self.assertEqual(build_app.info_plist("0.1.0", build_app.Feed.NONE), self.DEV)

    def test_release_build_updates_itself_from_the_feed(self):
        expected = {
            **self.DEV,
            "SUFeedURL": FEED_URL,
            "SUEnableAutomaticChecks": True,
            "SUAutomaticallyUpdate": False,
            "SURequireSignedFeed": True,
            "SUVerifyUpdateBeforeExtraction": True,
        }

        self.assertEqual(build_app.info_plist("0.1.0", build_app.Feed.RELEASE), expected)


class ConstantsTests(unittest.TestCase):
    def test_identifiers(self):
        self.assertEqual(build_app.APP_ID, "org.vinnyt.sashwire")
        self.assertEqual(build_app.CLI_ID, "org.vinnyt.sashwire.cli")
        self.assertEqual(build_app.TEAM_ID, TEAM_ID)

    def test_requirements(self):
        # Verbatim from the plan's Global Constraints.
        cli = (
            "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] "
            'and certificate leaf[subject.OU] = "6M4Q9X8ZTT" '
            'and identifier "org.vinnyt.sashwire.cli" '
            'and !(entitlement["com.apple.security.get-task-allow"] exists) '
            'and !(entitlement["com.apple.security.cs.disable-library-validation"] exists) '
            'and !(entitlement["com.apple.security.cs.allow-dyld-environment-variables"] exists)'
        )
        app = (
            "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] "
            'and certificate leaf[subject.OU] = "6M4Q9X8ZTT" '
            'and identifier "org.vinnyt.sashwire"'
        )

        self.assertEqual(build_app.CLI_REQUIREMENT, cli)
        self.assertEqual(build_app.APP_REQUIREMENT, app)

    def test_requirements_match_swift(self):
        # The CLI and the app check each other against CodeRequirements.swift;
        # it must hold the requirements and team this script signs with. Each
        # requirement spans lines joined by Swift's `\#` line continuation,
        # which drops the line break and the next line's indentation; joined
        # the same way, whole lines are compared, so the app's can't match
        # inside the CLI's.
        swift = (
            build_app.ROOT / "Sources" / "SashwireCore" / "Security" / "CodeRequirements.swift"
        ).read_text()
        joined = re.sub(r"\\#\n[ ]*", "", swift)
        lines = [line.strip() for line in joined.splitlines()]
        self.assertIn(build_app.CLI_REQUIREMENT, lines)
        self.assertIn(build_app.APP_REQUIREMENT, lines)

        team = re.search(r'static let teamID = "([^"]*)"', swift)
        self.assertIsNotNone(team)
        self.assertEqual(team.group(1), build_app.TEAM_ID)

    def test_sparkle_constants(self):
        self.assertEqual(build_app.FEED_URL, FEED_URL)
        self.assertEqual(build_app.SPARKLE_PUBLIC_KEY, SPARKLE_PUBLIC_KEY)

    def test_license_names_match_swift(self):
        # The About window reads the licenses by these names (AboutContent.swift).
        swift = (build_app.ROOT / "Sources" / "SashwireAppCore" / "AboutContent.swift").read_text()
        for _, name in build_app.LICENSES:
            self.assertIn(f'"{name}"', swift)
        self.assertEqual(
            [name for _, name in build_app.LICENSES],
            ["Sashwire-LICENSE.txt", "Sparkle-LICENSE.txt"],
        )

    def test_helper_path_matches_swift(self):
        # The CLI and setup take the helper's path from BundleLayout.swift;
        # it must name the place this script copies the CLI to.
        swift = (build_app.ROOT / "Sources" / "SashwireCore" / "BundleLayout.swift").read_text()
        self.assertIn(f'"/Contents/Helpers/{build_app.CLI_PRODUCT}"', swift)


class FindIdentityTests(unittest.TestCase):
    def test_find_identity(self):
        listing = identity_listing(
            (OTHER_HASH, "Apple Development: Example (ABCDE12345)"),
            (DEVELOPER_ID_HASH, f"Developer ID Application: Example ({TEAM_ID})"),
        )

        self.assertEqual(build_app.find_identity(listing), DEVELOPER_ID_HASH)

    def test_find_identity_ignores_other_teams_and_certificate_kinds(self):
        listing = identity_listing(
            (OTHER_HASH, "Developer ID Application: Someone Else (ABCDE12345)"),
            (DEVELOPER_ID_HASH, f"Apple Development: Example ({TEAM_ID})"),
        )

        with self.assertRaisesRegex(build_app.BuildError, TEAM_ID):
            build_app.find_identity(listing)

    def test_find_identity_without_match_fails(self):
        with self.assertRaisesRegex(build_app.BuildError, TEAM_ID):
            build_app.find_identity(identity_listing())

    def test_lookup_searches_only_a_given_keychain(self):
        lookup = ["security", "find-identity", "-v", "-p", "codesigning"]

        self.assertEqual(build_app.identity_lookup(), lookup)
        self.assertEqual(build_app.identity_lookup(KEYCHAIN), lookup + [str(KEYCHAIN)])

    def test_find_identity_with_two_matches_fails(self):
        listing = identity_listing(
            (DEVELOPER_ID_HASH, f"Developer ID Application: Example ({TEAM_ID})"),
            (OTHER_HASH, f"Developer ID Application: Example ({TEAM_ID})"),
        )

        with self.assertRaisesRegex(build_app.BuildError, TEAM_ID):
            build_app.find_identity(listing)


class CleanEnvTests(unittest.TestCase):
    def test_the_runner_adds_only_the_variables_given(self):
        calls = []

        def run(cmd, **kwargs):
            calls.append(kwargs["env"])
            return subprocess.CompletedProcess(cmd, 0, stdout="", stderr="")

        environ = {"HOME": "/Users/dev", "PATH": "/usr/bin", "GITHUB_TOKEN": SHELL_SECRET}
        build_app.runner(run, environ)(["true"])
        build_app.runner(run, environ, {"xcrun_nocache": "1"})(["true"])

        clean = build_app.clean_env(environ)
        self.assertEqual(calls, [clean, {**clean, "xcrun_nocache": "1"}])
    def test_keeps_only_build_variables(self):
        environ = {
            "HOME": "/Users/dev",
            "PATH": "/usr/bin:/bin",
            "TMPDIR": "/var/tmp/x/",
            "LANG": "en_GB.UTF-8",
            "DEVELOPER_DIR": "/Applications/Xcode.app/Contents/Developer",
            "GITHUB_TOKEN": SHELL_SECRET,
            "SSH_AUTH_SOCK": "/tmp/agent",
        }

        expected = {key: environ[key] for key in ALLOWED_ENV}
        self.assertEqual(build_app.clean_env(environ), expected)

    def test_passes_the_runners_tracking_id_when_set(self):
        # When a job ends, the Actions runner stops the processes that
        # still carry the job's RUNNER_TRACKING_ID, an opaque
        # `github_<uuid>`, not a secret: every tool, and whatever it
        # leaves running, must carry it too. Nothing else is added.
        base = {"HOME": "/Users/dev", "PATH": "/usr/bin", "GITHUB_TOKEN": SHELL_SECRET}
        tracked = {**base, "RUNNER_TRACKING_ID": TRACKING_ID}

        with_id = build_app.clean_env(tracked)
        without = build_app.clean_env(base)

        self.assertEqual(with_id, {**without, "RUNNER_TRACKING_ID": TRACKING_ID})
        self.assertNotIn("RUNNER_TRACKING_ID", without)
        empty = build_app.clean_env({**base, "RUNNER_TRACKING_ID": ""})
        self.assertNotIn("RUNNER_TRACKING_ID", empty)

    def test_fills_defaults_like_test_sh(self):
        environ = {"HOME": "/Users/dev", "PATH": "/usr/bin", "LANG": ""}

        env = build_app.clean_env(environ)

        self.assertEqual(env["TMPDIR"], "/tmp")
        self.assertEqual(env["LANG"], "en_US.UTF-8")
        self.assertNotIn("DEVELOPER_DIR", env)


class BuildTests(unittest.TestCase):
    def test_build_commands(self):
        root = Path("/work/sashwire")
        for configuration in CONFIGURATIONS:
            with self.subTest(configuration=configuration):
                fake = FakeRunner(outputs={"--show-bin-path": "/work/sashwire/.build/x/bin\n"})

                bin_dir = build_app.build(fake, root, configuration)

                # The scratch path (.build, as by default) names a file in
                # the checkout in swift build's arguments, where the
                # release's build job finds it.
                scratch = str(root / ".build")
                base = ["swift", "build", "--scratch-path", scratch, "-c", configuration]
                expected = [
                    base + ["--product", "sashwire"],
                    base + ["--product", "SashwireApp"],
                    base + ["--show-bin-path"],
                ]
                self.assertEqual(fake.commands(), expected)
                self.assertEqual(bin_dir, Path("/work/sashwire/.build/x/bin"))
                for _, kwargs in fake.calls:
                    self.assertEqual(kwargs.get("cwd"), root)

    def test_universal_build_commands(self):
        root = Path("/work/sashwire")
        fake = FakeRunner(outputs={"--show-bin-path": "/work/sashwire/.build/u/bin\n"})

        bin_dir = build_app.build(fake, root, "release", build_app.Arch.UNIVERSAL)

        base = ["swift", "build", "--scratch-path", str(root / ".build"), "-c", "release"]
        base += ["--arch", "arm64", "--arch", "x86_64"]
        expected = [
            base + ["--product", "sashwire"],
            base + ["--product", "SashwireApp"],
            base + ["--show-bin-path"],
        ]
        self.assertEqual(fake.commands(), expected)
        self.assertEqual(bin_dir, Path("/work/sashwire/.build/u/bin"))

    def test_build_without_bin_path_fails(self):
        with self.assertRaises(build_app.BuildError):
            build_app.build(FakeRunner(), Path("/work/sashwire"), "debug")


class AssembleTests(TempDirTestCase):
    def setUp(self):
        super().setUp()
        self.bin_dir = self.tmp / "bin"
        make_executable(self.bin_dir / "SashwireApp", "app binary")
        make_executable(self.bin_dir / "sashwire", "cli binary")
        make_framework(self.bin_dir)
        self.out_dir = self.tmp / "out"

    def read_info(self, app):
        with open(app / "Contents" / "Info.plist", "rb") as handle:
            return plistlib.load(handle)

    def test_bundle_layout(self):
        app = build_app.assemble(self.bin_dir, self.out_dir, "0.1.0")

        self.assertEqual(app, self.out_dir / "Sashwire.app")
        main = app / "Contents" / "MacOS" / "Sashwire"
        helper = app / "Contents" / "Helpers" / "sashwire"
        self.assertEqual(main.read_text(), "app binary")
        self.assertEqual(helper.read_text(), "cli binary")
        self.assertTrue(is_executable(main))
        self.assertTrue(is_executable(helper))
        self.assertEqual(self.read_info(app), build_app.info_plist("0.1.0", build_app.Feed.NONE))

    def test_copies_sparkle_framework_with_its_symlinks(self):
        app = build_app.assemble(self.bin_dir, self.out_dir, "0.1.0")

        # Where the app's rpath, @executable_path/../Frameworks, finds it.
        framework = app / "Contents" / "Frameworks" / "Sparkle.framework"
        current = framework / "Versions" / "Current"
        self.assertTrue(current.is_symlink())
        self.assertEqual(os.readlink(current), "B")
        self.assertEqual((framework / "Sparkle").read_text(), "framework binary")

    def test_release_bundle_names_the_feed(self):
        app = build_app.assemble(self.bin_dir, self.out_dir, "0.1.0", build_app.Feed.RELEASE)

        expected = build_app.info_plist("0.1.0", build_app.Feed.RELEASE)
        self.assertEqual(self.read_info(app), expected)

    def test_copies_are_executable_even_if_sources_are_not(self):
        (self.bin_dir / "sashwire").chmod(0o644)

        app = build_app.assemble(self.bin_dir, self.out_dir, "0.1.0")

        self.assertTrue(is_executable(app / "Contents" / "Helpers" / "sashwire"))

    def test_resources_hold_both_licenses(self):
        app = build_app.assemble(self.bin_dir, self.out_dir, "0.1.0")

        # The About window's Licenses reads them; shipping Sparkle needs its own.
        resources = app / "Contents" / "Resources"
        root = build_app.ROOT
        sashwire = resources / "Sashwire-LICENSE.txt"
        sparkle = resources / "Sparkle-LICENSE.txt"
        self.assertEqual(sashwire.read_bytes(), (root / "LICENSE").read_bytes())
        self.assertEqual(sparkle.read_bytes(), (root / "ThirdParty/Sparkle/LICENSE").read_bytes())
        self.assertIn("GNU GENERAL PUBLIC LICENSE", sashwire.read_text())
        self.assertIn("Andy Matuschak", sparkle.read_text())

    def test_rebuild_removes_stale_files(self):
        stale = self.out_dir / "Sashwire.app" / "Contents" / "Resources" / "old.txt"
        stale.parent.mkdir(parents=True)
        stale.write_text("left over")

        app = build_app.assemble(self.bin_dir, self.out_dir, "0.1.0")

        self.assertFalse(stale.exists())
        self.assertTrue((app / "Contents" / "MacOS" / "Sashwire").exists())


class IconTests(TempDirTestCase):
    def setUp(self):
        super().setUp()
        self.source = self.tmp / "logo.png"
        self.app = self.tmp / "out" / "Sashwire.app"
        self.iconset = self.tmp / "out" / "AppIcon.iconset"

    def test_iconset_entries(self):
        expected = [
            ("icon_16x16.png", 16),
            ("icon_16x16@2x.png", 32),
            ("icon_32x32.png", 32),
            ("icon_32x32@2x.png", 64),
            ("icon_128x128.png", 128),
            ("icon_128x128@2x.png", 256),
            ("icon_256x256.png", 256),
            ("icon_256x256@2x.png", 512),
            ("icon_512x512.png", 512),
            ("icon_512x512@2x.png", 1024),
        ]

        self.assertEqual(build_app.iconset_entries(), expected)

    def test_icon_commands_exact(self):
        fake = FakeRunner()

        build_app.make_icon(fake, self.source, self.app)

        icns = self.app / "Contents" / "Resources" / "AppIcon.icns"
        resize = ["sips", "-s", "format", "png", "-z"]
        expected = [
            resize + [str(n), str(n), str(self.source), "--out", str(self.iconset / name)]
            for name, n in build_app.iconset_entries()
        ]
        expected.append(["iconutil", "--convert", "icns", "--output", str(icns), str(self.iconset)])
        self.assertEqual(fake.commands(), expected)

    def test_returns_icns_path(self):
        icns = build_app.make_icon(FakeRunner(), self.source, self.app)

        expected = self.tmp / "out" / "Sashwire.app" / "Contents" / "Resources" / "AppIcon.icns"
        self.assertEqual(icns, expected)

    def test_creates_resources_directory(self):
        bin_dir = self.tmp / "bin"
        make_executable(bin_dir / "SashwireApp")
        make_executable(bin_dir / "sashwire")
        make_framework(bin_dir)
        app = build_app.assemble(bin_dir, self.tmp / "out", "0.1.0")

        build_app.make_icon(FakeRunner(), self.source, app)

        self.assertTrue((app / "Contents" / "Resources").is_dir())

    def test_iconset_removed(self):
        build_app.make_icon(FakeRunner(), self.source, self.app)

        self.assertFalse(self.iconset.exists())

    def test_iconset_removed_when_iconutil_fails(self):
        fake = FakeRunner(exit_codes={"iconutil": 1})

        with self.assertRaises(subprocess.CalledProcessError):
            build_app.make_icon(fake, self.source, self.app)

        self.assertFalse(self.iconset.exists())

    def test_stale_iconset_is_not_packed(self):
        stale = self.iconset / "old.png"
        stale.parent.mkdir(parents=True)
        stale.write_text("left over")
        packed = []
        fake = FakeRunner()

        # Records what the iconset holds each time iconutil packs it.
        def run(cmd, **kwargs):
            if cmd[0] == "iconutil":
                packed.append([path.name for path in self.iconset.iterdir()])
            return fake(cmd, **kwargs)

        build_app.make_icon(run, self.source, self.app)

        # Once, so an empty record can't pass for a clean iconset.
        self.assertEqual(len(packed), 1)
        self.assertNotIn("old.png", packed[0])

    def test_icon_source_is_1024_png(self):
        header = build_app.ICON_SOURCE.read_bytes()[:24]

        self.assertTrue(header.startswith(b"\x89PNG\r\n\x1a\n"))
        # IHDR is the first chunk: width, then height, big-endian.
        self.assertEqual(int.from_bytes(header[16:20], "big"), 1024)
        self.assertEqual(int.from_bytes(header[20:24], "big"), 1024)


class SignTests(unittest.TestCase):
    APP = Path("/out/Sashwire.app")
    HELPER = "/out/Sashwire.app/Contents/Helpers/sashwire"
    SPARKLE = "/out/Sashwire.app/Contents/Frameworks/Sparkle.framework"
    EXECUTABLE = "/out/Sashwire.app/Contents/MacOS/Sashwire"

    def expected_commands(self, timestamp_flag, keychain=None):
        """The rpath check; then inside out: Sparkle's nested code, its
        framework, the helper, then the app that seals them; then the checks."""
        otool = [["otool", "-arch", "all", "-l", self.EXECUTABLE]]
        sign = ["codesign", "--force", "--options", "runtime", timestamp_flag]
        sign += ["--keychain", str(keychain)] if keychain else []
        signed = [
            f"{self.SPARKLE}/Versions/B/Autoupdate",
            f"{self.SPARKLE}/Versions/B/Updater.app",
            self.SPARKLE,
        ]
        app, helper = str(self.APP), self.HELPER
        commands = otool + [sign + ["--sign", DEVELOPER_ID_HASH, path] for path in signed]
        return commands + [
            sign + ["--identifier", "org.vinnyt.sashwire.cli", "--sign", DEVELOPER_ID_HASH, helper],
            sign + ["--sign", DEVELOPER_ID_HASH, app],
            ["codesign", "--verify", "--strict", "--verbose=2", app],
            ["codesign", "--verify", "--strict", f"-R={build_app.CLI_REQUIREMENT}", helper],
            ["codesign", "--verify", "--strict", f"-R={build_app.APP_REQUIREMENT}", app],
            ["codesign", "--verify", "--deep", "--strict", app],
        ]

    def test_sign_commands_exact(self):
        fake = FakeRunner(outputs={"otool": FINDS_SPARKLE})

        build_app.sign(fake, self.APP, DEVELOPER_ID_HASH)

        self.assertEqual(fake.commands(), self.expected_commands("--timestamp=none"))

    def test_secure_timestamp(self):
        fake = FakeRunner(outputs={"otool": FINDS_SPARKLE})

        build_app.sign(fake, self.APP, DEVELOPER_ID_HASH, build_app.Timestamp.SECURE)

        self.assertEqual(fake.commands(), self.expected_commands("--timestamp"))

    def test_signs_only_with_a_given_keychain(self):
        # CI's release keychain: on the owner's Mac the login keychain may
        # hold the same identity.
        fake = FakeRunner(outputs={"otool": FINDS_SPARKLE})

        build_app.sign(fake, self.APP, DEVELOPER_ID_HASH, build_app.Timestamp.SECURE, KEYCHAIN)

        self.assertEqual(fake.commands(), self.expected_commands("--timestamp", KEYCHAIN))


class InstallTests(TempDirTestCase):
    def test_install_commands(self):
        app = self.tmp / "out" / "Sashwire.app"
        home = self.tmp / "home"
        target = home / "Applications" / "Sashwire.app"
        stale = target / "Contents" / "old.txt"
        stale.parent.mkdir(parents=True)
        stale.write_text("old build")
        # pkill exits 1 when Sashwire isn't running; that must not fail.
        fake = FakeRunner(exit_codes={"pkill": 1})

        installed = build_app.install(fake, app, home)

        self.assertEqual(installed, target)
        self.assertFalse(stale.exists())
        expected = [
            ["pkill", "-x", "Sashwire"],
            ["ditto", str(app), str(target)],
            ["codesign", "--verify", "--strict", str(target)],
            ["open", str(target)],
        ]
        self.assertEqual(fake.commands(), expected)
        self.assertIs(fake.calls[0][1].get("check"), False)

    def test_install_refuses_to_replace_a_symlink(self):
        elsewhere = self.tmp / "elsewhere"
        (elsewhere / "Contents").mkdir(parents=True)
        targets = {"directory": elsewhere, "dangling": self.tmp / "missing"}
        for case, destination in targets.items():
            with self.subTest(case=case):
                home = self.tmp / f"home-{case}"
                link = home / "Applications" / "Sashwire.app"
                link.parent.mkdir(parents=True)
                link.symlink_to(destination)
                fake = FakeRunner()

                with self.assertRaisesRegex(build_app.BuildError, "refusing to replace symlink"):
                    build_app.install(fake, self.tmp / "out" / "Sashwire.app", home)

                self.assertEqual(fake.commands(), [])
                self.assertTrue(link.is_symlink())
                self.assertTrue((elsewhere / "Contents").is_dir())


class MainTests(TempDirTestCase):
    def setUp(self):
        super().setUp()
        self.bin_dir = self.tmp / "bin"
        make_executable(self.bin_dir / "SashwireApp")
        make_executable(self.bin_dir / "sashwire")
        make_framework(self.bin_dir)
        self.out_dir = self.tmp / "out"
        self.home = self.tmp / "home"
        self.environ = {
            "HOME": str(self.home),
            "PATH": "/usr/bin:/bin",
            "TMPDIR": str(self.tmp),
            "GITHUB_TOKEN": SHELL_SECRET,
        }

    def fake(self, **kwargs):
        listing = identity_listing(
            (DEVELOPER_ID_HASH, f"Developer ID Application: Example ({TEAM_ID})")
        )
        outputs = {
            "--show-bin-path": f"{self.bin_dir}\n",
            "find-identity": listing,
            "otool": FINDS_SPARKLE,
        }
        return FakeRunner(outputs=outputs, **kwargs)

    def run_main(self, fake, *args, output=None):
        argv = [f"--output={output or self.out_dir}", *args]
        stdout, stderr = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
            code = build_app.main(argv, run=fake, environ=self.environ)
        return code, stdout.getvalue(), stderr.getvalue()

    def test_builds_signs_and_prints_the_app(self):
        fake = self.fake()

        code, stdout, stderr = self.run_main(fake)

        app = self.out_dir / "Sashwire.app"
        self.assertEqual(code, 0, stderr)
        self.assertEqual(stdout.strip(), str(app))
        self.assertTrue((app / "Contents" / "MacOS" / "Sashwire").exists())
        self.assertIn(["security", "find-identity", "-v", "-p", "codesigning"], fake.commands())
        self.assertNotIn("ditto", [cmd[0] for cmd in fake.commands()])

    def test_icon_made_before_signing(self):
        fake = self.fake()

        code, _, stderr = self.run_main(fake)

        self.assertEqual(code, 0, stderr)
        programs = [cmd[0] for cmd in fake.commands()]
        # The app's signature seals Contents/Resources, icon included.
        self.assertLess(programs.index("iconutil"), programs.index("codesign"))

    def test_icon_is_made_from_the_logo(self):
        fake = self.fake()

        code, _, stderr = self.run_main(fake)

        self.assertEqual(code, 0, stderr)
        resizes = [cmd for cmd in fake.commands() if cmd[0] == "sips"]
        self.assertEqual(len(resizes), len(build_app.iconset_entries()))
        for cmd in resizes:
            self.assertIn(str(build_app.ICON_SOURCE), cmd)

    def test_icon_failure_fails_cleanly(self):
        code, _, stderr = self.run_main(self.fake(exit_codes={"iconutil": 1}))

        self.assertEqual(code, 1)
        lines = stderr.splitlines()
        self.assertEqual(len(lines), 1, stderr)
        self.assertTrue(lines[0].startswith("build_app: icon: iconutil"), lines[0])

    def test_install_prints_the_installed_app(self):
        code, stdout, stderr = self.run_main(self.fake(exit_codes={"pkill": 1}), "--install")

        self.assertEqual(code, 0, stderr)
        self.assertEqual(stdout.strip(), str(self.home / "Applications" / "Sashwire.app"))

    def test_subprocess_env_is_scrubbed(self):
        fake = self.fake(exit_codes={"pkill": 1})

        code, _, stderr = self.run_main(fake, "--install")

        self.assertEqual(code, 0, stderr)
        self.assertTrue(fake.calls)
        for cmd, env in zip(fake.commands(), fake.envs()):
            with self.subTest(cmd=cmd[0]):
                self.assertIsInstance(env, dict)
                self.assertLessEqual(set(env), ALLOWED_ENV)
                self.assertNotIn(SHELL_SECRET, env.values())

    def test_every_call_is_checked_captured_and_timed(self):
        fake = self.fake(exit_codes={"pkill": 1})

        self.run_main(fake, "--install")

        for cmd, kwargs in fake.calls:
            with self.subTest(cmd=cmd[0]):
                self.assertIs(kwargs.get("check"), cmd[0] != "pkill")
                self.assertIs(kwargs.get("capture_output"), True)
                self.assertIs(kwargs.get("text"), True)
                self.assertGreater(kwargs.get("timeout") or 0, 0)

    def test_dev_signing_flags(self):
        for configuration in CONFIGURATIONS:
            with self.subTest(configuration=configuration):
                fake = self.fake()

                code, _, stderr = self.run_main(fake, "--configuration", configuration)

                self.assertEqual(code, 0, stderr)
                signing = [cmd for cmd in fake.commands() if "--sign" in cmd]
                # Autoupdate, Updater.app, Sparkle.framework, the helper, the app.
                self.assertEqual(len(signing), 5)
                for cmd in signing:
                    # Flag names before any "=", so --entitlements=x is caught too.
                    timestamps = [arg for arg in cmd if arg.split("=", 1)[0] == "--timestamp"]
                    self.assertEqual(timestamps, ["--timestamp=none"])
                    names = {arg.split("=", 1)[0] for arg in cmd}
                    self.assertFalse(names & {"--entitlements", "--preserve-metadata", "--deep"})

    def test_dev_build_never_checks_for_updates(self):
        code, stdout, stderr = self.run_main(self.fake())

        self.assertEqual(code, 0, stderr)
        with open(Path(stdout.strip()) / "Contents" / "Info.plist", "rb") as handle:
            info = plistlib.load(handle)
        self.assertEqual(info["SUPublicEDKey"], SPARKLE_PUBLIC_KEY)
        self.assertNotIn("SUFeedURL", info)

    def test_dev_build_is_for_this_mac_only(self):
        fake = self.fake()

        code, _, stderr = self.run_main(fake)

        self.assertEqual(code, 0, stderr)
        builds = [cmd for cmd in fake.commands() if cmd[0] == "swift"]
        self.assertTrue(builds)
        for cmd in builds:
            self.assertNotIn("--arch", cmd)

    def test_an_app_that_cant_find_sparkle_is_never_signed(self):
        # It would crash at launch, and so could never update itself.
        fake = self.fake()
        fake.outputs["otool"] = MISSES_SPARKLE

        code, stdout, stderr = self.run_main(fake)

        self.assertEqual(code, 1)
        self.assertEqual(stdout, "")
        lines = stderr.splitlines()
        self.assertEqual(len(lines), 1, stderr)
        self.assertTrue(lines[0].startswith("build_app: sign: "), lines[0])
        self.assertIn("@executable_path/../Frameworks", lines[0])
        self.assertNotIn("codesign", [cmd[0] for cmd in fake.commands()])

    def test_main_fails_cleanly(self):
        code, stdout, stderr = self.run_main(self.fake(exit_codes={"codesign": 1}))

        self.assertEqual(code, 1)
        self.assertEqual(stdout, "")
        lines = stderr.splitlines()
        self.assertEqual(len(lines), 1, stderr)
        self.assertTrue(lines[0].startswith("build_app: sign: codesign"), lines[0])

    def test_missing_tool_fails_cleanly(self):
        missing = FileNotFoundError(2, "No such file or directory", "swift")

        code, _, stderr = self.run_main(self.fake(raises={"swift": missing}))

        self.assertEqual(code, 1)
        lines = stderr.splitlines()
        self.assertEqual(len(lines), 1, stderr)
        self.assertTrue(lines[0].startswith("build_app: build:"), lines[0])

    def test_missing_identity_fails_cleanly(self):
        fake = FakeRunner(outputs={"--show-bin-path": f"{self.bin_dir}\n"})

        code, _, stderr = self.run_main(fake)

        self.assertEqual(code, 1)
        self.assertIn(TEAM_ID, stderr)
        self.assertEqual(len(stderr.splitlines()), 1, stderr)
        self.assertTrue(stderr.startswith("build_app: find identity:"), stderr)
        # Looked up before building, so a missing identity fails fast.
        self.assertNotIn("swift", [cmd[0] for cmd in fake.commands()])

    def test_undecodable_tool_output_fails_cleanly(self):
        error = UnicodeDecodeError("utf-8", b"\xff", 0, 1, "invalid start byte")

        code, _, stderr = self.run_main(self.fake(raises={"security": error}))

        self.assertEqual(code, 1)
        lines = stderr.splitlines()
        self.assertEqual(len(lines), 1, stderr)
        self.assertTrue(lines[0].startswith("build_app: find identity:"), lines[0])

    def test_relative_output_is_resolved(self):
        previous = Path.cwd()
        os.chdir(self.tmp)
        self.addCleanup(os.chdir, previous)
        fake = self.fake()

        # Without resolving, "-x/Sashwire.app" would reach codesign as an option.
        code, stdout, stderr = self.run_main(fake, output="-x")

        app = (self.tmp / "-x" / "Sashwire.app").resolve()
        self.assertEqual(code, 0, stderr)
        self.assertEqual(stdout.strip(), str(app))
        for cmd in fake.commands():
            if cmd[0] == "codesign":
                self.assertTrue(cmd[-1].startswith("/"), cmd)

    def failed_build(self, stdout="", stderr=""):
        fake = self.fake(exit_codes={"swift": 1}, stderr=stderr)
        fake.outputs = {"--product": stdout, **fake.outputs}
        code, _, output = self.run_main(fake)
        self.assertEqual(code, 1)
        return output.splitlines()

    def test_failed_build_shows_errors_from_stdout(self):
        stdout = (
            "Building for debugging...\n"
            "[3/9] Compiling SashwireApp main.swift\n"
            "/src/main.swift:1:18: error: cannot convert value\n"
            "\n"
        )

        lines = self.failed_build(stdout=stdout)

        self.assertTrue(lines[0].startswith("build_app: build: swift exited with status 1"))
        self.assertIn("/src/main.swift:1:18: error: cannot convert value", "\n".join(lines))
        self.assertFalse(any("Compiling" in line for line in lines), lines)

    def test_failed_build_shows_errors_from_stderr(self):
        # What SwiftPM 6.4 prints: coloured diagnostics on stderr, a long
        # frontend command, and a last line that says nothing.
        stderr = (
            "error: SwiftCompile normal arm64 failed with a nonzero exit code.\n"
            "\x1b[1;31m/src/main.swift:1:18: error: \x1b[1;39mcannot convert value\x1b[0;0m\n"
            "Failed frontend command:\n"
            f"/usr/bin/swift-frontend {'-flag ' * 2000}\n"
            "error: Build failed\n"
        )

        lines = self.failed_build(stdout="Building for debugging...\n", stderr=stderr)

        details = [line.strip() for line in lines[1:]]
        self.assertIn("/src/main.swift:1:18: error: cannot convert value", details)
        self.assertEqual(details[-1], "error: Build failed")
        self.assertNotIn("\x1b", "\n".join(lines))
        self.assertFalse(any("swift-frontend" in line for line in lines), lines)

    def test_failed_tool_output_never_shows_the_environment(self):
        stdout = (
            "PATH=/usr/bin:/bin\n"
            f"GITHUB_TOKEN={SHELL_SECRET}\n"
            "export HOME=/Users/dev\n"
            "the build stopped\n"
        )

        shown = "\n".join(self.failed_build(stdout=stdout))

        self.assertIn("the build stopped", shown)
        for hidden in [SHELL_SECRET, "PATH=", "HOME="]:
            self.assertNotIn(hidden, shown)

    def test_failed_tool_output_is_short(self):
        stdout = "".join(f"error: problem {index}\n" for index in range(50))
        stdout += f"error: {'x' * 5000}\n"

        lines = self.failed_build(stdout=stdout)

        self.assertLessEqual(len(lines), 1 + build_steps.TOOL_OUTPUT_LINES)
        self.assertIn("error: problem 49", [line.strip() for line in lines])
        self.assertTrue(all(len(line) < 400 for line in lines), [len(line) for line in lines])


if __name__ == "__main__":
    unittest.main()
