#!/bin/sh
# Runs every test suite and the coverage gate. CI runs exactly this.
set -eu
cd "$(dirname "$0")/.."

# Re-run with a minimal environment, so no secret in the caller's shell
# can be printed by a failing build step or cached in .build by SwiftPM.
# An Actions runner's RUNNER_TRACKING_ID, an opaque id, stays: when the
# job ends, the runner stops what still carries it.
if [ -z "${SASHWIRE_CLEAN_ENV:-}" ]; then
    exec env -i SASHWIRE_CLEAN_ENV=1 HOME="$HOME" PATH="$PATH" \
        TMPDIR="${TMPDIR:-/tmp}" LANG="${LANG:-en_US.UTF-8}" \
        ${DEVELOPER_DIR:+DEVELOPER_DIR="$DEVELOPER_DIR"} \
        ${RUNNER_TRACKING_ID:+RUNNER_TRACKING_ID="$RUNNER_TRACKING_ID"} "$0" "$@"
fi

# Minimum line coverage for each module under Sources/.
COVERAGE_MIN=95

# Entry points and thin macOS adapters: no logic (docs/TESTING.md).
# Every module added under Sources/ is gated automatically.
UNGATED_MODULES="sashwire SashwireApp SashwireMac"

swift test --enable-code-coverage

# Again with Swift's cooperative thread pool cut to one thread. A test
# that blocks one of those threads while it waits for a task fails here
# every time; with the usual pool it fails only when the runner's few
# cores are all busy. Coverage is on, as above, so the build is reused.
echo "test.sh: running the tests again with one cooperative thread"
LIBDISPATCH_COOPERATIVE_POOL_STRICT=1 swift test --enable-code-coverage

# SwiftPM's own report covers one test bundle, but some build systems make
# a bundle per test target, which would leave modules unmeasured. Export
# every bundle's coverage instead. (Reuses the positional parameters as the
# argument list; the script's own arguments are not needed past here.)
# A plain assignment, so `set -e` stops here if the command fails.
codecov_path=$(swift test --show-codecov-path)
if [ -z "$codecov_path" ]; then
    echo "test.sh: swift test gave no coverage path" >&2
    exit 1
fi
codecov_dir=$(dirname "$codecov_path")
report="$codecov_dir/all-bundles.json"
set --
for bundle in "$codecov_dir"/../*.xctest; do
    set -- "$@" -object "$bundle/Contents/MacOS/$(basename "$bundle" .xctest)"
done
xcrun llvm-cov export -summary-only \
    -instr-profile "$codecov_dir/default.profdata" "$@" >"$report"

modules=""
for dir in Sources/*/; do
    name=$(basename "$dir")
    case " $UNGATED_MODULES " in
        *" $name "*) continue ;;
    esac
    modules="$modules --module $name"
done

# shellcheck disable=SC2086 # $modules is a deliberate word list.
python3 -I scripts/coverage_gate.py \
    --report "$report" \
    --threshold "$COVERAGE_MIN" \
    $modules

python3 -I -m unittest discover -s scripts
