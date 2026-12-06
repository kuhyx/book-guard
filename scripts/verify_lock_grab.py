#!/usr/bin/env python3
# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
# pylint: disable=consider-using-with
r"""Live check of the book-guard lock while another app holds the screen grab.

perf.slow "slow wait: tk.mainloop" (longest wait 1228 ms, 2026-12-05): Tk's
``grab -global`` blocks the whole event loop for about 1 s each time another X
client holds the grab, and the lock retried every 200 ms. gatelock asks X first
(``_grabprobe``), but only with python-xlib installed: the ``[randr]`` extra
that book-guard now depends on. Without it every retry hit the blocking call.

This runs the production ``BookGuardLock`` on a private X server, in a
throwaway sandbox (its own ledger, claims and error spool), with a foreign Tk
client holding the global grab. It writes the seconds for each check:

    drawn_s      lock constructed -> its window is mapped. Includes gatelock's
                 1.5 s startup grace (``_queue.STARTUP_GRACE_SECONDS``), which
                 runs before any window exists on every production start.
    drawn_after_grace_s
                 the same, minus that grace: the time the lock spends drawing
                 once it is allowed to arm. This is the one gated on.
    worst_gap_s  longest Tk loop gap while the other app holds the grab
    grab_s       other app lets go -> the lock holds the grab
    free_s       --free: no other app; the lock holds the grab once its startup
                 grace ends
    click_s      a click on the lock's Submit button -> Tk handled it
    perf.slow    book-guard's own stall watch: tk.mainloop reports in the spool

    PYTHONPATH=. xvfb-run -a -s "-screen 0 1600x1200x24" \
        python3 scripts/verify_lock_grab.py [--hold 10] [--free] [--shots DIR]
        [--spool real]

``--spool real`` writes the stall reports to the real error spool, so the board
shows them after the next ``app-errors ingest``. Run it under the system python
(``/usr/bin/python3``) to check the production interpreter.

Exit 0 only when every check passes. Refuses to run on DISPLAY ":0".
"""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import select
import subprocess
import sys
import tempfile
import time
import tkinter as tk
from typing import TYPE_CHECKING, Final

if TYPE_CHECKING:
    from book_guard._lock import BookGuardLock

LIMIT_S: Final = 1.0
BEAT_MS: Final = 50
MONITOR_MS: Final = 20
CLICK_AFTER_S: Final = 0.2
SHOT_AFTER_S: Final = 0.3
SETTLE_S: Final = 0.5
READY_WAIT_S: Final = 8.0
VIEWABLE_TRIES: Final = 100
VIEWABLE_WAIT_S: Final = 0.05
DEADLINE_PAD_S: Final = 30.0


def _say(message: str) -> None:
    sys.stdout.write(f"{message}\n")
    sys.stdout.flush()


def holder_main() -> int:
    """The foreign client: take the global grab, let go when told (or on EOF)."""
    root = tk.Tk()
    root.title("steam_game")
    root.geometry("400x200+10+10")
    # A grab needs a viewable window. Poll for it: wait_visibility can hang on a
    # bare X server with no window manager (gatelock's helper hit the same).
    for _ in range(VIEWABLE_TRIES):
        root.update()
        if root.winfo_viewable():
            break
        time.sleep(VIEWABLE_WAIT_S)
    root.grab_set_global()
    _say("READY")

    def poll() -> None:
        if not select.select([sys.stdin], [], [], 0)[0]:
            root.after(50, poll)
            return
        if sys.stdin.readline().strip() in {"release", ""}:
            root.grab_release()
            _say("RELEASED")
            root.destroy()
            return
        root.after(50, poll)

    root.after(50, poll)
    root.mainloop()
    return 0


