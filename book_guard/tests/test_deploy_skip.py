# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""deploy.sh skips a step whose inputs are unchanged since it last succeeded.

pip alone took 35 s and the web build ~60 s on every deploy, even for a
gate-only commit. A step's fingerprint (git object ids of its inputs) is
stamped only after it succeeds; a matching stamp skips it, DEPLOY_FORCE=1
redoes it.
"""

from __future__ import annotations

from collections.abc import Callable
from pathlib import Path
import re
import subprocess

import pytest

SCRIPT: Path = Path(__file__).resolve().parents[2] / "scripts" / "deploy.sh"

Run = Callable[..., subprocess.CompletedProcess[str]]


def _git(run_script: Run, repo: Path, *args: str) -> None:
    """Git in the fixture repo only: no global config, hooks or outer GIT_* state.

    Under a pre-commit run the outer commit's GIT_DIR/GIT_INDEX_FILE and the
    global hook template would otherwise reach this repo.
    """
    env = {
        "PATH": "/usr/bin:/bin",
        "HOME": str(repo.parent),
        "GIT_CONFIG_GLOBAL": "/dev/null",
        "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_AUTHOR_NAME": "t",
        "GIT_AUTHOR_EMAIL": "t@t",
        "GIT_COMMITTER_NAME": "t",
        "GIT_COMMITTER_EMAIL": "t@t",
    }
    run_script(["git", "-C", str(repo), *args], check=True, env=env)


def _helpers() -> str:
    """The script's fingerprint/fresh/stamp functions, without its main body."""
    text = SCRIPT.read_text()
    start = text.index("fingerprint() {")
    end = text.index('git -C "${LIVE}" fetch')
    return text[start:end]


@pytest.fixture
def live(tmp_path: Path, run_script: Run) -> Path:
    """A git checkout with an app/ dir and a pyproject.toml, one commit."""
    repo = tmp_path / "live"
    (repo / "app").mkdir(parents=True)
    (repo / "app" / "main.dart").write_text("void main() {}\n")
    (repo / "pyproject.toml").write_text("[project]\nname = 'x'\n")
    _git(run_script, repo, "init", "-q", "--template=")
    _git(run_script, repo, "add", "-A")
    _git(run_script, repo, "commit", "-qm", "one")
    return repo


def _bash(run_script: Run, live: Path, stamps: Path, body: str, **env: str) -> str:
    script = f'LIVE="{live}"\nSTAMPS="{stamps}"\n{_helpers()}\n{body}\n'
    result = run_script(
        ["bash", "-euo", "pipefail", "-c", script],
        capture_output=True,
        text=True,
        check=True,
        env={
            "PATH": "/usr/bin:/bin",
            "HOME": str(live.parent),
            "GIT_CONFIG_GLOBAL": "/dev/null",
            "GIT_CONFIG_NOSYSTEM": "1",
            **env,
        },
    )
    return result.stdout.strip()


_FRESH = 'k="$(fingerprint app)"; fresh phone "$k" && echo fresh || echo stale'


def test_a_step_is_stale_until_stamped(
    run_script: Run, live: Path, tmp_path: Path
) -> None:
    stamps = tmp_path / "stamps"
    assert _bash(run_script, live, stamps, _FRESH) == "stale"
    _bash(run_script, live, stamps, 'stamp phone "$(fingerprint app)"')
    assert _bash(run_script, live, stamps, _FRESH) == "fresh"


def test_a_change_to_its_inputs_makes_it_stale(
    run_script: Run, live: Path, tmp_path: Path
) -> None:
    stamps = tmp_path / "stamps"
    _bash(run_script, live, stamps, 'stamp phone "$(fingerprint app)"')
    (live / "app" / "main.dart").write_text("void main() { print(1); }\n")
    _git(run_script, live, "commit", "-qam", "two")
    assert _bash(run_script, live, stamps, _FRESH) == "stale"


def test_a_change_elsewhere_keeps_it_fresh(
    run_script: Run, live: Path, tmp_path: Path
) -> None:
    stamps = tmp_path / "stamps"
    _bash(run_script, live, stamps, 'stamp phone "$(fingerprint app)"')
    (live / "pyproject.toml").write_text("[project]\nname = 'y'\n")
    _git(run_script, live, "commit", "-qam", "gate only")
    assert _bash(run_script, live, stamps, _FRESH) == "fresh"


def test_deploy_force_redoes_a_fresh_step(
    run_script: Run, live: Path, tmp_path: Path
) -> None:
    stamps = tmp_path / "stamps"
    _bash(run_script, live, stamps, 'stamp phone "$(fingerprint app)"')
    assert _bash(run_script, live, stamps, _FRESH, DEPLOY_FORCE="1") == "stale"


def _code() -> str:
    return "\n".join(
        line
        for line in SCRIPT.read_text().splitlines()
        if not line.lstrip().startswith("#")
    )


@pytest.mark.parametrize(
    ("step", "inputs", "work"),
    [
        ("python", "fingerprint pyproject.toml", "pip install"),
        ("desktop", "fingerprint app scripts/install_desktop.sh", "install_desktop.sh"),
        ("phone", "fingerprint app", "phone_build_and_install ||"),
    ],
)
def test_each_heavy_step_is_guarded_then_stamped(
    step: str, inputs: str, work: str
) -> None:
    code = _code()
    key = re.search(rf'{step}_key="\$\({inputs}\)"', code)
    assert key, f"{step}: fingerprint of {inputs!r} missing"
    guard = code.index(f'fresh {step} "${{{step}_key}}"', key.end())
    run = code.index(work, guard)
    stamp = code.index(f'stamp {step} "${{{step}_key}}"', run)
    assert guard < run < stamp


def test_the_phone_is_stamped_only_after_an_install() -> None:
    assert '[[ "${status}" -ne 0 ]] || stamp phone' in _code()
