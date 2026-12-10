"""Tests that the scripts load with the self-hosted runner's Python. Run:
python3 -I -m unittest discover -s scripts

The runner puts /usr/bin first on its PATH (docs/RUNNER.md), so
releases run macOS's /usr/bin/python3, 3.9 today, whatever newer Python
a developer or CI runs the tests with. A 3.10+ form such as
`int | None` in a class body, or `match`, breaks every release at Build.
"""

import subprocess
import unittest
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parent
RUNNER_PYTHON = Path("/usr/bin/python3")
# What the runner's jobs get (docs/RUNNER.md); HOME for Python's own use.
RUNNER_ENV = {
    "HOME": str(Path.home()),
    "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin",
    "LANG": "en_US.UTF-8",
}
# Seconds: importing every module takes well under one.
IMPORT_TIMEOUT = 60


def modules():
    """Every script's module name, tests included."""
    return sorted(path.stem for path in SCRIPTS.glob("*.py"))


@unittest.skipUnless(RUNNER_PYTHON.exists(), "needs macOS's /usr/bin/python3")
class RunnerPythonTests(unittest.TestCase):
    def test_every_script_imports_with_the_runners_python(self):
        names = modules()
        self.assertIn("release_site", names)
        load = f"import sys; sys.path.insert(0, {str(SCRIPTS)!r}); import {', '.join(names)}"

        result = subprocess.run(
            [str(RUNNER_PYTHON), "-I", "-c", load],
            env=RUNNER_ENV,
            capture_output=True,
            text=True,
            timeout=IMPORT_TIMEOUT,
        )

        self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == "__main__":
    unittest.main()
