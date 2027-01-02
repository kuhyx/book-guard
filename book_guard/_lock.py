# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The gate: lock the PC while the month's reading is behind the pace line.

gatelock owns the surfaces, grab and arbitration; this module supplies the
hooks and the loop that decides when to let go. Slow work (vision calls,
grading) runs on a worker thread: a blocking call would freeze the hard lock.
"""

from __future__ import annotations

from datetime import datetime
import logging
from traceback import format_exc
from typing import TYPE_CHECKING, Final

from gatelock import (
    Arbiter,
    GateRoot,
    GrabPolicy,
    LockConfig,
    LockWindow,
    assert_not_under_pytest,
    wait_for_turn,
    wait_for_x_server,
)
from gatelock.error_report import watch_stalls

from book_guard import _error_report, _ledger, _pictos
from book_guard._actions import ESCAPE_NO_ROOM, ESCAPE_WRONG, escape_today, process
from book_guard._autogrant import auto_grant
from book_guard._claude import ClaudeUnavailableError
from book_guard._constants import ESCAPE_PHRASE, POLL_INTERVAL_MS, RANK_BOOK_GUARD
from book_guard._grading import quiz_one
from book_guard._lock_view import (
    build_inputs,
    build_status,
    install_demo_close,
    make_vars,
)
from book_guard._night_lockdown import gate_hold
from book_guard._publish import write_next_file
from book_guard._state import Snapshot, awaiting_quiz, snapshot
from book_guard._sync import sync_ledger
from book_guard._worker import OneJob

if TYPE_CHECKING:
    from datetime import date
    import tkinter as tk

    from gatelock import SurfaceInfo

    from book_guard._lock_view import PrimaryWidgets
    from book_guard._paths import Paths
    from book_guard._quiz import Verdict

_logger: Final = logging.getLogger(__name__)
_TICK_MS: Final = 500


def _ignore(_result: object) -> None:
    """The no-op completion for background work nobody waits on."""


class BookGuardLock:
    """A gatelock consumer that releases once reading is back on pace."""

    _rank = RANK_BOOK_GUARD

    def __init__(self, paths: Paths, snap: Snapshot, *, production: bool) -> None:
        """Arm the lock. Demo mode (the default) uses a local grab."""
        assert_not_under_pytest("the book-guard lock")
        self._paths = paths
        self._snap = snap
        self._demo = not production
        self._closed = False
        self._inputs: dict[str, PrimaryWidgets] = {}
        self._worker = OneJob()
        self._config = LockConfig(
            mode="hard",
            overrideredirect=True,
            grab=GrabPolicy(
                kind="global" if production else "local", disable_vt=production
            ),
            app_name="book_guard",
            rank=self._rank,
        )
        self.root = GateRoot()
        self.root.title("book_guard")
        self._vars = make_vars(self.root)
        arbiter = Arbiter(
            "book_guard",
            self._rank,
            grab=self._config.resolved_grab(),
            disable_vt=self._config.resolved_disable_vt(),
        )
        arbiter.publish()
        if production:
            wait_for_turn(arbiter)
        arbiter.acquire_holder()
        self._lock = LockWindow(self.root, self._config, hooks=self, arbiter=arbiter)
        self._lock.setup()
        self._render()
        self._lock.grab_input()
        self.root.after(POLL_INTERVAL_MS, self._poll)
        self.root.after(_TICK_MS, self._tick)

    # -- gatelock hooks ---------------------------------------------------

    def build_surface(self, parent: tk.Misc, surface: SurfaceInfo) -> None:
        """Paint an output; the form goes on the primary, or index 0 if none (Xvfb)."""
        column = build_status(parent, self._vars)
        if surface.is_primary or surface.index == 0:
            self._inputs[surface.output_name] = build_inputs(
                column, self._vars, on_submit=self._submit, on_escape=self._escape
            )
        if self._demo:
            install_demo_close(parent, self.close)

    def teardown_surface(self, surface: SurfaceInfo) -> None:
        """Forget the inputs if their output went away."""
        self._inputs.pop(surface.output_name, None)

    def on_focus_ready(self, surface: SurfaceInfo | None) -> None:
        """Lift the lock over the screen, then focus the summary box.

        gatelock lifts its surfaces only after a prompt yield, so a lock armed
        while the grab is free or held elsewhere stays under the backdrop and
        paints a flat background with no widgets. Lifting here paints it at once. A system prompt is still raised above
        the lock by gatelock after its own yield delay.
        """
        self._lock.surfaces.raise_all()
        widgets = self._inputs.get(surface.output_name) if surface else None
        if widgets is not None:
            widgets.summary.focus_force()

    def on_callback_error(self) -> None:
        """A Tk callback raised: say so and keep the lock up."""
        _logger.error("a Tk callback raised inside the lock:\n%s", format_exc())
        self._vars.say(_pictos.WARN)

    def on_close(self) -> None:
        """Every exit path: stop the worker without waiting on a model call."""
        self._worker.shutdown()

    # -- behaviour ----------------------------------------------------------

    def _render(self) -> None:
        self._vars.show(_pictos.build(self._snap, recent=4))

    def _tick(self) -> None:
        try:
            finished = self._worker.finish_if_done()
        except (ClaudeUnavailableError, OSError, ValueError) as exc:
            _logger.warning("background job failed inside the lock: %s", exc)
            self._vars.say(_pictos.WARN)
            finished = True
        try:
            if finished:
                self._refresh()
            self._vars.spin()
        finally:
            # A ledger that cannot be read now may be whole at the next look.
            if not self._closed:
                self.root.after(_TICK_MS, self._tick)

    def _released(self) -> bool:
        return not self._snap.locked

    def _refresh(self) -> None:
        # The clock is passed so an unread count still locks once 11:00 has
        # passed on the lock's day (the verdict is re-read, never frozen).
        self._snap = snapshot(
            self._paths, today=self._snap.today, now=datetime.now().astimezone()
        )
        write_next_file(self._paths, self._snap)
        if self._released():
            _logger.info("released: %s", self._snap.reason)
            self.close()
            return
        self._render()

    def _poll(self) -> None:
        self._worker.start(lambda: process(self._paths, settle_wait=False), _ignore)
        if not self._closed:
            self.root.after(POLL_INTERVAL_MS, self._poll)

    def _typed(self, field: str) -> str:
        """The first non-empty text in ``field`` across the input forms."""
        for widgets in self._inputs.values():
            if field == "summary":
                text = widgets.summary.get("1.0", "end").strip()
            else:
                text = widgets.escape.get().strip()
            if text:
                return text
        return ""

    def _submit(self) -> None:
        pending = awaiting_quiz(self._snap)
        text = self._typed("summary")
        if not pending or not text:
            return
        if self._worker.busy:
            self._vars.say(_pictos.RETRY)  # not taken: send it again in a moment
            return
        self._vars.say(busy=True)

        def done(verdict: Verdict) -> None:
            topics = "\n".join(f"- {m}" for m in verdict.missing)
            if verdict.passed:
                self._vars.say(_pictos.OK)
            else:
                self._vars.say(_pictos.NO, topics)
            for widgets in self._inputs.values():
                widgets.summary.delete("1.0", "end")
                widgets.meter()

        self._worker.start(lambda: quiz_one(self._paths, pending[0], text), done)

    def _escape(self) -> None:
        error = escape_today(self._paths, self._typed("escape"))
        if error == ESCAPE_WRONG:
            self._vars.say(_pictos.NO, ESCAPE_PHRASE)
        elif error == ESCAPE_NO_ROOM:
            self._vars.say(_pictos.NO)
        else:
            self._refresh()

    def close(self) -> None:
        """Release the lock. Idempotent."""
        if not self._closed:
            self._closed = True
            self._lock.close()

    def run(self) -> None:
        """Run Tk until release; the stall watch starts after wait_for_turn's sleep."""
        if _error_report.SLOT.reporter is not None:
            watch_stalls(self.root, _error_report.SLOT.reporter)
        self._lock.run()


def run_gate(paths: Paths, *, production: bool, today: date | None = None) -> int:
    """Decide, and lock only when behind pace. Exit 0 either way."""
    if not _ledger.key_usable(paths.key_file):
        _logger.error("integrity key %s unreadable -- gate not armed", paths.key_file)
        return 0
    if production:
        # No X at start is a wait, not a TclError crash loop (~15,700 restarts,
        # 2026-11-17), and it comes before deciding: the verdict is the later one.
        wait_for_x_server()
    sync_ledger(paths)  # pages another PC credited count before the verdict
    auto_grant(paths, today=today)
    snap = snapshot(paths, today=today)
    write_next_file(paths, snap)
    if not snap.locked:
        _logger.info("not locking: %s", snap.reason)
        return 0
    if skip := gate_hold(paths, wait=production):
        _logger.warning("not locking yet: %s; %s", snap.reason, skip)
        return 0
    _logger.warning("locking: %s", snap.reason)
    BookGuardLock(paths, snap, production=production).run()
    return 0
