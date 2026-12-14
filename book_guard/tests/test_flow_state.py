# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The snapshot, its JSON twin, its text rendering and publishing both."""

from __future__ import annotations

from datetime import date, timedelta
import json
import logging
from typing import TYPE_CHECKING

from book_guard import _publish
from book_guard._bookindex import index_path
from book_guard._ledger import CREDIT, ESCAPE_UNDONE, REJECT
from book_guard._sessions import NEEDS_QUIZ
from book_guard._state import CREDITED, awaiting_quiz, snapshot
from book_guard._state_json import SCHEMA, to_json
from book_guard.tests._flow_helpers import (
    ISBN13,
    LOCKED_DAY,
    T0,
    add_book,
    add_credit,
    add_entry,
    add_escape,
    check_pair,
    only_session,
    quiz_pair,
    rec,
    seed_photos,
)

if TYPE_CHECKING:
    import pytest

    from book_guard._paths import Paths


def _seed_three_sessions(paths: Paths) -> list[str]:
    """A credited, a failed and a check-waiting session, plus an open start."""
    credited = quiz_pair("a", T0)
    failed = quiz_pair("b", T0 + timedelta(hours=1))
    waiting = check_pair("c", T0 + timedelta(hours=2))
    lone = rec("lone", 50, T0 + timedelta(hours=3))
    seed_photos(paths, *credited, *failed, *waiting, lone)
    ids = [only_session(p).session_id for p in (credited, failed, waiting)]
    add_entry(paths, ids[0], CREDIT, "2026-10-05", 1)
    add_entry(paths, ids[1], REJECT, "2026-10-05")
    add_entry(
        paths, f"{ids[1]}#2", REJECT, "2026-10-05"
    )  # its rewrite failed too: still open
    return ids


def test_before_the_gate_starts(bg_paths: Paths) -> None:
    snap = snapshot(bg_paths, today=date(2026, 9, 20))
    assert (snap.locked, snap.reason) == (False, "book-guard starts on 2026-10-01")
    assert snap.book is None
    assert snap.open_start is None


def test_free_day(bg_paths: Paths) -> None:
    snap = snapshot(bg_paths, today=LOCKED_DAY, is_free=lambda d: d == LOCKED_DAY)
    assert (snap.locked, snap.reason, snap.sick_today) == (
        False,
        "today is a free day",
        False,
    )


def test_escaped_today(bg_paths: Paths) -> None:
    add_escape(bg_paths, LOCKED_DAY.isoformat())
    add_escape(bg_paths, "2026-09-30")  # another month: not counted
    snap = snapshot(bg_paths, today=LOCKED_DAY)
    assert snap.reason == "today's lock was skipped with the escape hatch"
    assert (snap.locked, snap.escaped_today, snap.escapes_left) == (False, True, 1)


def test_undone_escape_is_not_escaped_and_not_spent(bg_paths: Paths) -> None:
    add_escape(bg_paths, LOCKED_DAY.isoformat())
    add_escape(bg_paths, "2026-10-02")
    add_entry(bg_paths, f"unescape:{LOCKED_DAY}", ESCAPE_UNDONE, LOCKED_DAY.isoformat())
    snap = snapshot(bg_paths, today=LOCKED_DAY)
    assert (snap.locked, snap.escaped_today, snap.escapes_left) == (True, False, 1)
    assert snap.reason.startswith("359 pages behind")


def test_unescape_without_escape_changes_nothing(bg_paths: Paths) -> None:
    add_entry(bg_paths, f"unescape:{LOCKED_DAY}", ESCAPE_UNDONE, LOCKED_DAY.isoformat())
    snap = snapshot(bg_paths, today=LOCKED_DAY)
    assert (snap.escaped_today, snap.escapes_left) == (False, 2)


def test_behind_locks(bg_paths: Paths) -> None:
    snap = snapshot(bg_paths, today=LOCKED_DAY)
    assert (snap.locked, snap.reason) == (
        True,
        "359 pages behind the pace line; 20 more pages read today open it",
    )
    assert snap.escapes_left == 2


def test_twenty_pages_today_open_the_lock_while_behind(bg_paths: Paths) -> None:
    add_credit(bg_paths, LOCKED_DAY.isoformat(), 12)
    add_credit(bg_paths, LOCKED_DAY.isoformat(), 8)
    snap = snapshot(bg_paths, today=LOCKED_DAY)
    assert (snap.locked, snap.reason) == (
        False,
        "20 pages read today (still 339 behind the pace line)",
    )


def test_nineteen_pages_today_stay_locked(bg_paths: Paths) -> None:
    add_credit(bg_paths, LOCKED_DAY.isoformat(), 19)
    # Yesterday's reading is not today's: it moves the line, not the pass.
    add_credit(bg_paths, (LOCKED_DAY - timedelta(days=1)).isoformat(), 30)
    snap = snapshot(bg_paths, today=LOCKED_DAY)
    assert (snap.locked, snap.reason) == (
        True,
        "310 pages behind the pace line; 1 more page read today open it",
    )


