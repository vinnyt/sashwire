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


# Logs each run's pool setting and arguments, then succeeds. It prints no
# coverage path, so test.sh stops once the test runs are done.
LOGGING_SWIFT = """#!/bin/sh
printf '%s|%s\\n' "${LIBDISPATCH_COOPERATIVE_POOL_STRICT-unset}" "$*" >> "MARKER"
exit 0
"""


class OneThreadPoolTests(unittest.TestCase):
    """A test that blocks one of Swift's cooperative threads while it
    waits for a task can starve that task on a runner with few cores, and
    fail now and then. test.sh runs the tests again with a one-thread
    pool, where such a test fails every time."""

    def swift_runs(self):
        """Each `swift` run as (pool setting, arguments), in order."""
        with tempfile.TemporaryDirectory() as tmp:
            bin_dir = Path(tmp) / "bin"
            bin_dir.mkdir()
            log = Path(tmp) / "runs"
            CoverageExportTests.write_tool(bin_dir / "swift", LOGGING_SWIFT.replace("MARKER", str(log)))
            CoverageExportTests.write_tool(bin_dir / "xcrun", "#!/bin/sh\nexit 0\n")
            env = {"HOME": os.environ.get("HOME", tmp), "PATH": f"{bin_dir}:/usr/bin:/bin"}

            subprocess.run([str(TEST_SCRIPT)], capture_output=True, text=True, env=env, timeout=60)
            if not log.exists():
                return []
            return [tuple(line.split("|", 1)) for line in log.read_text().splitlines()]

    def test_runs_the_tests_again_with_one_thread(self):
        strict = [args for pool, args in self.swift_runs() if pool == "1"]

        # With coverage, like the first run, so it reuses that build.
        self.assertEqual(strict, ["test --enable-code-coverage"])

    def test_measures_coverage_with_the_usual_pool(self):
        runs = self.swift_runs()

        self.assertEqual(runs[0], ("unset", "test --enable-code-coverage"))
        self.assertIn(("unset", "test --show-codecov-path"), runs)


if __name__ == "__main__":
    unittest.main()
