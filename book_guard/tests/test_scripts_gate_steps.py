# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""scripts/gate_steps.sh: the `test` gate as one command per line.

The todoImplementer no-limit runner runs each line as its own 60 s step; the
whole `test` command as one step was cut at 60 s (2026-12-14). The lines must
cover setup, pytest, every package and every app test file, each in a small slice.
"""

from __future__ import annotations

from pathlib import Path
import re
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from collections.abc import Callable
    import subprocess

    Run = Callable[..., subprocess.CompletedProcess[str]]

_REPO = Path(__file__).resolve().parents[2]
_SCRIPT = _REPO / "scripts" / "gate_steps.sh"
_SLICE = re.compile(r"^FLUTTER_TEST_JOBS=4 scripts/app_test_all\.sh (\d+)/(\d+)$")


def _lines(run_script: Run) -> list[str]:
    done = run_script(
        ["bash", str(_SCRIPT)],
        env={"PATH": "/usr/bin:/bin"},
        capture_output=True,
        text=True,
        check=False,
    )
    assert done.returncode == 0, done.stderr
    return done.stdout.splitlines()


def test_the_steps_are_setup_pytest_packages_then_every_app_slice(
    run_script: Run,
) -> None:
    lines = _lines(run_script)
    assert lines[:2] == ["scripts/setup_dev.sh", ".venv/bin/python -m pytest -q -n 3"]
    packages = sorted(p.name for p in (_REPO / "packages").iterdir() if p.is_dir())
    after = 2 + len(packages)
    assert lines[2:after] == [f"scripts/test_packages.sh {name}" for name in packages]
    slices = [_SLICE.match(line) for line in lines[after:]]
    assert all(slices)
    n = len(slices)
    assert [(int(m[1]), int(m[2])) for m in slices if m] == [
        (k, n) for k in range(1, n + 1)
    ]
    files = len(list((_REPO / "app" / "test").rglob("*_test.dart")))
    assert files / n <= 10


def test_claude_md_names_the_lister() -> None:
    text = (_REPO / "AGENTS.md").read_text(encoding="utf-8")
    assert "- gate-steps: `scripts/gate_steps.sh`" in text