def _start_holder() -> subprocess.Popen[str]:
    holder = subprocess.Popen(
        [sys.executable, str(Path(__file__).resolve()), "--holder"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        text=True,
        env=os.environ.copy(),
    )
    line = ""
    if holder.stdout and select.select([holder.stdout], [], [], READY_WAIT_S)[0]:
        line = holder.stdout.readline().strip()
    if line != "READY":
        holder.kill()
        _say(f"FAIL the other app did not take the grab ({line!r})")
        raise SystemExit(1)
    return holder


def _sandbox(*, real_spool: bool) -> Path:
    """Point every book-guard and gatelock state path at a throwaway tree.

    ``real_spool`` keeps ``XDG_STATE_HOME`` on the real state dir, so the stall
    watch writes to the spool that ``app-errors ingest`` drains onto the board.
    The ledger, claims and runtime dir stay in the sandbox either way.
    """
    base = Path(tempfile.mkdtemp(prefix="bg-lockcheck-"))
    (base / "run").mkdir()
    (base / "state").mkdir()
    os.environ["BOOK_GUARD_ROOT"] = str(base)
    os.environ["XDG_RUNTIME_DIR"] = str(base / "run")
    if real_spool:
        os.environ.setdefault("XDG_STATE_HOME", str(Path.home() / ".local" / "state"))
    else:
        os.environ["XDG_STATE_HOME"] = str(base / "state")
    return base


class _Probe:
    """Times one production lock run from inside the lock's own Tk loop."""

    def __init__(
        self,
        gate: BookGuardLock,
        holder: subprocess.Popen[str] | None,
        *,
        hold_s: float,
        shots: Path | None,
        started: float,
        grace_s: float,
    ) -> None:
        self.gate = gate
        self.root = gate.root
        self.lock = gate._lock
        self.holder = holder
        self.hold_s = hold_s
        self.shots = shots
        self.results: dict[str, float] = {}
        # Taken before the lock is built, so drawn_s includes its constructor.
        self.started = started
        # The lock may only arm after gatelock's startup grace (no-holder case).
        self.grace_s = grace_s
        self._beat_at = time.monotonic()
        self._released_at: float | None = None
        self._grabbed_at: float | None = None
        self._clicked_at: float | None = None
        self._answered_at: float | None = None
        self._shot_taken: set[str] = set()
        self._shooters: list[subprocess.Popen[bytes]] = []

    def start(self) -> None:
        """Arm the heartbeat and the monitor on the lock's own loop."""
        self.root.after(BEAT_MS, self._beat)
        self.root.after(MONITOR_MS, self._monitor)

    def _beat(self) -> None:
        now = time.monotonic()
        gap = now - self._beat_at
        self.results["worst_gap_s"] = max(self.results.get("worst_gap_s", 0.0), gap)
        self._beat_at = now
        self.root.after(BEAT_MS, self._beat)

    def _monitor(self) -> None:
        now = time.monotonic()
        if "drawn_s" not in self.results and self.root.winfo_ismapped():
            self.results["drawn_s"] = now - self.started
        self._release_when_due(now)
        self._note_grab(now)
        self._click_when_due(now)
        self._shoot_when_due()
        if self._finished(now) or now - self.started > self.hold_s + DEADLINE_PAD_S:
            if "click_s" not in self.results:
                _say("FAIL no click on Submit was handled before the run ended")
            self.gate.close()
            return
        self.root.after(MONITOR_MS, self._monitor)

    def _release_when_due(self, now: float) -> None:
        if self.holder is None or self._released_at is not None:
            return
        if now - self.started >= self.hold_s:
            if self.holder.stdin:
                self.holder.stdin.write("release\n")
                self.holder.stdin.flush()
            self._released_at = now

    def _note_grab(self, now: float) -> None:
        if self._grabbed_at is not None or not self.lock.recovery.holds_grab():
            return
        if self.holder is not None and self._released_at is None:
            return
        self._grabbed_at = now
        since = (
            self.started + self.grace_s if self.holder is None else self._released_at
        )
        self.results["free_s" if self.holder is None else "grab_s"] = now - (
            since or now
        )

    def _click_when_due(self, now: float) -> None:
        if self._grabbed_at is None or self._clicked_at is not None:
            return
        if now - self._grabbed_at < CLICK_AFTER_S:
            return
        inputs = next(iter(self.gate._inputs.values()), None)
        if inputs is None or not inputs.submit.winfo_ismapped():
            return
        button = inputs.submit
        button.bind("<ButtonRelease-1>", self._answered, add="+")
        x = button.winfo_rootx() + button.winfo_width() // 2
        y = button.winfo_rooty() + button.winfo_height() // 2
        self._clicked_at = time.monotonic()
        subprocess.run(
            ["xdotool", "mousemove", "--sync", str(x), str(y), "click", "1"],
            check=False,
        )

    def _answered(self, _event: object) -> None:
        if self._clicked_at is not None and self._answered_at is None:
            self._answered_at = time.monotonic()
            self.results["click_s"] = self._answered_at - self._clicked_at

    def _shoot_when_due(self) -> None:
        if "drawn_s" in self.results:
            self._shoot("drawn", self.results["drawn_s"] + SHOT_AFTER_S)
        if self.holder is not None and self._released_at is None:
            self._shoot("held", self.hold_s / 2)  # mid-hold: repaints while held
        if self._grabbed_at is not None:
            self._shoot("grabbed", self._grabbed_at + SHOT_AFTER_S - self.started)

    def _shoot(self, name: str, due_s: float) -> None:
        """Screenshot the root window once ``due_s`` has passed, without blocking Tk."""
        if self.shots is None or name in self._shot_taken:
            return
        if time.monotonic() - self.started < due_s:
            return
        self._shot_taken.add(name)
        self.shots.mkdir(parents=True, exist_ok=True)
        self._shooters.append(
            subprocess.Popen(
                ["import", "-window", "root", str(self.shots / f"{name}.png")],
            )
        )

    def _finished(self, now: float) -> bool:
        return (
            "drawn_s" in self.results
            and self._grabbed_at is not None
            and "click_s" in self.results
            and now - self._grabbed_at >= SETTLE_S
        )

    def finish(self) -> None:
        """Wait for the screenshots and the foreign client to exit."""
        for shooter in self._shooters:
            shooter.wait(timeout=READY_WAIT_S)
        if self.holder is not None:
            if self.holder.stdin:
                self.holder.stdin.close()
            self.holder.wait(timeout=READY_WAIT_S)


def _tk_entries() -> list[dict[str, object]]:
    """Every ``tk.mainloop`` perf.slow report in the spool in use (sandbox or real)."""
    spool = Path(os.environ["XDG_STATE_HOME"]) / "app-errors-spool" / "book-guard.jsonl"
    if not spool.exists():
        return []
    return [
        json.loads(line)
        for line in spool.read_text(encoding="utf-8").splitlines()
        if '"tk.mainloop"' in line
    ]


def check(
    hold_s: float, *, free: bool, shots: Path | None, real_spool: bool = False
) -> dict[str, float]:
    """Run the production lock once; return the timed results in seconds."""
    _sandbox(real_spool=real_spool)
    from gatelock._queue import STARTUP_GRACE_SECONDS

    from book_guard import _error_report, _paths, _state
    from book_guard._lock import BookGuardLock

    # The production stall watch. Sandbox spool by default; with real_spool the
    # reports go where the board reads them, so only this run's entries count.
    before = len(_tk_entries())
    _error_report.install()
    paths = _paths.paths()
    snap = _state.snapshot(paths)
    if not snap.locked:
        _say("FAIL the sandbox snapshot is not locked; nothing to check")
        raise SystemExit(1)

    holder = None if free else _start_holder()
    started = time.monotonic()
    gate = BookGuardLock(paths, snap, production=True)
    results: dict[str, float] = {"ctor_s": time.monotonic() - started}
    probe = _Probe(
        gate,
        holder,
        hold_s=hold_s,
        shots=shots,
        started=started,
        grace_s=STARTUP_GRACE_SECONDS,
    )
    probe.start()
    gate.run()
    probe.finish()
    results.update(probe.results)
    if "drawn_s" in results:
        results["drawn_after_grace_s"] = max(
            0.0, results["drawn_s"] - STARTUP_GRACE_SECONDS
        )
    new = _tk_entries()[before:]
    results["slow_tk_mainloop"] = float(len(new))
    results["slow_max_ms"] = max((float(e["durationMs"]) for e in new), default=0.0)
    return results


def _report(results: dict[str, float], *, free: bool, spool: str) -> int:
    failed = 0
    _say(f"INFO ctor_s={results.get('ctor_s', 0.0):.3f}s (constructor only, not gated)")
    _say(
        f"INFO drawn_s={results.get('drawn_s', 0.0):.3f}s (includes the startup grace)"
    )
    timed = (
        "drawn_after_grace_s",
        "worst_gap_s",
        "free_s" if free else "grab_s",
        "click_s",
    )
    for name in timed:
        value = results.get(name)
        if value is None:
            _say(f"FAIL {name} not measured")
            failed += 1
            continue
        ok = value < LIMIT_S
        failed += not ok
        _say(f"{'PASS' if ok else 'FAIL'} {name}={value:.3f}s (< {LIMIT_S:.0f} s)")
    slow = results.get("slow_tk_mainloop", 0.0)
    failed += slow != 0
    _say(
        f"{'PASS' if slow == 0 else 'FAIL'} perf.slow tk.mainloop reports={slow:.0f} "
        f"in the {spool} spool "
        f"(worst {results.get('slow_max_ms', 0.0):.0f} ms; none allowed)"
    )
    return 1 if failed else 0


def main() -> int:
    """Parse the flags, refuse the real display, run the check, report."""
    parser = argparse.ArgumentParser(
        description="Live check of the lock vs a held grab."
    )
    parser.add_argument("--holder", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument(
        "--hold", type=float, default=10.0, help="seconds the other app keeps the grab"
    )
    parser.add_argument(
        "--free",
        action="store_true",
        help="no other app: the lock takes the grab at once",
    )
    parser.add_argument(
        "--shots", type=Path, help="directory for root-window screenshots"
    )
    parser.add_argument(
        "--spool",
        choices=("sandbox", "real"),
        default="sandbox",
        help="real: stall reports go to the board's spool (ledger stays sandboxed)",
    )
    args = parser.parse_args()
    if args.holder:
        return holder_main()
    if os.environ.get("DISPLAY", "").split(".")[0] in {"", ":0"}:
        _say("refusing to run: DISPLAY must be a private X server, never :0")
        return 2
    real = args.spool == "real"
    results = check(args.hold, free=args.free, shots=args.shots, real_spool=real)
    return _report(results, free=args.free, spool=args.spool)


if __name__ == "__main__":
    sys.exit(main())
