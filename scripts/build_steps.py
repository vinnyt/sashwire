"""Named build steps, and how their failures read. build_app.py (and the
release script) run each step in `step(name)`; a failure becomes
StepFailed, whose lines name the step, say why, then show the failed
tool's error lines, never its environment.
"""

import contextlib
import re
import subprocess

# A failed tool's output is shown as at most this many lines, each cut to
# this many characters.
TOOL_OUTPUT_LINES = 8
TOOL_LINE_LIMIT = 300
TERMINAL_ESCAPE = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]")
CONTROL_CHARACTERS = re.compile(r"[\x00-\x1f\x7f]")
# `NAME=value`: how tools print an environment. Such lines are never shown.
ENV_ASSIGNMENT = re.compile(r"^(?:export\s+)?[A-Za-z_][A-Za-z0-9_]*=")


class BuildError(Exception):
    """A build step can't continue; the message says why. `output` is the
    output of a tool that answered no without failing (notarytool's
    "status: Invalid"); its last lines are shown under the message."""

    def __init__(self, message, output=""):
        super().__init__(message)
        self.output = output


class StepFailed(Exception):
    """A named step failed. `lines` is what main prints: the reason first,
    then any tool output that explains it, one line each."""

    def __init__(self, lines):
        super().__init__(lines[0])
        self.lines = lines


@contextlib.contextmanager
def step(name):
    """Runs the block as step `name`, turning the errors a step expects
    (BuildError, a tool's failure or timeout, OSError) into StepFailed."""
    try:
        yield
    # ValueError covers tool output that isn't valid UTF-8.
    except (BuildError, OSError, ValueError, subprocess.SubprocessError) as error:
        reason, *details = _describe(error)
        raise StepFailed([f"{name}: {reason}", *details]) from error


def _describe(error):
    if isinstance(error, subprocess.CalledProcessError):
        reason = f"{error.cmd[0]} exited with status {error.returncode}"
        output = _tool_output(error)
        if len(output) == 1:
            return [f"{reason}: {output[0]}"]
        return [reason, *output]
    if isinstance(error, subprocess.TimeoutExpired):
        return [f"{error.cmd[0]} timed out after {error.timeout:g} s"]

    reason = " ".join(str(error).split())
    if isinstance(error, BuildError):
        return [reason, *_shown_lines(error.output)[-TOOL_OUTPUT_LINES:]]
    return [reason]


def _tool_output(error):
    """Why a tool failed: its error lines if it printed any, else its last
    lines. SwiftPM puts diagnostics on stdout or stderr depending on its
    build system, so both are read, stderr last."""
    text = "\n".join(part for part in (error.stdout, error.stderr) if part)
    lines = _shown_lines(text)
    errors = [line for line in lines if "error:" in line]
    return (errors or lines)[-TOOL_OUTPUT_LINES:]


def _shown_lines(text):
    """`text`'s non-empty lines, made printable, without NAME=value lines."""
    lines = [_printable(line) for line in text.splitlines()]
    return [line for line in lines if line and not ENV_ASSIGNMENT.match(line)]


def _printable(line):
    # Compilers colour diagnostics even when captured.
    line = CONTROL_CHARACTERS.sub("", TERMINAL_ESCAPE.sub("", line)).strip()
    return line[:TOOL_LINE_LIMIT]