def test_on_pace(bg_paths: Paths) -> None:
    add_credit(bg_paths, "2026-10-14", 423)
    snap = snapshot(bg_paths, today=LOCKED_DAY)
    assert (snap.locked, snap.reason) == (False, "on pace")


def test_escapes_left_never_negative(bg_paths: Paths) -> None:
    for day in ("2026-10-01", "2026-10-02", "2026-10-03"):
        add_escape(bg_paths, day)
    assert snapshot(bg_paths, today=LOCKED_DAY).escapes_left == 0


def test_session_views_take_ledger_verdicts(bg_paths: Paths) -> None:
    ids = _seed_three_sessions(bg_paths)
    snap = snapshot(bg_paths, today=LOCKED_DAY)
    # The third waited on its check photo; with no check page it waits on
    # its summary at once.
    assert [v.status for v in snap.sessions] == [CREDITED, NEEDS_QUIZ, NEEDS_QUIZ]
    assert [v.session.session_id for v in snap.sessions] == ids
    # A failed summary is asked again.
    assert awaiting_quiz(snap) == [snap.sessions[1], snap.sessions[2]]
    assert snap.open_start is not None
    assert snap.open_start.page == 50


def test_to_json_full(bg_paths: Paths) -> None:
    _seed_three_sessions(bg_paths)
    add_book(bg_paths)
    index_path(bg_paths, ISBN13).parent.mkdir(parents=True)
    index_path(bg_paths, ISBN13).touch()
    snap = snapshot(bg_paths, today=LOCKED_DAY)
    doc = to_json(bg_paths, snap)
    assert doc["schema"] == SCHEMA
    assert doc["today"] == "2026-10-15"
    assert doc["book"] == {
        "isbn": ISBN13,
        "title": "War",
        "author": "Tol",
        "pages": 300,
        "has_file": True,
        "chapters": [],
        "chapter": None,
        "latest_page": 50,
        "ebook": None,
    }
    assert doc["pace"]["month"] == "2026-10"
    assert doc["pace"]["behind"] == 358
    # Thu Oct 15 asks its 15-weight share of the 548.3 left at the switch; the
    # debt fills the five weekends left to 60 (48.5 base, 12 a day) and the
    # rest carries.
    keys = ("today_required", "debt_per_day", "debt_days_left", "debt_unplaced")
    assert [doc["pace"][k] for k in keys] == [15, 12, 5, 301]
    assert doc["pace"]["bonus_today"] is False
    assert doc["open_start"]["page"] == 50
    first = doc["sessions"][0]
    assert (first["status"], first["book"], first["check_page"]) == (
        CREDITED,
        "War",
        10,
    )
    assert doc["todo"][0].startswith("REWRITE THE SUMMARY at the PC for p. ")
    assert first["detail"].startswith("sessions/session_")
    assert len(doc["photos"]) == 9
    newest = doc["photos"][0]
    assert newest["file"].startswith("processed/")
    assert newest["file"].endswith(newest["name"])
    assert newest["thumb"].startswith("thumbs/")
    json.dumps(doc)


def test_to_json_empty(bg_paths: Paths) -> None:
    seed_photos(bg_paths, *quiz_pair())
    doc = to_json(bg_paths, snapshot(bg_paths, today=LOCKED_DAY))
    assert doc["book"] is None
    assert doc["open_start"] is None
    assert doc["sessions"][0]["book"] == ""
    assert doc["sessions"][0]["status"] == NEEDS_QUIZ


def test_publish_writes_both_files(bg_paths: Paths) -> None:
    snap = snapshot(bg_paths, today=LOCKED_DAY)
    _publish.write_next_file(bg_paths, snap)
    body = bg_paths.next_file.read_text(encoding="utf-8")
    assert body.startswith("book-guard -- open this after uploading photos.\n\n")
    assert "LOCKED: 359 pages behind the pace line" in body
    assert body.endswith("Page numbers must be visible.\n")
    state = json.loads(bg_paths.state_file.read_text(encoding="utf-8"))
    assert state["locked"] is True


def test_publish_failure_is_logged_not_raised(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch, caplog: pytest.LogCaptureFixture
) -> None:
    def full(*_args: object) -> None:
        msg = "disk full"
        raise OSError(msg)

    monkeypatch.setattr(_publish, "write_text", full)
    with caplog.at_level(logging.WARNING):
        _publish.write_next_file(bg_paths, snapshot(bg_paths, today=LOCKED_DAY))
    assert "disk full" in caplog.text
    assert not bg_paths.state_file.exists()


def test_caught_up_after_an_escape_says_on_pace(bg_paths: Paths) -> None:
    add_escape(bg_paths, LOCKED_DAY.isoformat())
    assert snapshot(bg_paths, today=LOCKED_DAY).reason == (
        "today's lock was skipped with the escape hatch"
    )
    add_credit(bg_paths, "2026-10-14", 438)
    snap = snapshot(bg_paths, today=LOCKED_DAY)
    assert (snap.locked, snap.reason, snap.escaped_today) == (False, "on pace", True)
