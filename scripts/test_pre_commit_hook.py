"""Tests for .githooks/pre-commit. Run: python3 -I -m unittest discover -s scripts

Each test builds a throwaway git repo, stages files, and runs the hook
directly (no commit is made, so nothing is signed or recorded).
"""

import os
import secrets
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
HOOK = REPO_ROOT / ".githooks" / "pre-commit"
CONFIGS = [".swift-format", ".swiftlint.yml", ".gitleaks.toml"]

CLEAN_SWIFT = """/// Adds one.
public func increment(_ value: Int) -> Int {
    value + 1
}
"""


def fake_github_token():
    # Assembled at runtime so this file never contains a token-shaped string.
    return "ghp" + "_" + secrets.token_hex(18)


class PreCommitHookTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.repo = Path(self.tmp.name)
        subprocess.run(["git", "init", "-q", str(self.repo)], check=True)
        for name in CONFIGS:
            shutil.copy(REPO_ROOT / name, self.repo / name)
        # Reuse the SwiftLint binary SwiftPM already fetched, if any.
        artifacts = REPO_ROOT / ".build" / "artifacts"
        if artifacts.exists():
            (self.repo / ".build").mkdir()
            (self.repo / ".build" / "artifacts").symlink_to(artifacts)

    def tearDown(self):
        self.tmp.cleanup()

    def stage(self, relative_path, content, force=False):
        path = self.repo / relative_path
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content)
        command = ["git", "add"] + (["-f"] if force else []) + [relative_path]
        subprocess.run(command, cwd=self.repo, check=True)

    def run_hook(self, env=None):
        return subprocess.run(
            [str(HOOK)],
            cwd=self.repo,
            capture_output=True,
            text=True,
            env=env or os.environ.copy(),
            timeout=120,
        )

    def test_clean_swift_file_passes(self):
        self.stage("Sources/Core/Increment.swift", CLEAN_SWIFT)

        result = self.run_hook()

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_badly_formatted_swift_is_blocked_by_swift_format(self):
        self.stage("Sources/Core/Bad.swift", "public func f( )->Int{return 1}\n")

        result = self.run_hook()

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("swift-format", result.stdout + result.stderr)

    def test_lint_violation_is_blocked_by_swiftlint(self):
        # Well formatted, but SwiftLint's custom rule bans XCTest.
        self.stage("Tests/CoreTests/OldTests.swift", "import XCTest\n")

        result = self.run_hook()

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("swiftlint", (result.stdout + result.stderr).lower())

    def test_secret_is_blocked_by_gitleaks(self):
        self.stage("notes.txt", f"token = {fake_github_token()}\n")

        result = self.run_hook()

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("gitleaks", (result.stdout + result.stderr).lower())

    def test_key_file_is_blocked_even_when_force_added(self):
        self.stage("signing/developer-id.p12", "binary-ish", force=True)

        result = self.run_hook()

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("developer-id.p12", result.stdout + result.stderr)

    def test_sparkle_key_export_is_blocked_even_when_force_added(self):
        self.stage("sparkle-private-key.txt", "c2VjcmV0\n", force=True)

        result = self.run_hook()

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("sparkle-private-key.txt", result.stdout + result.stderr)

    def test_key_and_keychain_files_are_ignored(self):
        names = [
            "sparkle-private-key.txt", "signing/AuthKey.p8", "id.key", "cert.pem",
            "developer.cer", "release.keychain-db", "build.keychain",
        ]
        result = subprocess.run(
            ["git", "-C", str(REPO_ROOT), "check-ignore", "--no-index", *names],
            capture_output=True, text=True, check=False,
        )

        self.assertEqual(result.stdout.split(), names)

    def test_env_file_is_blocked_even_when_force_added(self):
        self.stage(".env.release", "NAME=value\n", force=True)

        result = self.run_hook()

        self.assertNotEqual(result.returncode, 0)
        self.assertIn(".env.release", result.stdout + result.stderr)

    def test_uses_the_builds_swiftlint_when_none_is_on_path(self):
        # Regression (CI): with no swiftlint on PATH the hook must find the
        # binary SwiftPM fetched, even through a symlinked .build/artifacts.
        if not (self.repo / ".build" / "artifacts").exists():
            self.skipTest("run `swift build` first to fetch SwiftLint")
        self.stage("Sources/Core/Increment.swift", CLEAN_SWIFT)
        tools_dir = tempfile.TemporaryDirectory()
        self.addCleanup(tools_dir.cleanup)
        tools = Path(tools_dir.name)
        (tools / "gitleaks").symlink_to(shutil.which("gitleaks"))
        env = os.environ.copy()
        env["PATH"] = f"{tools}:/usr/bin:/bin"

        result = self.run_hook(env)

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_missing_tool_fails_with_setup_hint(self):
        self.stage("Sources/Core/Increment.swift", CLEAN_SWIFT)
        env = os.environ.copy()
        env["PATH"] = "/usr/bin:/bin"
        shutil.rmtree(self.repo / ".build", ignore_errors=True)

        result = self.run_hook(env)

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("scripts/setup-dev.sh", result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
