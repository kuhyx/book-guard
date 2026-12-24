#!/bin/bash
# The full checks, run each night on this PC (no GitHub Actions). Every check
# runs even when an earlier one is red; the exit status names the red ones.
# The Python tests run twice, as before: system python and 3.14 (fastembed
# installs on 3.14 only). check_onnxruntime_wheel.py opens one GitHub issue
# when a cp315 wheel appears; book-guard-wheel-todo.timer reads that issue.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
failed=()

# exit 75 means the build queue is busy: ask again until the command has run.
check() {
	local name="$1" rc
	shift
	echo "== $name"
	while :; do
		rc=0
		"$@" || rc=$?
		((rc == 75)) || break
	done
	((rc == 0)) || failed+=("$name")
}

app_format() { (cd app && dart format --output=none --set-exit-if-changed lib test bin); }
app_web() { (cd app && flutter build web --release); }

scripts/setup_dev.sh
uv venv --quiet --allow-existing --python 3.14 .venv/py314
uv pip install --quiet --python .venv/py314/bin/python -e '.[mcp,dev]'
(cd app && flutter pub get)

check "pre-commit" env SKIP=app-analyze,app-format,app-test,dependency-freshness pre-commit run --all-files
check "pytest" .venv/bin/python -m pytest -p no:cacheprovider -q
check "pytest 3.14" .venv/py314/bin/python -m pytest -p no:cacheprovider -q
check "dart format" app_format
check "app tests" env FLUTTER_TEST_JOBS=4 scripts/app_test_all.sh
check "web build" app_web
check "onnxruntime wheel" .venv/bin/python scripts/check_onnxruntime_wheel.py

if ((${#failed[@]})); then
	printf 'RED: %s\n' "${failed[*]}" >&2
	exit 1
fi
echo "all checks green"
