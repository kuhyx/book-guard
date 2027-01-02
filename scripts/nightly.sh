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
packages_format() {
	local name
	for name in packages/*/; do
		(cd "$name" && dart format --output=none --set-exit-if-changed .) || return
	done
}
packages_analyze() {
	local name
	for name in packages/*/; do (cd "$name" && dart analyze --fatal-infos) || return; done
}
app_web() { (cd app && flutter build web --release); }

scripts/setup_dev.sh
uv venv --quiet --allow-existing --python 3.14 .venv/py314
uv pip install --quiet --python .venv/py314/bin/python -e '.[mcp,dev]'
(cd app && flutter pub get)
for name in packages/*/; do
	tool=dart
	if grep -q 'sdk: flutter' "$name/pubspec.yaml"; then tool=flutter; fi
	(cd "$name" && "$tool" pub get --enforce-lockfile)
done

check "pre-commit" env SKIP=app-analyze,app-format,app-test,dependency-freshness pre-commit run --all-files
check "pytest" .venv/bin/python -m pytest -p no:cacheprovider -q
check "pytest 3.14" .venv/py314/bin/python -m pytest -p no:cacheprovider -q
check "dart format" app_format
# One call per slice of at most 20 files: a call for all of them turns the
# queue's exit 75 into 1, so a busy queue looked like a red test.
slices=$((($(find app/test -name '*_test.dart' | wc -l) + 19) / 20))
for ((k = 1; k <= slices; k++)); do
	check "app tests $k/$slices" env FLUTTER_TEST_JOBS=4 scripts/app_test_all.sh "$k/$slices"
done
check "packages format" packages_format
check "packages analyze" packages_analyze
for name in packages/*/; do
	check "tests of $name" scripts/test_packages.sh "$(basename "$name")"
done
check "web build" app_web
check "onnxruntime wheel" .venv/bin/python scripts/check_onnxruntime_wheel.py

if ((${#failed[@]})); then
	printf 'RED: %s\n' "${failed[*]}" >&2
	exit 1
fi
echo "all checks green"
