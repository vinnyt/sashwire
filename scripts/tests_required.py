#!/usr/bin/env python3
"""Fails when production code changed but no tests did.

Reads changed paths (one per line) on stdin, e.g. from
`git diff --name-only origin/main...HEAD`. A pull request labelled
`no-tests-needed` skips this check in CI.

Exit codes: 0 fine, 1 production code changed without tests.
"""

import sys

NO_TESTS_LABEL = "no-tests-needed"


def is_production(path):
    if path.startswith("Sources/") and path.endswith(".swift"):
        return True
    if path.startswith("Plugins/") and path.endswith(".swift"):
        return True
    if path.startswith(".githooks/"):
        return True
    return path.startswith("scripts/") and path.endswith(".py") and not is_test(path)


def is_test(path):
    if path.startswith("Tests/"):
        return True
    name = path.rsplit("/", 1)[-1]
    return path.startswith("scripts/") and name.startswith("test_") and name.endswith(".py")


def needs_tests(changed):
    """True when production code changed and no test file did."""
    touched_production = any(is_production(path) for path in changed)
    touched_tests = any(is_test(path) for path in changed)
    return touched_production and not touched_tests


def main(stdin, stderr):
    changed = [line.strip() for line in stdin if line.strip()]
    if not needs_tests(changed):
        return 0

    stderr.write(
        "tests_required: production code changed but no tests did.\n"
        "Write the failing test first (see docs/TESTING.md). If this change\n"
        f"truly needs no test, label the pull request '{NO_TESTS_LABEL}'.\n"
    )
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.stdin, sys.stderr))
