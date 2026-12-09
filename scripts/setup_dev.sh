#!/bin/bash
# ============================================================================
# setup_dev.sh -- the dev venv the pre-commit gate and the test suite run in.
#
# .venv holds book-guard (editable, with the mcp extra so _mcp is testable)
# plus the pinned test and lint tools. Idempotent.
# ============================================================================

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly REPO_DIR
readonly VENV="${REPO_DIR}/.venv"

if [[ ! -x "${VENV}/bin/python" ]]; then
    python3 -m venv "$VENV"
fi
"${VENV}/bin/python" -m pip install --quiet --upgrade pip
# Only run editable install if the package is not importable (warm runs skip this ~18s).
# The probe runs from / : from the repo root `import book_guard` finds the source
# tree on sys.path, so a fresh venv skipped the install and lacked its deps.
if ! (cd / && "${VENV}/bin/python" -c "import book_guard") 2>/dev/null; then
    # --no-build-isolation needs the build backend in the venv itself
    "${VENV}/bin/python" -m pip install --quiet "setuptools>=61"
    "${VENV}/bin/python" -m pip install --quiet --no-build-isolation -e "${REPO_DIR}[mcp,dev]"
fi
"${VENV}/bin/python" -c "import book_guard._mcp, pytest, mypy, pylint; print('dev venv OK')"
