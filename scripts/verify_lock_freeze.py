#!/usr/bin/env python3
# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
r"""Live check: which freezes of the lock's Tk loop are reported as its own.

perf.slow "slow wait: tk.mainloop" (85.9 s, 2026-12-25 11:46): the PC had been
on tty1 since the evening before, and the graphics driver held the X server of
tty7. The lock froze on a screen nobody saw, and gatelock 0.18.3 reported it.

This runs the production ``BookGuardLock`` on a private X server in a sandbox
and stops that server (SIGSTOP) twice for ``FREEZE_S``: with the monitor on
another terminal than the lock (no report allowed), then with the lock on the
monitor (exactly one report: a real freeze must still be seen).

Xvfb sits on no terminal, so the lock's is set to tty7 here; ``INFO real``
prints what the same code reads of the real display (it only looks).

    PYTHONPATH=. xvfb-run -a -s "-screen 0 1600x1200x24" \
        python3 scripts/verify_lock_freeze.py
"""

from __future__ import annotations

import logging
import os
from pathlib import Path
import subprocess
import sys
import tempfile
from typing import Final

from gatelock import error_report

from scripts.verify_lock_grab import _sandbox, _say, _tk_entries

FREEZE_S: Final = 3
SETTLE_MS: Final = 2500
WINDOW_VT: Final = "tty7"
AWAY_VT: Final = "tty1"


def _real_display() -> str:
    """What the reporter reads of the real display and monitor, unpatched."""
    server_vt = getattr(error_report, "_server_vt", None)
    if server_vt is None:
        return "this gatelock does not read the window's terminal"
    private = os.environ["DISPLAY"]
    os.environ["DISPLAY"] = ":0"
    try:
        window = server_vt()
    finally:
        os.environ["DISPLAY"] = private
    shown = error_report.ACTIVE_VT.read_text(encoding="ascii").strip()
    return f"display :0 sits on {window or '?'}, the monitor shows {shown}"


def main() -> int:
    """Freeze the lock off and on the monitor; count the reports of each."""
    display = os.environ.get("DISPLAY", "").split(".")[0]
    if display in {"", ":0"}:
        _say("refusing to run: DISPLAY must be a private X server, never :0")
        return 2
    logging.basicConfig(level=logging.WARNING, format="LOG %(name)s: %(message)s")
    _say(f"INFO real: {_real_display()}")
    server = Path(f"/tmp/.X{display[1:]}-lock").read_text(encoding="ascii").strip()
    _sandbox(real_spool=False)
    active = Path(tempfile.mkdtemp(prefix="bg-freeze-")) / "active"
    active.write_text(f"{AWAY_VT}\n", encoding="ascii")
    error_report.ACTIVE_VT = active
    error_report._server_vt = lambda: WINDOW_VT

    from book_guard import _error_report, _paths, _state
    from book_guard._lock import BookGuardLock

    _error_report.install()
    paths = _paths.paths()
    gate = BookGuardLock(paths, _state.snapshot(paths), production=True)
    root = gate.root
    counts: list[int] = []
    wait_ms = FREEZE_S * 1000 + SETTLE_MS

    def freeze() -> None:
        subprocess.Popen(
            [
                "sh",
                "-c",
                'kill -STOP "$1"; sleep "$2"; kill -CONT "$1"',
                "sh",
                server,
                str(FREEZE_S),
            ]
        )

    def on_the_monitor() -> None:
        counts.append(len(_tk_entries()))
        active.write_text(f"{WINDOW_VT}\n", encoding="ascii")
        root.after(SETTLE_MS, freeze)
        root.after(SETTLE_MS + wait_ms, end)

    def end() -> None:
        counts.append(len(_tk_entries()) - counts[0])
        gate.close()

    root.after(SETTLE_MS, freeze)
    root.after(SETTLE_MS + wait_ms, on_the_monitor)
    gate.run()
    failed = 0
    for name, wanted, got in zip(
        ("off the monitor", "on the monitor"), (0, 1), counts, strict=True
    ):
        failed += got != wanted
        _say(
            f"{'PASS' if got == wanted else 'FAIL'} lock frozen {FREEZE_S} s {name}:"
            f" {got} report(s), {wanted} wanted"
        )
    for entry in _tk_entries():
        _say(f"INFO reported {entry['durationMs']} ms")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
