"""Tests for tests_required.py. Run: python3 -I -m unittest discover -s scripts"""

import io
import unittest

import tests_required


class NeedsTestsTests(unittest.TestCase):
    def test_swift_source_change_without_tests_needs_tests(self):
        self.assertTrue(tests_required.needs_tests(["Sources/SashwireCLI/CLIRunner.swift"]))

    def test_swift_source_change_with_tests_is_fine(self):
        changed = [
            "Sources/SashwireCLI/CLIRunner.swift",
            "Tests/SashwireCLITests/CLIRunnerTests.swift",
        ]

        self.assertFalse(tests_required.needs_tests(changed))

    def test_docs_and_config_only_is_fine(self):
        changed = ["README.md", ".github/workflows/ci.yml", "docs/TESTING.md"]

        self.assertFalse(tests_required.needs_tests(changed))

    def test_script_change_without_its_tests_needs_tests(self):
        self.assertTrue(tests_required.needs_tests(["scripts/coverage_gate.py"]))

    def test_script_change_with_script_tests_is_fine(self):
        changed = ["scripts/coverage_gate.py", "scripts/test_coverage_gate.py"]

        self.assertFalse(tests_required.needs_tests(changed))

    def test_git_hook_change_without_tests_needs_tests(self):
        self.assertTrue(tests_required.needs_tests([".githooks/pre-commit"]))

    def test_git_hook_change_with_script_tests_is_fine(self):
        changed = [".githooks/pre-commit", "scripts/test_pre_commit_hook.py"]

        self.assertFalse(tests_required.needs_tests(changed))

    def test_test_only_change_is_fine(self):
        self.assertFalse(tests_required.needs_tests(["Tests/SashwireCoreTests/XTests.swift"]))

    def test_no_changes_is_fine(self):
        self.assertFalse(tests_required.needs_tests([]))


class MainTests(unittest.TestCase):
    def test_main_fails_and_explains_when_tests_are_missing(self):
        stdin = io.StringIO("Sources/SashwireCore/A.swift\n")
        stderr = io.StringIO()

        code = tests_required.main(stdin, stderr)

        self.assertEqual(code, 1)
        self.assertIn("no-tests-needed", stderr.getvalue())

    def test_main_passes_when_tests_changed(self):
        stdin = io.StringIO("Sources/SashwireCore/A.swift\nTests/SashwireCoreTests/ATests.swift\n")

        self.assertEqual(tests_required.main(stdin, io.StringIO()), 0)


if __name__ == "__main__":
    unittest.main()
