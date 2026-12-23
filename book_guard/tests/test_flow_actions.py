# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The shared operations: a processing pass, the escape hatch, next quiz."""

from __future__ import annotations

from datetime import datetime, timedelta
import shutil
import subprocess
import time
from typing import TYPE_CHECKING, Any

from book_guard import _actions, _ledger
from book_guard._constants import ESCAPE_PHRASE, UPLOAD_SETTLE_SECONDS
from book_guard._inbox import InboxResult
from book_guard._ledger import ESCAPE, ESCAPE_UNDONE
from book_guard._pictos import BOOK, GLYPH
from book_guard._state import snapshot
from book_guard.tests._flow_helpers import (
    ISBN13,
    T0,
    add_escape,
    only_session,
    quiz_pair,
    rec,
    seed_photos,
)

if TYPE_CHECKING:
    import pytest

    from book_guard._paths import Paths


class _Inbox:
    """Stands in for ``process_inbox``: hands out prepared results in order."""

    def __init__(self, *results: InboxResult) -> None:
        self.results = list(results)
        self.calls: list[dict[str, Any]] = []

    def __call__(self, _paths: Paths, **kwargs: Any) -> InboxResult:
        self.calls.append(kwargs)
        return self.results.pop(0) if self.results else InboxResult()


def _record(name: str = "p") -> Any:
    return rec(name, 10, T0)


def _notifier(monkeypatch: pytest.MonkeyPatch) -> list[list[str]]:
    sent: list[list[str]] = []
    monkeypatch.setattr(shutil, "which", lambda name: f"/usr/bin/{name}")
    monkeypatch.setattr(subprocess, "run", lambda argv, **_k: sent.append(argv))
    # Each pass starts the sync unit: that start is no toast.
    monkeypatch.setattr(_actions, "kick", lambda _unit: None)
    return sent


