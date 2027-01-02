#!/bin/bash

# ============================================================================
# gate_steps.sh -- the CLAUDE.md `test` gate as one command per line.
#
# The todoImplementer no-limit runner reads the CLAUDE.md `gate-steps` bullet
# and runs each line as its own step under a 60 s cut, at 20 % CPU (about 3
# cores). The whole `test` command as one step was cut at 60 s
# (perf.slowstep, book-guard:slow-nolimit-gate, 2026-12-14): setup and pytest
# took 24 s, the app suite alone ran past 60 s. Each line here took under
# 25 s at load 30: pytest runs on 3 workers, and the app suite runs as
# slices of at most SLICE_FILES test files at -j 4. Six slices at -j 16 each
# took up to 51 s on 3 cores.
# ============================================================================

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly REPO_DIR
readonly SLICE_FILES=10
readonly JOBS=4

main() {
    local files n k name
    files="$(cd "${REPO_DIR}/app" && find test -name '*_test.dart' | wc -l)"
    ((files > 0)) || {
        echo "gate_steps: no test files under ${REPO_DIR}/app/test" >&2
        exit 2
    }
    n=$(((files + SLICE_FILES - 1) / SLICE_FILES))
    echo "scripts/setup_dev.sh"
    echo ".venv/bin/python -m pytest -q -n 3"
    for name in "${REPO_DIR}"/packages/*/; do
        echo "scripts/test_packages.sh $(basename "$name")"
    done
    for ((k = 1; k <= n; k++)); do
        echo "FLUTTER_TEST_JOBS=${JOBS} scripts/app_test_all.sh ${k}/${n}"
    done
}

main "$@"
