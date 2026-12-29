# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""deploy.sh builds the phone APK in phone_deploy stages, never one gradle run.

A one-shot `phone_deploy.sh --release` is a single `flutter build apk`
(57-64 s), which held a build slot past the 60 s cap (perf.heavybuild).
"""

from __future__ import annotations

from collections.abc import Callable
from pathlib import Path
import re
import subprocess

import pytest

SCRIPT: Path = Path(__file__).resolve().parents[2] / "scripts" / "deploy.sh"

_STAGES = (
    "--stage prep",
    "kernel",
    "aot",
    "dart",
    "kotlin",
    "assemble",
    "--stage install",
)


def _code_lines() -> list[str]:
    return [
        line
        for line in SCRIPT.read_text().splitlines()
        if not line.lstrip().startswith("#")
    ]


def test_every_phone_deploy_call_is_staged() -> None:
    calls = [line for line in _code_lines() if '"${PHONE_DEPLOY}"' in line]
    assert calls, "deploy.sh no longer calls phone_deploy.sh"
    for line in calls:
        assert "--stage" in line, f"one-shot phone_deploy build: {line!r}"


def test_all_build_stages_run_in_order() -> None:
    code = "\n".join(_code_lines())
    start = code.find("phone_build_and_install() {")
    assert start != -1, "phone_build_and_install() missing"
    body = code[start : code.find("\n}", start)]
    positions = [body.find(stage) for stage in _STAGES]
    assert all(pos != -1 for pos in positions), dict(
        zip(_STAGES, positions, strict=True)
    )
    assert positions == sorted(positions), dict(zip(_STAGES, positions, strict=True))


def test_heavy_stages_run_capped() -> None:
    code = "\n".join(_code_lines())
    assert re.search(r"CAP_MEM=4G\s+\"\$\{CAPPED\}\"", code), (
        "the dart/kotlin/assemble stages must run under capped.sh at 4G"
    )


_STORE = 'PHONE_DEPLOY {"package":"a","mode":"release","via":"app-store"}'
_ADB = 'PHONE_DEPLOY {"package":"a","mode":"release","apk":"b"}'


@pytest.mark.parametrize(
    ("apk", "log", "found"),
    [
        ("built", "", True),
        # Released by another session a moment before: nothing is built here.
        ("", _STORE, True),
        ("", _ADB, False),
        ("", None, False),
    ],
)
def test_a_release_is_an_apk_here_or_one_in_the_app_store(
    run_script: Callable[..., subprocess.CompletedProcess[str]],
    tmp_path: Path,
    apk: str,
    log: str | None,
    *,
    found: bool,
) -> None:
    text = SCRIPT.read_text()
    start = text.index("published() {")
    body = text[start : text.index("\n}\n", start) + 3]
    (tmp_path / "apk").write_text(apk)
    if log is not None:
        (tmp_path / "log").write_text(f"stage install\n{log}\n")
    done = run_script(
        ["bash", "-c", f"{body}published"],
        env={
            "PATH": "/usr/bin:/bin",
            "APK": str(tmp_path / "apk"),
            "INSTALL_LOG": str(tmp_path / "log"),
        },
    )
    assert (done.returncode == 0) is found
