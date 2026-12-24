#!/bin/bash
# ============================================================================
# The pytest pre-commit hook: the tests of the change, for the few seconds
# scripts/fit.sh gives them. scripts/nightly.sh runs the whole suite at 100%
# branch coverage.
#
# A linked worktree has no .venv, so the main checkout's is used there. The
# worktree's own code is tested: `python -m pytest` puts this folder first.
# ============================================================================
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"
py="$PWD/.venv/bin/python"
if [[ ! -x "$py" ]]; then
    py="$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/.venv/bin/python"
fi
TEST_CHANGED_ONLY=python TEST_PYTHON="$py" exec scripts/fit.sh -- scripts/test_changed.sh
