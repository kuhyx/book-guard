# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Reading in the app counts by itself: no summary, and short breaks joined."""

from __future__ import annotations

from datetime import timedelta
import json
import logging
from typing import TYPE_CHECKING

import pytest

from book_guard import _ledger, _quiz
from book_guard._actions import process
from book_guard._app_handlers import HANDLERS
from book_guard._ebook_credit import credit_reads, joined
from book_guard._library import write_library
from book_guard._requests import Response
from book_guard._sessions import NEEDS_QUIZ, TOO_FAST, EbookSpan, Session
from book_guard._state import CREDITED, snapshot
from book_guard._state_json import to_json
from book_guard.tests._ebook_flow import NOW, SUMMARY, map_book, send_session
from book_guard.tests._ebook_helpers import middle
from book_guard.tests._flow_helpers import rec

if TYPE_CHECKING:
    from book_guard._paths import Paths

ONE = "session:ebook-abcdef0123456789"
TWO = "session:ebook-0123456789abcdef"


@pytest.fixture
def mapped(bg_paths: Paths) -> Paths:
    """A registered book with its ebook indexed, five pages photographed."""
    return map_book(bg_paths)


def again(
    paths: Paths, *, after: timedelta, pages: int = 8, lasted: timedelta
) -> Response:
    """The book opened again where the first read (40-52) left it."""
    start = NOW - timedelta(hours=1) + after
    response: Response = send_session(
        paths,
        session="0123456789abcdef",
        start_offset=middle(52),
        end_offset=middle(52 + pages),
        started_at=start.isoformat(),
        ended_at=(start + lasted).isoformat(),
    )
    return response


def test_a_pass_credits_what_was_read_in_the_app(
    mapped: Paths, caplog: pytest.LogCaptureFixture
) -> None:
    caplog.set_level(logging.INFO)
    assert send_session(mapped).ok
    _result, snap = process(mapped)
    (view,) = [v for v in snap.sessions if v.session.estimated]
    assert view.status == CREDITED
    assert view.last_verdict is None  # nobody graded anything
    assert "read in the app, 12 pages credited" in caplog.text
    (row,) = _ledger.load(mapped.ledger, mapped.key_file).verdicts()[ONE]
    assert row.amount == 12
    assert row.detail["grader"] == "reading"
    assert row.detail["graded"] == "0"
    assert row.detail["summary"] == ""
    assert row.detail["source"] == "ebook"
    assert credit_reads(mapped) == []  # once only


def test_a_summary_sent_all_the_same_is_not_waited_for(mapped: Paths) -> None:
    # An app from before this rule may still have one in its outbox.
    assert send_session(mapped).ok
    credit_reads(mapped)
    late = HANDLERS["summary"](mapped, {"session_id": ONE, "summary": SUMMARY})
    assert late == Response(ok=False, code="not_waiting")


def test_closing_the_book_for_a_moment_is_one_session(mapped: Paths) -> None:
    assert send_session(mapped).ok
    minutes = timedelta(minutes=8)
    assert again(mapped, after=timedelta(seconds=20), lasted=minutes).ok
    rows = credit_reads(mapped)
    assert [(r.entry_id, r.amount) for r in rows] == [(ONE, 12), (TWO, 8)]
    snap = snapshot(mapped)
    (view,) = snap.sessions
    s = view.session
    assert view.status == CREDITED
    assert s.ledger_ids == (ONE, TWO)
    assert (s.start.page, s.end.page, s.pages) == (40, 60, 20)
    assert s.minutes == 68  # the 20 s the book was closed are not reading
    assert s.ebook is not None
    assert (s.ebook.start_offset, s.ebook.end_offset) == (middle(40), middle(60))
    (listed,) = to_json(mapped, snap)["sessions"]
    assert (listed["id"], listed["pages"], listed["status"]) == (ONE, 20, CREDITED)


def test_the_library_lists_a_joined_session_once(mapped: Paths) -> None:
    assert send_session(mapped).ok
    assert again(mapped, after=timedelta(seconds=20), lasted=timedelta(minutes=8)).ok
    credit_reads(mapped)
    write_library(mapped, snapshot(mapped))
    (book,) = json.loads(mapped.library_file.read_text("utf-8"))["books"]
    (session,) = book["sessions"]
    assert (session["id"], session["pages"]) == (ONE, 20)
    assert session["credited"] is True
    assert session["attempts"] == []


def test_a_long_break_makes_two_sessions(mapped: Paths) -> None:
    assert send_session(mapped).ok
    assert again(mapped, after=timedelta(minutes=11), lasted=timedelta(minutes=8)).ok
    assert len(credit_reads(mapped)) == 2
    views = snapshot(mapped).sessions
    assert [(v.session.session_id, v.status) for v in views] == [
        (ONE, CREDITED),
        (TWO, CREDITED),
    ]


def test_pages_flipped_through_are_not_carried_along(mapped: Paths) -> None:
    # 40-52 at the slowest pace that counts, then 40 pages in a minute.
    assert send_session(mapped, started_at=(NOW - timedelta(minutes=67)).isoformat()).ok
    assert again(
        mapped, after=timedelta(seconds=20), pages=40, lasted=timedelta(minutes=1)
    ).ok
    assert [r.entry_id for r in credit_reads(mapped)] == [ONE]
    views = snapshot(mapped).sessions
    assert [v.status for v in views] == [CREDITED, TOO_FAST]


def test_a_read_joined_to_a_graded_one_keeps_its_summary(
    mapped: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(
        _quiz, "ask", lambda *_a, **_k: {"passed": True, "feedback": "Good."}
    )
    assert send_session(mapped).ok
    assert HANDLERS["summary"](mapped, {"session_id": ONE, "summary": SUMMARY}).passed
    assert again(mapped, after=timedelta(minutes=1), lasted=timedelta(minutes=8)).ok
    (view,) = snapshot(mapped).sessions
    assert view.status == NEEDS_QUIZ  # its second part is not credited yet
    assert [r.entry_id for r in credit_reads(mapped)] == [TWO]
    (view,) = snapshot(mapped).sessions
    assert view.status == CREDITED
    assert view.last_verdict is not None
    assert view.last_verdict.detail["summary"] == SUMMARY.strip()


def _read(key: str, isbn: str, pages: tuple[int, int], start: int) -> Session:
    """A read of ``pages`` that began ``start`` minutes in and took 30."""
    begin = NOW + timedelta(minutes=start)
    return Session(
        rec(f"{key}a", pages[0], begin),
        rec(f"{key}b", pages[1], begin + timedelta(minutes=30)),
        check_page=None,
        ebook=EbookSpan(key, isbn, pages[0], pages[1]),
    )


def test_only_the_same_book_read_on_is_joined() -> None:
    first = _read("one", "1", (10, 20), 0)
    other_book = _read("two", "2", (20, 30), 31)
    elsewhere = _read("three", "2", (50, 60), 62)
    on = _read("four", "2", (60, 70), 93)
    ids = [s.ledger_ids for s in joined([on, elsewhere, other_book, first])]
    assert ids == [
        ("session:ebook-one",),
        ("session:ebook-two",),
        ("session:ebook-three", "session:ebook-four"),
    ]


def test_three_reads_in_a_row_are_one() -> None:
    reads = [_read(k, "1", (i * 10, i * 10 + 10), i * 32) for i, k in enumerate("abc")]
    (whole,) = joined(reads)
    assert whole.pages == 30
    assert whole.minutes == 90  # 94 min on the clock, two breaks of 2 min
