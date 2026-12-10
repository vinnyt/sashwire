"""Tests for scripts/test.sh's coverage export. Run: python3 -I -m unittest discover -s scripts

Each test runs test.sh with stand-in `swift` and `xcrun` commands first on
PATH, so nothing is built or tested for real.
"""

import os
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
TEST_SCRIPT = REPO_ROOT / "scripts" / "test.sh"

# Succeeds at everything except `swift test --show-codecov-path`, which
# runs CODECOV_PATH_STEP instead.
FAKE_SWIFT = """#!/bin/sh
case "$*" in
*--show-codecov-path*) CODECOV_PATH_STEP ;;
esac
exit 0
"""

# Records that the coverage export ran.
FAKE_XCRUN = """#!/bin/sh
touch "MARKER"
exit 0
"""


class CoverageExportTests(unittest.TestCase):
    def run_script(self, codecov_path_step):
        """Runs test.sh; returns (result, whether xcrun ran)."""
        with tempfile.TemporaryDirectory() as tmp:
            bin_dir = Path(tmp) / "bin"
            bin_dir.mkdir()
            marker = Path(tmp) / "exported"
            swift = FAKE_SWIFT.replace("CODECOV_PATH_STEP", codecov_path_step)
            self.write_tool(bin_dir / "swift", swift)
            self.write_tool(bin_dir / "xcrun", FAKE_XCRUN.replace("MARKER", str(marker)))

            result = subprocess.run(
                [str(TEST_SCRIPT)],
                capture_output=True,
                text=True,
                env={"HOME": os.environ.get("HOME", tmp), "PATH": f"{bin_dir}:/usr/bin:/bin"},
                timeout=60,
            )
            return result, marker.exists()

    @staticmethod
    def write_tool(path, script):
        path.write_text(script)
        path.chmod(0o755)

    def test_stops_when_the_codecov_path_command_fails(self):
        result, exported = self.run_script("exit 1")

        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(exported, "coverage was exported without a report path")

    def test_stops_when_the_codecov_path_is_empty(self):
        result, exported = self.run_script("exit 0")

        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(exported, "coverage was exported without a report path")
        self.assertIn("no coverage path", result.stderr)


# Records the one variable the test reads, then succeeds.
RECORDING_SWIFT = """#!/bin/sh
printf '%s' "${RUNNER_TRACKING_ID-unset}" > "MARKER"
exit 0
"""
# The shape of the Actions runner's per-job RUNNER_TRACKING_ID.
TRACKING_ID = "github_0f6c1c2e-7a54-4b8e-9d2f-3c1e5a7b9d10"


class CleanEnvironmentTests(unittest.TestCase):
    """test.sh runs again under env -i; the runner's RUNNER_TRACKING_ID
    must survive it, so the runner stops what SwiftPM leaves running when
    the CI job ends."""

    def swift_sees(self, extra):
        with tempfile.TemporaryDirectory() as tmp:
            bin_dir = Path(tmp) / "bin"
            bin_dir.mkdir()
            marker = Path(tmp) / "tracking-id"
            swift = RECORDING_SWIFT.replace("MARKER", str(marker))
            CoverageExportTests.write_tool(bin_dir / "swift", swift)
            CoverageExportTests.write_tool(bin_dir / "xcrun", "#!/bin/sh\nexit 0\n")
            env = {"HOME": os.environ.get("HOME", tmp), "PATH": f"{bin_dir}:/usr/bin:/bin", **extra}

            subprocess.run([str(TEST_SCRIPT)], capture_output=True, text=True, env=env, timeout=60)
            return marker.read_text() if marker.exists() else None

    def test_keeps_the_runners_tracking_id(self):
        self.assertEqual(self.swift_sees({"RUNNER_TRACKING_ID": TRACKING_ID}), TRACKING_ID)

    def test_adds_none_when_unset(self):
        self.assertEqual(self.swift_sees({}), "unset")


if __name__ == "__main__":
    unittest.main()
