#!/usr/bin/env python3
"""Fails when line coverage of the named Swift modules drops below a threshold.

Reads the llvm-cov JSON export that `swift test --enable-code-coverage`
writes (path from `swift test --show-codecov-path`).

Usage:
  coverage_gate.py --report PATH --threshold 95 --module SashwireCore --module SashwireCLI

Exit codes: 0 pass, 1 coverage too low or nothing measured, 2 bad report.
"""

import argparse
import json
import sys

LLVM_EXPORT_TYPE = "llvm.coverage.json.export"
EXIT_OK, EXIT_LOW, EXIT_BAD_REPORT = 0, 1, 2

# Only the package's own sources count; dependency checkouts live under .build.
BUILD_DIR_MARKER = "/.build/"


def module_coverage(report, modules):
    """Returns {module: (covered_lines, total_lines)} for files in Sources/<module>/."""
    totals = {module: (0, 0) for module in modules}
    for entry in report.get("data", []):
        for file in entry.get("files", []):
            path = file["filename"]
            if BUILD_DIR_MARKER in path:
                continue

            for module in modules:
                if f"/Sources/{module}/" not in path:
                    continue

                lines = file["summary"]["lines"]
                covered, count = totals[module]
                totals[module] = (covered + lines["covered"], count + lines["count"])
    return totals


def evaluate(coverage, threshold):
    """Returns (ok, report_lines). A named module with no executable lines
    measured fails: its tests ran outside the report, or the path filter is
    wrong. Measuring nothing at all is reported as such."""
    lines = []
    ok = True
    measured_any = False

    for module, (covered, count) in sorted(coverage.items()):
        if count == 0:
            lines.append(f"  {module}: no executable lines measured")
            ok = False
            continue

        measured_any = True
        percent = 100.0 * covered / count
        status = "ok" if percent >= threshold else "BELOW"
        lines.append(f"  {module}: {percent:.1f}% ({covered}/{count} lines) {status}")
        if percent < threshold:
            ok = False

    if not measured_any:
        lines.append("  nothing measured: check module names and the report path")
        ok = False

    lines.insert(0, f"Line coverage (minimum {threshold:g}%):")
    return ok, lines


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--report", required=True)
    parser.add_argument("--threshold", type=float, required=True)
    parser.add_argument("--module", action="append", required=True)
    args = parser.parse_args(argv)

    with open(args.report, encoding="utf-8") as handle:
        report = json.load(handle)

    if report.get("type") != LLVM_EXPORT_TYPE:
        print(f"coverage_gate: {args.report} is not an llvm-cov export", file=sys.stderr)
        return EXIT_BAD_REPORT

    ok, lines = evaluate(module_coverage(report, args.module), args.threshold)
    print("\n".join(lines))
    return EXIT_OK if ok else EXIT_LOW


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
