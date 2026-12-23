# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""install.sh pulls the local models only on a PC that can load them."""

from __future__ import annotations

import os
from pathlib import Path
import subprocess
import sys

import pytest

INSTALL = Path(__file__).resolve().parents[2] / "install.sh"


def _stub(folder: Path, name: str, body: str) -> None:
    path = folder / name
    path.write_text(f"#!/bin/bash\n{body}\n", encoding="utf-8")
    path.chmod(0o755)


@pytest.mark.parametrize(
    ("ram_mb", "card_mb", "pulls"),
    [(7816, 0, 0), (16000, 6000, 0), (16000, 24000, 2), (64000, 0, 2)],
)
def test_models_are_pulled_only_where_they_fit(
    tmp_path: Path, ram_mb: int, card_mb: int, pulls: int
) -> None:
    calls = tmp_path / "calls"
    calls.touch()
    meminfo = tmp_path / "meminfo"
    meminfo.write_text(f"MemTotal: {ram_mb * 1024} kB\n", encoding="utf-8")
    stubs = tmp_path / "bin"
    stubs.mkdir()
    for name in ("ollama", "sudo", "systemctl"):
        _stub(stubs, name, f'echo "{name} $*" >>"{calls}"')
    # A PC with no card: nvidia-smi is there but fails.
    _stub(stubs, "nvidia-smi", f"echo {card_mb}" if card_mb else "exit 9")

    # Popen: conftest.py replaces subprocess.run for every test.
    with subprocess.Popen(
        ["/bin/bash", "-c", f'source "{INSTALL}"; install_local_models'],
        env={
            **os.environ,
            # The python3 that runs the tests: the system's may lack gatelock.
            "BOOK_GUARD_PYTHON": sys.executable,
            "PATH": f"{stubs}:{os.environ['PATH']}",
            "BOOK_GUARD_MEMINFO": str(meminfo),
            "PYTHONPATH": str(INSTALL.parent),
        },
        stdout=subprocess.DEVNULL,
        stderr=subprocess.PIPE,
        text=True,
    ) as done:
        errors = done.communicate()[1]

    assert done.returncode == 0, errors
    made = calls.read_text(encoding="utf-8").splitlines()
    assert len([c for c in made if c.startswith("ollama pull ")]) == pulls
    assert ("no local models" in errors) == (pulls == 0)
    if not pulls:
        assert made == []
