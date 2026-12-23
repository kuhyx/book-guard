# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""book-guard-resume.sh starts the gate for the user who has book-guard.

Until 2026-12-23 the hook named kuhy. The Yoga's user is kuchy, so a resume
past 11:00 started nothing there. The real script runs here against stubs of
``date``, ``getent``, ``id`` and ``runuser``; nothing of the PC is reached.
"""

from __future__ import annotations

from pathlib import Path
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from collections.abc import Callable
    import subprocess

    Run = Callable[..., subprocess.CompletedProcess[str]]

_HOOK = Path(__file__).resolve().parents[2] / "book-guard-resume.sh"
_UNIT = ".config/systemd/user/book-guard.service"


class _Pc:
    """A PC made of stubs: its users, its clock, and what the hook ran."""

    def __init__(self, root: Path, *, clock: str = "11:30") -> None:
        self.root = root
        root.mkdir(exist_ok=True)
        self.calls = root / "calls"
        self.calls.touch()
        self.passwd = root / "passwd"
        self.passwd.write_text("root:x:0:0::/root:/bin/bash\n", encoding="utf-8")
        self.bin = root / "bin"
        self.bin.mkdir()
        self._stub("date", f"echo {clock}")
        self._stub("getent", f'cat "{self.passwd}"')
        # `id -u NAME`: the uid of the passwd line, or a failure like id's.
        self._stub(
            "id",
            f'''uid=$(awk -F: -v n="$2" '$1 == n {{ print $3 }}' "{self.passwd}")\n'''
            '[[ -n "$uid" ]] || exit 1\necho "$uid"',
        )
        self._stub("runuser", f'echo "runuser $*" >>"{self.calls}"')

    def _stub(self, name: str, body: str) -> None:
        path = self.bin / name
        path.write_text(f"#!/bin/bash\n{body}\n", encoding="utf-8")
        path.chmod(0o755)

    def user(self, name: str, uid: int, *, unit: bool) -> None:
        home = self.root / "home" / name
        home.mkdir(parents=True)
        if unit:
            (home / _UNIT).parent.mkdir(parents=True)
            (home / _UNIT).touch()
        with self.passwd.open("a", encoding="utf-8") as lines:
            lines.write(f"{name}:x:{uid}:{uid}::{home}:/usr/bin/zsh\n")

    def resume(self, run: Run, *args: str, **env: str) -> tuple[list[str], str]:
        done = run(
            ["/bin/bash", str(_HOOK), *args],
            env={"PATH": f"{self.bin}:/usr/bin:/bin", **env},
            capture_output=True,
            text=True,
            check=False,
        )
        assert done.returncode == 0, done.stderr
        assert done.stderr == ""
        return self.calls.read_text(encoding="utf-8").splitlines(), done.stdout


def _start(name: str, uid: int) -> str:
    return (
        f"runuser -u {name} -- env XDG_RUNTIME_DIR=/run/user/{uid} "
        "systemctl --user start book-guard.service"
    )


def test_the_user_who_has_the_unit_gets_it_started(
    tmp_path: Path, run_script: Run
) -> None:
    pc = _Pc(tmp_path)
    pc.user("kuchy", 1000, unit=True)
    pc.user("guest", 1001, unit=False)

    calls, said = pc.resume(run_script, "post", "suspend")

    assert calls == [_start("kuchy", 1000)]
    assert "started book-guard.service as kuchy" in said


def test_each_user_who_has_the_unit_gets_it_started(
    tmp_path: Path, run_script: Run
) -> None:
    pc = _Pc(tmp_path)
    pc.user("kuhy", 1000, unit=True)
    pc.user("kuchy", 1001, unit=True)

    calls, _ = pc.resume(run_script, "post", "suspend")

    assert calls == [_start("kuhy", 1000), _start("kuchy", 1001)]


def test_a_system_account_is_never_asked(tmp_path: Path, run_script: Run) -> None:
    pc = _Pc(tmp_path)
    pc.user("daemon", 999, unit=True)
    pc.user("nobody", 65534, unit=True)
    with pc.passwd.open("a", encoding="utf-8") as lines:
        lines.write("broken:x:not-a-number:0::/nowhere:/bin/false\n")

    calls, said = pc.resume(run_script, "post", "suspend")

    assert calls == []
    assert "nothing started" in said


def test_the_named_user_is_taken_as_given(tmp_path: Path, run_script: Run) -> None:
    pc = _Pc(tmp_path)
    pc.user("kuchy", 1000, unit=True)
    pc.user("other", 1001, unit=False)

    calls, _ = pc.resume(run_script, "post", "suspend", BOOK_GUARD_USER="other")

    assert calls == [_start("other", 1001)]


def test_a_named_user_who_is_not_there_starts_nothing(
    tmp_path: Path, run_script: Run
) -> None:
    pc = _Pc(tmp_path)

    calls, said = pc.resume(run_script, "post", "suspend", BOOK_GUARD_USER="ghost")

    assert calls == []
    assert "no user ghost" in said


def test_before_the_slot_and_before_the_sleep_nothing_starts(
    tmp_path: Path, run_script: Run
) -> None:
    early = _Pc(tmp_path / "early", clock="10:59")
    early.user("kuchy", 1000, unit=True)
    late = _Pc(tmp_path / "late")
    late.user("kuchy", 1000, unit=True)

    calls, said = early.resume(run_script, "post", "suspend")
    assert calls == []
    assert "the slot decides" in said
    assert late.resume(run_script, "pre", "suspend") == ([], "")
