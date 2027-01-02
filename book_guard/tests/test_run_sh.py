# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""run.sh opens the desktop app, builds it only when needed, attaches an ebook."""

from __future__ import annotations

from collections.abc import Callable
from pathlib import Path
import shutil
import subprocess

import pytest

SCRIPT: Path = Path(__file__).resolve().parents[2] / "run.sh"

Run = Callable[..., subprocess.CompletedProcess[str]]
Start = Callable[..., subprocess.CompletedProcess[str]]


def _stub(path: Path, body: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(f"#!/bin/bash\n{body}\n")
    path.chmod(0o755)


@pytest.fixture
def start(tmp_path: Path, run_script: Run) -> Start:
    """Runs a copy of run.sh in a home where every program is a stub.

    Each stub adds a line to ``calls``; ``dirty`` is what git status prints.
    """
    repo, home, stubs = tmp_path / "repo", tmp_path / "home", tmp_path / "stubs"
    calls = tmp_path / "calls"
    bundle = home / ".local/share/book-guard-desktop/bundle"
    _stub(bundle / "bin/book_guard_desktop", "")
    (bundle / "web").mkdir()
    (bundle / "web/index.html").write_text("x")
    _stub(home / ".local/bin/book-guard", f'echo "guard $*" >>"{calls}"')
    _stub(repo / "scripts/install_desktop.sh", f'echo build >>"{calls}"')
    shutil.copy(SCRIPT, repo / "run.sh")
    _stub(stubs / "setsid", f'echo open >>"{calls}"')
    _stub(stubs / "curl", "")
    _stub(
        stubs / "git",
        'case "$*" in *rev-parse*) printf "a1\\nb2\\n" ;; *) printf "%s" "$DIRTY" ;; esac',
    )

    def go(*args: str, dirty: str = "") -> subprocess.CompletedProcess[str]:
        calls.write_text("")
        result = run_script(
            [str(repo / "run.sh"), *args],
            capture_output=True,
            text=True,
            check=False,
            env={"PATH": f"{stubs}:/usr/bin:/bin", "HOME": str(home), "DIRTY": dirty},
        )
        result.stdout = calls.read_text()
        return result

    return go


def test_it_builds_once_then_only_opens(start: Start) -> None:
    assert start().stdout == "build\nopen\n"
    assert start().stdout == "open\n"


def test_uncommitted_app_work_is_built_each_time(start: Start) -> None:
    start()
    assert start(dirty=" M app/x").stdout == "build\nopen\n"
    # The build of that work is not taken for the committed app.
    assert start().stdout == "build\nopen\n"


def test_an_ebook_is_attached_once_the_app_is_open(
    start: Start, tmp_path: Path
) -> None:
    book = tmp_path / "my book.epub"
    book.write_text("x")
    start()
    assert start(str(book)).stdout == f"open\nguard attach {book}\n"
    added = start(str(book), "9780735211292").stdout
    assert added == f"open\nguard add 9780735211292 --file {book}\n"


@pytest.mark.parametrize("args", [("none.epub",), ("--wrong",), ("a", "b", "c")])
def test_bad_arguments_start_nothing(start: Start, args: tuple[str, ...]) -> None:
    result = start(*args)
    assert result.returncode == 1
    assert "FAILED" in result.stderr
    assert result.stdout == ""
