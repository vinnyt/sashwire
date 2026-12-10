"""Tests for build_steps.py. Run: python3 -I -m unittest discover -s scripts

build_app's MainTests cover how failures read through main; these cover
the step itself.
"""

import subprocess
import unittest

import build_steps


def failure_lines(error):
    """The lines a step raising `error` fails with."""
    try:
        with build_steps.step("sign"):
            raise error
    except build_steps.StepFailed as failure:
        return failure.lines
    raise AssertionError("step did not fail")


class StepTests(unittest.TestCase):
    def test_a_tool_error_on_one_line(self):
        error = subprocess.CalledProcessError(1, ["codesign"], output="", stderr="error: no\n")

        self.assertEqual(failure_lines(error), ["sign: codesign exited with status 1: error: no"])

    def test_a_tool_error_on_several_lines(self):
        stderr = "error: first\nnoise\nerror: second\n"
        error = subprocess.CalledProcessError(2, ["swift"], output="", stderr=stderr)

        expected = ["sign: swift exited with status 2", "error: first", "error: second"]
        self.assertEqual(failure_lines(error), expected)

    def test_a_timeout(self):
        error = subprocess.TimeoutExpired(["codesign"], 300)

        self.assertEqual(failure_lines(error), ["sign: codesign timed out after 300 s"])

    def test_a_build_error_reads_on_one_line(self):
        error = build_steps.BuildError("no identity\n   for team")

        self.assertEqual(failure_lines(error), ["sign: no identity for team"])

    def test_a_build_error_shows_the_tools_last_lines(self):
        # A tool that exited 0 but said no (notarytool's "status: Invalid").
        output = (
            "Conducting pre-submission checks\n"
            "\n"
            "GITHUB_TOKEN=must-not-leak\n"
            "\x1b[1mProcessing complete\x1b[0m\n"
            + "".join(f"  line {index}\n" for index in range(6))
            + "  status: Invalid\n"
        )
        error = build_steps.BuildError("not accepted", output=output)

        expected = [
            "sign: not accepted",
            "Processing complete",
            *(f"line {index}" for index in range(6)),
            "status: Invalid",
        ]
        self.assertEqual(failure_lines(error), expected)

    def test_the_failure_keeps_its_cause(self):
        error = build_steps.BuildError("why")

        with self.assertRaises(build_steps.StepFailed) as raised:
            with build_steps.step("sign"):
                raise error

        self.assertIs(raised.exception.__cause__, error)
        self.assertEqual(str(raised.exception), "sign: why")

    def test_other_errors_pass_through(self):
        # A bug in the script stays a traceback, not a step failure.
        with self.assertRaises(KeyError):
            with build_steps.step("sign"):
                raise KeyError("bug")


if __name__ == "__main__":
    unittest.main()
