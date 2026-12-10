"""Tests that the scripts load with macOS's own Python. Run:
python3 -I -m unittest discover -s scripts

A release from the Mac (docs/RELEASING.md, Releasing from the Mac) runs
macOS's /usr/bin/python3, 3.9 today, whatever newer Python a developer
or CI runs the tests with. A 3.10+ form such as `int | None` in a class
body, or `match`, breaks that release at its first command.
"""

import subprocess
import unittest
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parent
MACOS_PYTHON = Path("/usr/bin/python3")
# A plain environment; HOME for Python's own use.
MACOS_ENV = {
    "HOME": str(Path.home()),
    "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
    "LANG": "en_US.UTF-8",
}
# Seconds: importing every module takes well under one.
IMPORT_TIMEOUT = 60


def modules():
    """Every script's module name, tests included."""
    return sorted(path.stem for path in SCRIPTS.glob("*.py"))


@unittest.skipUnless(MACOS_PYTHON.exists(), "needs macOS's /usr/bin/python3")
class MacOSPythonTests(unittest.TestCase):
    def test_every_script_imports_with_macos_python(self):
        names = modules()
        self.assertIn("release_site", names)
        load = f"import sys; sys.path.insert(0, {str(SCRIPTS)!r}); import {', '.join(names)}"

        result = subprocess.run(
            [str(MACOS_PYTHON), "-I", "-c", load],
            env=MACOS_ENV,
            capture_output=True,
            text=True,
            timeout=IMPORT_TIMEOUT,
        )

        self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == "__main__":
    unittest.main()
