"""Tests for coverage_gate.py. Run: python3 -I -m unittest discover -s scripts"""

import contextlib
import io
import json
import tempfile
import unittest
from pathlib import Path

import coverage_gate


def report(*files):
    """Builds a minimal llvm-cov export: (path, line_count, covered) tuples."""
    return {
        "type": "llvm.coverage.json.export",
        "data": [
            {
                "files": [
                    {
                        "filename": path,
                        "summary": {"lines": {"count": count, "covered": covered}},
                    }
                    for path, count, covered in files
                ]
            }
        ],
    }


ROOT = "/work/sashwire"


class ModuleCoverageTests(unittest.TestCase):
    def test_sums_lines_per_module(self):
        data = report(
            (f"{ROOT}/Sources/SashwireCLI/A.swift", 10, 9),
            (f"{ROOT}/Sources/SashwireCLI/B.swift", 10, 10),
        )

        result = coverage_gate.module_coverage(data, ["SashwireCLI"])

        self.assertEqual(result["SashwireCLI"], (19, 20))

    def test_ignores_tests_and_other_modules(self):
        data = report(
            (f"{ROOT}/Sources/SashwireCLI/A.swift", 10, 5),
            (f"{ROOT}/Tests/SashwireCLITests/ATests.swift", 50, 50),
            (f"{ROOT}/Sources/sashwire/main.swift", 4, 0),
            (f"{ROOT}/.build/checkouts/Other/Sources/SashwireCLI/X.swift", 9, 0),
        )

        result = coverage_gate.module_coverage(data, ["SashwireCLI"])

        self.assertEqual(result["SashwireCLI"], (5, 10))

    def test_module_without_files_reports_zero_lines(self):
        result = coverage_gate.module_coverage(report(), ["SashwireCore"])

        self.assertEqual(result["SashwireCore"], (0, 0))


class EvaluateTests(unittest.TestCase):
    def test_passes_exactly_at_threshold(self):
        ok, _ = coverage_gate.evaluate({"M": (95, 100)}, threshold=95.0)

        self.assertTrue(ok)

    def test_fails_below_threshold(self):
        ok, lines = coverage_gate.evaluate({"M": (94, 100)}, threshold=95.0)

        self.assertFalse(ok)
        self.assertIn("M", "\n".join(lines))

    def test_fails_when_a_named_module_measures_no_lines(self):
        # A gated module the report doesn't cover must not pass unmeasured.
        ok, lines = coverage_gate.evaluate({"Empty": (0, 0), "M": (10, 10)}, threshold=95.0)

        self.assertFalse(ok)
        self.assertIn("Empty: no executable lines measured", "\n".join(lines))

    def test_fails_when_nothing_is_measured(self):
        # Guards against a path filter that silently matches nothing.
        ok, lines = coverage_gate.evaluate({"A": (0, 0), "B": (0, 0)}, threshold=95.0)

        self.assertFalse(ok)
        self.assertIn("nothing measured", "\n".join(lines))


class MainTests(unittest.TestCase):
    def run_main(self, data, threshold):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "report.json"
            path.write_text(json.dumps(data))
            # The gate prints its verdict; keep that out of the test run.
            with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                return coverage_gate.main(
                    ["--report", str(path), "--threshold", str(threshold), "--module", "SashwireCLI"]
                )

    def test_main_returns_zero_when_coverage_is_enough(self):
        data = report((f"{ROOT}/Sources/SashwireCLI/A.swift", 10, 10))

        self.assertEqual(self.run_main(data, 95), 0)

    def test_main_returns_one_when_coverage_is_too_low(self):
        data = report((f"{ROOT}/Sources/SashwireCLI/A.swift", 10, 1))

        self.assertEqual(self.run_main(data, 95), 1)

    def test_main_rejects_a_file_that_is_not_an_llvm_export(self):
        self.assertEqual(self.run_main({"type": "something else"}, 95), 2)


if __name__ == "__main__":
    unittest.main()
