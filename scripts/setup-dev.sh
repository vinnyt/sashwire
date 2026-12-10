#!/bin/sh
# One-time developer setup: installs the Brewfile tools and turns on the
# repository's git hooks (.githooks/pre-commit).
set -eu
cd "$(dirname "$0")/.."

if ! command -v brew >/dev/null 2>&1; then
    echo "setup-dev: Homebrew is required: https://brew.sh" >&2
    exit 1
fi

brew bundle --file=Brewfile
git config core.hooksPath .githooks

echo "setup-dev: tools installed and pre-commit hook enabled."