def test_process_quiet_pass_does_not_notify(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    sent = _notifier(monkeypatch)
    inbox = _Inbox()
    monkeypatch.setattr(_actions, "process_inbox", inbox)
    monkeypatch.setattr(_actions, "unsettled", None)  # never consulted with now=
    result, snap = _actions.process(bg_paths, now=123.0)
    assert result == InboxResult()
    assert inbox.calls == [{"now": 123.0}]
    assert sent == []
    assert bg_paths.next_file.exists()
    assert snap.book is None


def test_process_reads_registers_and_notifies(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    sent = _notifier(monkeypatch)
    monkeypatch.setattr(
        _actions,
        "process_inbox",
        _Inbox(InboxResult(read=[_record()], new_isbns=[ISBN13])),
    )
    registered: list[str] = []

    def register_isbn(_paths: Paths, isbn: str) -> tuple[bool, str]:
        registered.append(isbn)
        return True, "ok"

    monkeypatch.setattr(_actions, "register_isbn", register_isbn)
    result, _snap = _actions.process(bg_paths, settle_wait=False)
    assert registered == [ISBN13]
    assert len(result.read) == 1
    (argv,) = sent
    assert argv[:3] == ["/usr/bin/notify-send", "-i", "x-office-document"]
    assert argv[3:] == [GLYPH[BOOK], f"{GLYPH[BOOK]} ?"]


def test_notify_skipped_headless_or_empty(monkeypatch: pytest.MonkeyPatch) -> None:
    _actions.notify("headless: which() is None in tests")
    sent = _notifier(monkeypatch)
    _actions.notify("")
    assert sent == []


def test_notify_survives_a_hung_or_missing_daemon(
    monkeypatch: pytest.MonkeyPatch, caplog: pytest.LogCaptureFixture
) -> None:
    """A dead notification daemon costs at most 0.9 s and never raises."""
    monkeypatch.setattr(shutil, "which", lambda name: f"/usr/bin/{name}")
    leashes: list[float] = []

    def hung(argv: list[str], **kwargs: Any) -> None:
        leashes.append(kwargs["timeout"])
        raise subprocess.TimeoutExpired(argv, kwargs["timeout"])

    monkeypatch.setattr(subprocess, "run", hung)
    _actions.notify("\N{CAMERA} 12", icon="camera-photo")
    assert leashes == [_actions.NOTIFY_TIMEOUT_S]
    assert _actions.NOTIFY_TIMEOUT_S <= 0.9

    def gone(argv: list[str], **_k: Any) -> None:
        raise FileNotFoundError(argv[0])

    monkeypatch.setattr(subprocess, "run", gone)
    _actions.notify("\N{CAMERA} 12")
    assert [r.levelname for r in caplog.records] == ["WARNING", "WARNING"]


def test_process_waits_for_settling_uploads(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    first = InboxResult(read=[_record("a")], duplicates=1, deferred=["x.jpg"])
    later = InboxResult(
        read=[_record("b")], duplicates=2, deferred=["y.jpg"], new_isbns=[]
    )
    inbox = _Inbox(first, later)
    monkeypatch.setattr(_actions, "process_inbox", inbox)
    pending = iter([1, 0])
    monkeypatch.setattr(_actions, "unsettled", lambda _inbox: next(pending))
    slept: list[float] = []
    monkeypatch.setattr(time, "sleep", slept.append)
    result, _snap = _actions.process(bg_paths)
    assert slept == [UPLOAD_SETTLE_SECONDS]
    assert inbox.calls == [{"now": None}, {}]
    assert [r.name for r in result.read] == ["a.jpg", "b.jpg"]
    assert (result.duplicates, result.deferred) == (3, ["y.jpg"])


def test_process_gives_up_waiting_after_the_cap(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(_actions, "process_inbox", _Inbox())
    monkeypatch.setattr(_actions, "unsettled", lambda _inbox: 1)
    slept: list[float] = []
    monkeypatch.setattr(time, "sleep", slept.append)
    _actions.process(bg_paths)
    assert sum(slept) == _actions._SETTLE_WAIT_MAX


def _today() -> str:
    return datetime.now().astimezone().date().isoformat()


def test_escape_needs_the_exact_phrase(bg_paths: Paths) -> None:
    assert _actions.escape_today(bg_paths, "let me go") == _actions.ESCAPE_WRONG
    assert not bg_paths.ledger.exists()


def test_escape_spends_one(bg_paths: Paths) -> None:
    typed = "  " + ESCAPE_PHRASE.replace(" ", "   \n") + " "
    assert _actions.escape_today(bg_paths, typed) is None
    (entry,) = _ledger.load(bg_paths.ledger, bg_paths.key_file).of_kind(ESCAPE)
    assert (entry.entry_id, entry.day) == (f"escape:{_today()}", _today())


def test_escape_refused_when_none_left(bg_paths: Paths) -> None:
    month = _today()[:7]
    add_escape(bg_paths, f"{month}-01")
    add_escape(bg_paths, f"{month}-02")
    assert _actions.escape_today(bg_paths, ESCAPE_PHRASE) == _actions.ESCAPE_NO_ROOM


def test_undo_escape_appends_a_cancelling_row(bg_paths: Paths) -> None:
    day = datetime.now().astimezone().date()
    add_escape(bg_paths, day.isoformat())
    assert _actions.undo_escape(bg_paths, day, "reader failed") is True
    ledger = _ledger.load(bg_paths.ledger, bg_paths.key_file)
    (row,) = ledger.of_kind(ESCAPE_UNDONE)
    assert (row.entry_id, row.day, row.amount) == (f"unescape:{day}", str(day), 0)
    assert row.detail == {"reason": "reader failed"}
    assert len(ledger.of_kind(ESCAPE)) == 1  # the record only grows
    assert snapshot(bg_paths).escaped_today is False


def test_undo_escape_refused_without_an_escape(bg_paths: Paths) -> None:
    day = datetime.now().astimezone().date()
    assert _actions.undo_escape(bg_paths, day, "x") is False
    assert not bg_paths.ledger.exists()


def test_undo_escape_only_once(bg_paths: Paths) -> None:
    day = datetime.now().astimezone().date()
    add_escape(bg_paths, day.isoformat())
    assert _actions.undo_escape(bg_paths, day, "a") is True
    assert _actions.undo_escape(bg_paths, day, "b") is False
    ledger = _ledger.load(bg_paths.ledger, bg_paths.key_file)
    assert len(ledger.of_kind(ESCAPE_UNDONE)) == 1


def test_next_quiz(bg_paths: Paths) -> None:
    assert _actions.next_quiz(bg_paths) is None
    older = quiz_pair("old", T0)
    newer = quiz_pair("new", T0 + timedelta(hours=1))
    seed_photos(bg_paths, *older, *newer)
    first = _actions.next_quiz(bg_paths)
    assert first is not None
    assert first.session.session_id == only_session(older).session_id
    wanted = only_session(newer).session_id
    picked = _actions.next_quiz(bg_paths, session_id=wanted)
    assert picked is not None
    assert picked.session.session_id == wanted
    assert _actions.next_quiz(bg_paths, session_id="session:none") is None
